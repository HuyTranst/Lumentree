"""MQTT client & Modbus-RTU parser lấy thông số Lumentree thời gian thực (có auto-reconnect)."""

from __future__ import annotations

import math
import struct
import threading
import time
from typing import Any

import paho.mqtt.client as paho

from config.settings import now_vn

MQTT_BROKER = "lesvr.suntcn.com"
MQTT_PORT = 1886
MQTT_KEEPALIVE = 20


def _unmask(encoded: tuple[int, ...], key: int = 0x5A) -> str:
    return bytes(byte ^ key for byte in encoded).decode("ascii")


MQTT_USERNAME = _unmask((0x3B, 0x2A, 0x2A, 0x2F, 0x29, 0x3F, 0x28))
MQTT_PASSWORD = _unmask((0x3B, 0x2A, 0x2A, 0x6C, 0x6C, 0x6C))

REG_ADDR = {
    "FIRMWARE_VERSION": 2,
    "DEVICE_MODEL_START": 3,
    "CONTROLLER_VERSION": 8,
    "BATTERY_VOLTAGE": 11,
    "BATTERY_CURRENT": 12,
    "AC_OUT_VOLTAGE": 13,
    "GRID_VOLTAGE": 15,
    "AC_OUT_FREQ": 16,
    "AC_IN_FREQ": 17,
    "AC_OUT_POWER": 18,
    "PV1_VOLTAGE": 20,
    "PV1_POWER": 22,
    "DEVICE_TEMP": 24,
    "BATTERY_SOC": 50,
    "AC_IN_POWER": 53,
    "AC_OUT_VA": 58,
    "GRID_POWER": 59,
    "BATTERY_POWER": 61,
    "LOAD_POWER": 67,
    "PV2_VOLTAGE": 72,
    "PV2_POWER": 74,
}


def crc16_modbus(data: bytes) -> int:
    """Tính CRC16 Modbus thuần Python."""
    crc = 0xFFFF
    for byte in data:
        crc ^= byte
        for _ in range(8):
            if crc & 1:
                crc = (crc >> 1) ^ 0xA001
            else:
                crc >>= 1
    return crc


def build_modbus_read_hex(slave_id: int = 1, func_code: int = 3, start: int = 0, count: int = 151) -> str:
    """Tạo frame đọc thanh ghi Modbus-RTU dạng hex."""
    adu = struct.pack(">BBHH", slave_id, func_code, start, count)
    crc = crc16_modbus(adu)
    return (adu + crc.to_bytes(2, "little")).hex()


def _read_reg(db: bytes, reg_index: int, signed: bool, factor: float = 1.0) -> float | None:
    offset = reg_index * 2
    if offset + 2 > len(db):
        return None
    fmt = ">h" if signed else ">H"
    raw = struct.unpack(fmt, db[offset : offset + 2])[0]
    val = round(raw * factor, 2)
    return val if math.isfinite(val) else None


def parse_mqtt_payload(payload_hex: str) -> dict[str, Any] | None:
    """Giải mã frame Modbus-RTU trả về từ topic reportApp/{device_sn}."""
    sep = "2b2b2b2b"
    resp_hex: str | None = None
    if sep in payload_hex:
        parts = payload_hex.split(sep)
        if len(parts) == 2 and parts[1].startswith("0103"):
            resp_hex = parts[1]
    elif payload_hex.startswith("0103"):
        resp_hex = payload_hex

    if not resp_hex or len(resp_hex) < 12:
        return None

    try:
        frame = bytes.fromhex(resp_hex)
    except ValueError:
        return None

    if len(frame) < 6:
        return None

    expected_crc = int.from_bytes(frame[-2:], "little")
    if crc16_modbus(frame[:-2]) != expected_crc:
        return None

    db = frame[3:-2]
    if len(db) not in (190, 198, 202, 302):
        return None

    def r(key: str, signed: bool = False, factor: float = 1.0) -> float | None:
        return _read_reg(db, REG_ADDR[key], signed, factor)

    pv1_w = r("PV1_POWER")
    pv2_w = r("PV2_POWER")
    pv_total_w = (pv1_w or 0.0) + (pv2_w or 0.0) if (pv1_w is not None or pv2_w is not None) else None

    bat_p_raw = r("BATTERY_POWER", signed=True)
    bat_p = -bat_p_raw if bat_p_raw is not None else None
    bat_status = (
        "Đang sạc" if (bat_p is not None and bat_p > 0)
        else "Đang xả" if (bat_p is not None and bat_p < 0)
        else "Nghỉ"
    )

    grid_w = r("GRID_POWER", signed=True)
    grid_status = (
        "Đang mua EVN" if (grid_w is not None and grid_w > 0)
        else "Đang phát lưới" if (grid_w is not None and grid_w < 0)
        else "Không tải"
    )

    temp_raw = r("DEVICE_TEMP", signed=True)
    temp_c = round((temp_raw - 1000) / 10.0, 1) if temp_raw is not None else None

    bat_curr_raw = r("BATTERY_CURRENT", signed=True, factor=0.01)

    now = now_vn()
    return {
        "pv_power_w": pv_total_w,
        "pv1_power_w": pv1_w,
        "pv1_voltage_v": r("PV1_VOLTAGE"),
        "pv1_current_a": None,  # Không có trong thanh ghi đã xác thực
        "pv2_power_w": pv2_w,
        "pv2_voltage_v": r("PV2_VOLTAGE"),
        "battery_soc_pct": r("BATTERY_SOC"),
        "battery_power_w": bat_p,
        "battery_status": bat_status,
        "battery_voltage_v": r("BATTERY_VOLTAGE", factor=0.01),
        "battery_current_a": (-bat_curr_raw if bat_curr_raw is not None else None),
        "battery_temp_c": None,  # Không có trong thanh ghi đã xác thực
        "grid_power_w": grid_w,
        "grid_status": grid_status,
        "grid_voltage_v": r("GRID_VOLTAGE", factor=0.1),
        "load_power_w": r("LOAD_POWER", signed=True),
        "ac_out_power_w": r("AC_OUT_POWER"),
        "ac_out_voltage_v": r("AC_OUT_VOLTAGE", factor=0.1),
        "ac_out_freq_hz": r("AC_OUT_FREQ", factor=0.01),
        "device_temp_c": temp_c if (temp_c is not None and -40 < temp_c < 150) else None,
        "inverter_status": "Đang hoạt động",
        "error_code": None,  # Không có thanh ghi mã lỗi xác thực
        "updated_at": now.strftime("%H:%M:%S"),
        "timestamp": now.isoformat(timespec="seconds"),
    }


