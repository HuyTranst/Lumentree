"""Dịch vụ giám sát sự cố biến tần và gửi cảnh báo qua Cloud ntfy."""

from __future__ import annotations

import threading
import time
from typing import Any, Callable

import requests

from config.settings import now_vn
from database.db import Database


class AlertService:
    """Kiểm tra PV = 0 (07:00-17:00, 3 phút/lần, 10 lần liên tiếp) và các lỗi khác."""

    def __init__(self, db: Database, get_snapshot_fn: Callable[[], dict[str, Any]]) -> None:
        self.db = db
        self.get_snapshot_fn = get_snapshot_fn
        self._stop_event = threading.Event()
        self._thread: threading.Thread | None = None
        self._lock = threading.Lock()

        # Trạng thái bộ đếm PV = 0
        self.pv_zero_streak: int = 0
        self.pv_zero_active_incident: bool = False
        self.last_pv_check_at: str | None = None

        # Trạng thái các cảnh báo bổ sung
        self._disconnect_since_ts: float | None = None
        self._disconnect_active: bool = False
        self._high_temp_active: bool = False
        self._low_soc_active: bool = False
        self._abnormal_volt_active: bool = False

    def start(self) -> None:
        if self._thread and self._thread.is_alive():
            return
        self._stop_event.clear()
        self._thread = threading.Thread(target=self._loop, name="alert-monitor", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._stop_event.set()

    def get_monitor_state(self) -> dict[str, Any]:
        with self._lock:
            return {
                "pv_zero_streak": self.pv_zero_streak,
                "pv_zero_active_incident": self.pv_zero_active_incident,
                "last_pv_check_at": self.last_pv_check_at,
                "disconnect_active": self._disconnect_active,
                "high_temp_active": self._high_temp_active,
                "low_soc_active": self._low_soc_active,
                "abnormal_volt_active": self._abnormal_volt_active,
            }

    def send_ntfy(
        self,
        title: str,
        message: str,
        priority: str | None = None,
        tags: str = "warning",
    ) -> tuple[bool, str]:
        """Gửi thông báo lên Cloud ntfy (hoặc server ntfy tự host)."""
        cfg = self.db.get_all_settings()
        if not cfg.get("ntfy_enabled"):
            return False, "ntfy chưa bật trong Cài đặt"

        server = str(cfg.get("ntfy_server_url", "https://ntfy.sh")).strip().rstrip("/")
        topic = str(cfg.get("ntfy_topic", "")).strip().lstrip("/")
        token = str(cfg.get("ntfy_token", "")).strip()
        prio = str(priority or cfg.get("ntfy_priority", "high"))

        if not server or not topic:
            return False, "Thiếu Server URL hoặc Topic ntfy"

        url = f"{server}/{topic}"
        headers = {
            "Title": title.encode("utf-8"),
            "Priority": prio,
            "Tags": tags,
        }
        if token:
            headers["Authorization"] = f"Bearer {token}"

        try:
            resp = requests.post(url, data=message.encode("utf-8"), headers=headers, timeout=15)
            if 200 <= resp.status_code < 300:
                return True, f"HTTP {resp.status_code}"
            return False, f"HTTP {resp.status_code}: {resp.text[:120]}"
        except Exception as exc:
            return False, str(exc)

    def send_test_notification(self) -> dict[str, Any]:
        """Gửi tin nhắn thử nghiệm ntfy (bỏ qua cờ ntfy_enabled nếu đã có topic)."""
        cfg = self.db.get_all_settings()
        server = str(cfg.get("ntfy_server_url", "https://ntfy.sh")).strip().rstrip("/")
        topic = str(cfg.get("ntfy_topic", "")).strip().lstrip("/")
        token = str(cfg.get("ntfy_token", "")).strip()
        dev_id = str(cfg.get("device_id", "H250521206"))

        if not server or not topic:
            return {"ok": False, "error": "Vui lòng nhập Server URL và Topic ntfy trước khi thử nghiệm."}

        url = f"{server}/{topic}"
        now_str = now_vn().strftime("%H:%M %d/%m/%Y")
        msg = (
            f"KIỂM TRA KẾT NỐI NTFY\n"
            f"Thiết bị: {dev_id}\n"
            f"Thời gian: {now_str}\n"
            f"Trạng thái: Solar Energy Hub hoạt động bình thường."
        )
        headers = {
            "Title": "Lumentree Solar Hub - Test".encode("utf-8"),
            "Priority": str(cfg.get("ntfy_priority", "default")),
            "Tags": "white_check_mark,sunny",
        }
        if token:
            headers["Authorization"] = f"Bearer {token}"

        try:
            resp = requests.post(url, data=msg.encode("utf-8"), headers=headers, timeout=15)
            ok = 200 <= resp.status_code < 300
            self.db.create_alert(
                device_id=dev_id,
                alert_type="test_ntfy",
                severity="info",
                title="Kiểm tra thông báo ntfy",
                message=msg,
                ntfy_sent=ok,
                ntfy_status=f"HTTP {resp.status_code}",
            )
            if ok:
                self.db.resolve_alerts(dev_id, "test_ntfy")
                return {"ok": True, "status": f"Đã gửi thành công (HTTP {resp.status_code})"}
            return {"ok": False, "error": f"ntfy trả về HTTP {resp.status_code}: {resp.text[:150]}"}
        except Exception as exc:
            return {"ok": False, "error": f"Không gửi được ntfy: {exc}"}

    def _loop(self) -> None:
        last_pv_check_ts = 0.0
        while not self._stop_event.is_set():
            cfg = self.db.get_all_settings()
            snap = self.get_snapshot_fn()
            now_ts = time.time()

            # 1. Kiểm tra mất kết nối biến tần / MQTT
            self._check_disconnect(cfg, snap, now_ts)

            # 2. Kiểm tra cảnh báo PV = 0 theo đúng chu kỳ (mặc định 180 giây = 3 phút)
            interval = max(30, int(cfg.get("pv_zero_check_interval_sec", 180)))
            if now_ts - last_pv_check_ts >= interval:
                last_pv_check_ts = now_ts
                self.evaluate_pv_zero_once(cfg, snap)

            # 3. Kiểm tra các ngưỡng tức thời (nhiệt độ, điện áp, pin)
            self._check_instant_thresholds(cfg, snap)

            self._stop_event.wait(15.0)

    def evaluate_pv_zero_once(self, cfg: dict[str, Any], snap: dict[str, Any]) -> None:
        """Đánh giá 1 chu kỳ PV Power (chỉ trong khung giờ 07:00-17:00)."""
        if not cfg.get("pv_zero_alert_enabled", True):
            return

        now = now_vn()
        start_h = int(cfg.get("pv_zero_start_hour", 7))
        end_h = int(cfg.get("pv_zero_end_hour", 17))
        if not (start_h <= now.hour < end_h):
            # Ngoài khung giờ quy định -> reset bộ đếm chờ
            with self._lock:
                self.pv_zero_streak = 0
            return

        # Phân biệt lỗi mất kết nối / dữ liệu không hợp lệ với PV = 0
        if not snap.get("connected") or not snap.get("is_fresh"):
            return

        data = snap.get("data") or {}
        pv_w = data.get("pv_power_w")
        if pv_w is None:
            return

        try:
            pv_val = float(pv_w)
        except (TypeError, ValueError):
            return

        threshold = float(cfg.get("pv_zero_threshold_w", 0.0))
        limit = max(1, int(cfg.get("pv_zero_consecutive_limit", 10)))
        dev_id = str(cfg.get("device_id", "H250521206"))
        hub_host = str(cfg.get("hub_host", "192.168.1.1"))
        if hub_host == "0.0.0.0":
            hub_host = "192.168.1.1"
        err_code = data.get("error_code")

        with self._lock:
            self.last_pv_check_at = now.isoformat(timespec="seconds")
            if pv_val <= threshold:
                self.pv_zero_streak += 1
                if self.pv_zero_streak >= limit and not self.pv_zero_active_incident:
                    self.pv_zero_active_incident = True
                    title = "CẢNH BÁO BIẾN TẦN LUMENTREE"
                    msg = (
                        f"CẢNH BÁO BIẾN TẦN LUMENTREE\n\n"
                        f"Thiết bị: {dev_id}\n"
                        f"Thời gian: {now.strftime('%H:%M %d/%m/%Y')}\n"
                        f"Tình trạng: Công suất PV = {pv_val:.0f} W (<= {threshold:.0f} W) liên tục qua {self.pv_zero_streak} lần kiểm tra.\n"
                        f"Địa chỉ HUB: {hub_host}\n"
                    )
                    if err_code:
                        msg += f"Mã lỗi biến tần: {err_code}\n"
                    msg += (
                        "\nVui lòng kiểm tra:\n"
                        "- Tấm pin.\n- Dây DC.\n- CB DC.\n- Biến tần.\n- Kết nối thiết bị."
                    )
                    sent, st = self.send_ntfy(title, msg, priority="urgent", tags="rotating_light,zap")
                    self.db.create_alert(
                        device_id=dev_id,
                        alert_type="pv_zero",
                        severity="critical",
                        title=title,
                        message=msg,
                        error_code=str(err_code or ""),
                        ntfy_sent=sent,
                        ntfy_status=st,
                    )
            else:
                was_incident = self.pv_zero_active_incident
                self.pv_zero_streak = 0
                self.pv_zero_active_incident = False
                if was_incident:
                    self.db.resolve_alerts(dev_id, "pv_zero")
                    rec_title = "PHỤC HỒI SẢN LƯỢNG LUMENTREE"
                    rec_msg = (
                        f"PHỤC HỒI SẢN LƯỢNG LUMENTREE\n"
                        f"Thiết bị: {dev_id}\n"
                        f"Thời gian: {now.strftime('%H:%M %d/%m/%Y')}\n"
                        f"Công suất PV đã hoạt động trở lại: {pv_val:.0f} W."
                    )
                    sent, st = self.send_ntfy(rec_title, rec_msg, priority="default", tags="white_check_mark,sunny")
                    self.db.create_alert(
                        device_id=dev_id,
                        alert_type="pv_recovered",
                        severity="info",
                        title=rec_title,
                        message=rec_msg,
                        ntfy_sent=sent,
                        ntfy_status=st,
                    )
                    self.db.resolve_alerts(dev_id, "pv_recovered")

    def _check_disconnect(self, cfg: dict[str, Any], snap: dict[str, Any], now_ts: float) -> None:
        if not cfg.get("disconnect_alert_enabled", True):
            return
        dev_id = str(cfg.get("device_id", "H250521206"))
        limit_sec = max(1, int(cfg.get("disconnect_alert_minutes", 10))) * 60
        is_ok = bool(snap.get("connected") and snap.get("is_fresh"))

        if not is_ok:
            if self._disconnect_since_ts is None:
                self._disconnect_since_ts = now_ts
            elif (now_ts - self._disconnect_since_ts) >= limit_sec and not self._disconnect_active:
                self._disconnect_active = True
                now_str = now_vn().strftime("%H:%M %d/%m/%Y")
                msg = (
                    f"CẢNH BÁO MẤT KẾT NỐI BIẾN TẦN\n"
                    f"Thiết bị: {dev_id}\n"
                    f"Thời gian: {now_str}\n"
                    f"Lý do: {snap.get('error') or 'Không nhận được dữ liệu từ Lumentree MQTT'}"
                )
                sent, st = self.send_ntfy("Mất kết nối Lumentree", msg, priority="high", tags="warning,electric_plug")
                self.db.create_alert(dev_id, "disconnect", "warning", "Mất kết nối biến tần", msg, ntfy_sent=sent, ntfy_status=st)
        else:
            if self._disconnect_active:
                self._disconnect_active = False
                self.db.resolve_alerts(dev_id, "disconnect")
                self.send_ntfy(
                    "Đã kết nối lại Lumentree",
                    f"Thiết bị {dev_id} đã kết nối lại lúc {now_vn().strftime('%H:%M %d/%m/%Y')}.",
                    priority="default",
                    tags="white_check_mark",
                )
            self._disconnect_since_ts = None

    def _check_instant_thresholds(self, cfg: dict[str, Any], snap: dict[str, Any]) -> None:
        if not (snap.get("connected") and snap.get("is_fresh")):
            return
        data = snap.get("data") or {}
        dev_id = str(cfg.get("device_id", "H250521206"))
        now_str = now_vn().strftime("%H:%M %d/%m/%Y")

        # Nhiệt độ quá cao
        if cfg.get("high_temp_alert_enabled", True):
            temp_c = data.get("device_temp_c")
            temp_max = float(cfg.get("high_temp_threshold_c", 75.0))
            if temp_c is not None and float(temp_c) >= temp_max:
                if not self._high_temp_active:
                    self._high_temp_active = True
                    msg = f"Nhiệt độ biến tần {dev_id} đạt {temp_c}°C (ngưỡng {temp_max}°C) lúc {now_str}."
                    sent, st = self.send_ntfy("Nhiệt độ biến tần cao", msg, priority="high", tags="fire")
                    self.db.create_alert(dev_id, "high_temp", "warning", "Nhiệt độ biến tần quá cao", msg, ntfy_sent=sent, ntfy_status=st)
            elif self._high_temp_active:
                self._high_temp_active = False
                self.db.resolve_alerts(dev_id, "high_temp")

        # Điện áp lưới bất thường
        if cfg.get("abnormal_voltage_alert_enabled", True):
            gv = data.get("grid_voltage_v")
            vmin = float(cfg.get("grid_voltage_min_v", 185.0))
            vmax = float(cfg.get("grid_voltage_max_v", 255.0))
            if gv is not None and float(gv) > 0 and (float(gv) < vmin or float(gv) > vmax):
                if not self._abnormal_volt_active:
                    self._abnormal_volt_active = True
                    msg = f"Điện áp lưới {gv}V bất thường (ngoài dải {vmin}-{vmax}V) lúc {now_str}."
                    sent, st = self.send_ntfy("Điện áp lưới bất thường", msg, priority="high", tags="zap")
                    self.db.create_alert(dev_id, "abnormal_voltage", "warning", "Điện áp lưới bất thường", msg, ntfy_sent=sent, ntfy_status=st)
            elif self._abnormal_volt_active:
                self._abnormal_volt_active = False
                self.db.resolve_alerts(dev_id, "abnormal_voltage")

        # Pin yếu
        if cfg.get("low_soc_alert_enabled", False):
            soc = data.get("battery_soc_pct")
            soc_min = float(cfg.get("low_soc_threshold_pct", 15.0))
            if soc is not None and float(soc) > 0 and float(soc) <= soc_min:
                if not self._low_soc_active:
                    self._low_soc_active = True
                    msg = f"Pin lưu trữ {dev_id} còn {soc}% (dưới ngưỡng {soc_min}%) lúc {now_str}."
                    sent, st = self.send_ntfy("Pin lưu trữ thấp", msg, priority="default", tags="battery")
                    self.db.create_alert(dev_id, "low_soc", "warning", "Pin lưu trữ quá thấp", msg, ntfy_sent=sent, ntfy_status=st)
            elif self._low_soc_active:
                self._low_soc_active = False
                self.db.resolve_alerts(dev_id, "low_soc")
