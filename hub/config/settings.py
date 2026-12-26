"""Quản lý cấu hình cho Lumentree Solar Energy Hub (tối ưu cho OpenWrt)."""

from __future__ import annotations

import datetime as dt
import json
import os
from pathlib import Path
from typing import Any

# Múi giờ Việt Nam (UTC+7), dùng fixed offset để không phụ thuộc tzdata trên OpenWrt
VN_TZ = dt.timezone(dt.timedelta(hours=7), name="Asia/Ho_Chi_Minh")

DEFAULT_EVN_TIERS: list[dict[str, Any]] = [
    {"tier_index": 1, "tier_name": "Bậc 1 (0 - 50 kWh)", "limit_kwh": 50, "price_vnd": 1893},
    {"tier_index": 2, "tier_name": "Bậc 2 (51 - 100 kWh)", "limit_kwh": 50, "price_vnd": 1956},
    {"tier_index": 3, "tier_name": "Bậc 3 (101 - 200 kWh)", "limit_kwh": 100, "price_vnd": 2271},
    {"tier_index": 4, "tier_name": "Bậc 4 (201 - 300 kWh)", "limit_kwh": 100, "price_vnd": 2860},
    {"tier_index": 5, "tier_name": "Bậc 5 (301 - 400 kWh)", "limit_kwh": 100, "price_vnd": 3197},
    {"tier_index": 6, "tier_name": "Bậc 6 (401 kWh trở lên)", "limit_kwh": None, "price_vnd": 3302},
]

DEFAULT_SETTINGS: dict[str, Any] = {
    "device_id": "H250521206",
    "system_power_kw": 4.0,
    "timezone": "Asia/Ho_Chi_Minh",
    "hub_host": "0.0.0.0",
    "hub_port": 8080,
    "poll_interval_sec": 5,
    "realtime_save_interval_sec": 60,
    "realtime_retention_days": 7,
    "vat_percent": 8.0,
    "custom_unit_price_vnd": 2500,
    "theme": "light",
    # Cấu hình Cloud ntfy
    "ntfy_enabled": False,
    "ntfy_server_url": "https://ntfy.sh",
    "ntfy_topic": "",
    "ntfy_token": "",
    "ntfy_priority": "high",
    # Cảnh báo mất sản lượng PV (07:00 - 17:00, mỗi 3 phút, 10 lần liên tiếp)
    "pv_zero_alert_enabled": True,
    "pv_zero_threshold_w": 0.0,
    "pv_zero_start_hour": 7,
    "pv_zero_end_hour": 17,
    "pv_zero_check_interval_sec": 180,
    "pv_zero_consecutive_limit": 10,
    # Cảnh báo bổ sung
    "disconnect_alert_enabled": True,
    "disconnect_alert_minutes": 10,
    "high_temp_alert_enabled": True,
    "high_temp_threshold_c": 75.0,
    "low_soc_alert_enabled": False,
    "low_soc_threshold_pct": 15.0,
    "abnormal_voltage_alert_enabled": True,
    "grid_voltage_min_v": 185.0,
    "grid_voltage_max_v": 255.0,
}


def now_vn() -> dt.datetime:
    """Trả về thời gian hiện tại theo múi giờ Việt Nam (UTC+7)."""
    return dt.datetime.now(VN_TZ)


def today_vn() -> dt.date:
    """Trả về ngày hiện tại theo múi giờ Việt Nam."""
    return now_vn().date()


def get_base_dir() -> Path:
    env_dir = os.environ.get("LUMENTREE_DATA_DIR")
    if env_dir:
        return Path(env_dir).resolve()
    return Path(__file__).resolve().parent.parent


def load_bootstrap_config(config_path: Path | None = None) -> dict[str, Any]:
    """Đọc file config.json ban đầu nếu có, gộp với giá trị mặc định."""
    cfg = dict(DEFAULT_SETTINGS)
    path = config_path or (get_base_dir() / "config" / "config.json")
    if path.exists():
        try:
            raw = json.loads(path.read_text(encoding="utf-8"))
            if isinstance(raw, dict):
                cfg.update(raw)
        except Exception:
            pass
    # Cho phép override qua biến môi trường (tiện cho OpenWrt init script / test)
    if os.environ.get("LUMENTREE_PORT"):
        try:
            cfg["hub_port"] = int(os.environ["LUMENTREE_PORT"])
        except ValueError:
            pass
    if os.environ.get("LUMENTREE_HOST"):
        cfg["hub_host"] = os.environ["LUMENTREE_HOST"]
    if os.environ.get("LUMENTREE_DEVICE_ID"):
        cfg["device_id"] = os.environ["LUMENTREE_DEVICE_ID"].strip()
    return cfg