class LumentreeMqttPoller:
    """Quản lý kết nối MQTT nền với tự động kết nối lại khi mất mạng."""

    def __init__(self, device_sn: str, poll_interval_sec: int = 5) -> None:
        self.device_sn = device_sn.strip()
        self.poll_interval_sec = max(3, int(poll_interval_sec))
        self._lock = threading.Lock()
        self._latest: dict[str, Any] = {}
        self._connected = False
        self._last_error: str | None = None
        self._last_message_ts: float = 0.0
        self._reconnect_count = 0
        self._stop_event = threading.Event()
        self._client: paho.Client | None = None
        self._thread: threading.Thread | None = None

    def set_poll_interval(self, seconds: int) -> None:
        self.poll_interval_sec = max(3, int(seconds))

    def start(self) -> None:
        if self._thread and self._thread.is_alive():
            return
        self._stop_event.clear()
        self._thread = threading.Thread(target=self._run_loop, name=f"mqtt-{self.device_sn}", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._stop_event.set()
        if self._client:
            try:
                self._client.disconnect()
                self._client.loop_stop()
            except Exception:
                pass
            self._client = None

    def _connect_client(self) -> paho.Client:
        client_id = f"openwrt-hub-{self.device_sn}-{int(time.time())}"
        client = paho.Client(paho.CallbackAPIVersion.VERSION2, client_id=client_id)
        client.username_pw_set(MQTT_USERNAME, MQTT_PASSWORD)
        client.on_connect = self._on_connect
        client.on_disconnect = self._on_disconnect
        client.on_message = self._on_message
        client.connect(MQTT_BROKER, MQTT_PORT, MQTT_KEEPALIVE)
        client.loop_start()
        return client

    def _run_loop(self) -> None:
        cmd_bytes = bytes.fromhex(build_modbus_read_hex(1, 3, 0, 151))
        pub_topic = f"listenApp/{self.device_sn}"
        backoff = 3.0

        while not self._stop_event.is_set():
            if self._client is None or not self._connected:
                if self._client is not None:
                    try:
                        self._client.loop_stop()
                        self._client.disconnect()
                    except Exception:
                        pass
                    self._client = None

                try:
                    self._client = self._connect_client()
                    backoff = 3.0
                except Exception as exc:
                    with self._lock:
                        self._connected = False
                        self._reconnect_count += 1
                        self._last_error = f"Mất kết nối MQTT ({exc}), thử lại sau {int(backoff)}s"
                    self._stop_event.wait(backoff)
                    backoff = min(60.0, backoff * 1.8)
                    continue

            if self._connected and self._client is not None:
                try:
                    self._client.publish(pub_topic, payload=cmd_bytes, qos=0)
                except Exception as exc:
                    with self._lock:
                        self._last_error = f"Lỗi gửi lệnh MQTT: {exc}"
                        self._connected = False

            self._stop_event.wait(float(self.poll_interval_sec))

    def _on_connect(self, client, userdata, flags, reason_code, properties=None) -> None:
        if reason_code == 0:
            with self._lock:
                self._connected = True
                self._last_error = None
            client.subscribe(f"reportApp/{self.device_sn}", qos=0)
            cmd_bytes = bytes.fromhex(build_modbus_read_hex(1, 3, 0, 151))
            client.publish(f"listenApp/{self.device_sn}", payload=cmd_bytes, qos=0)
        else:
            with self._lock:
                self._connected = False
                self._last_error = f"MQTT từ chối kết nối (code={reason_code})"

    def _on_disconnect(self, client, userdata, flags, reason_code, properties=None) -> None:
        with self._lock:
            self._connected = False
            if not self._stop_event.is_set():
                self._reconnect_count += 1
                self._last_error = f"Ngắt kết nối MQTT (code={reason_code}), đang tự động kết nối lại..."

    def _on_message(self, client, userdata, msg) -> None:
        parsed = parse_mqtt_payload(msg.payload.hex())
        if parsed:
            with self._lock:
                self._latest = parsed
                self._last_error = None
                self._last_message_ts = time.time()

    def get_snapshot(self) -> dict[str, Any]:
        with self._lock:
            age_sec = round(time.time() - self._last_message_ts, 1) if self._last_message_ts > 0 else None
            # Nếu quá 30 giây không nhận được frame mới, đánh dấu dữ liệu cũ
            is_fresh = age_sec is not None and age_sec <= 30.0
            return {
                "connected": self._connected,
                "is_fresh": is_fresh,
                "data_age_sec": age_sec,
                "reconnect_count": self._reconnect_count,
                "error": self._last_error,
                "data": dict(self._latest),
            }
