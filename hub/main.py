"""Entry point chính của Lumentree Solar Energy Hub (chạy trên OpenWrt / Linux / Windows)."""

from __future__ import annotations

import logging
import signal
import sys
import threading
import time
from logging.handlers import RotatingFileHandler
from pathlib import Path

HUB_DIR = Path(__file__).resolve().parent
if str(HUB_DIR) not in sys.path:
    sys.path.insert(0, str(HUB_DIR))

from api.server import HubContext, create_http_server
from collector.lumentree_api import LumentreeHttpClient
from collector.lumentree_mqtt import LumentreeMqttPoller
from config.settings import get_base_dir, load_bootstrap_config
from database.db import Database
from ntfy.alert_service import AlertService
from scheduler.sync_service import SyncService


def setup_logging(log_dir: Path) -> logging.Logger:
    log_dir.mkdir(parents=True, exist_ok=True)
    logger = logging.getLogger("lumentree-hub")
    logger.setLevel(logging.INFO)
    fmt = logging.Formatter("%(asctime)s [%(levelname)s] %(message)s")

    file_handler = RotatingFileHandler(
        log_dir / "hub.log", maxBytes=512 * 1024, backupCount=3, encoding="utf-8"
    )
    file_handler.setFormatter(fmt)
    logger.addHandler(file_handler)

    stream_handler = logging.StreamHandler(sys.stdout)
    stream_handler.setFormatter(fmt)
    logger.addHandler(stream_handler)
    return logger


def main() -> None:
    base_dir = get_base_dir()
    log_dir = base_dir / "logs"
    logger = setup_logging(log_dir)
    boot_cfg = load_bootstrap_config()

    db_path = base_dir / "database" / "lumentree.db"
    db = Database(db_path)

    # Nếu chưa cấu hình hoặc chạy lần đầu với env override, đồng bộ bootstrap
    current_cfg = db.get_all_settings()
    if not current_cfg.get("device_id"):
        db.update_settings({"device_id": boot_cfg["device_id"]})
        current_cfg = db.get_all_settings()

    # Cho phép override port/host qua biến môi trường khi khởi động
    host = str(boot_cfg.get("hub_host", current_cfg.get("hub_host", "0.0.0.0")))
    port = int(boot_cfg.get("hub_port", current_cfg.get("hub_port", 8080)))

    web_dir = base_dir.parent / "web"
    if not web_dir.exists():
        web_dir = HUB_DIR / "web"

    mqtt_lock = threading.Lock()
    mqtt_holder: dict[str, LumentreeMqttPoller | None] = {"poller": None}

    def get_mqtt() -> LumentreeMqttPoller | None:
        with mqtt_lock:
            return mqtt_holder["poller"]

    def configure_device(device_id: str) -> None:
        device_id = device_id.strip()
        if not device_id:
            return
        cfg = db.get_all_settings()
        device_sn = device_id
        try:
            client = LumentreeHttpClient(device_id, timeout=15)
            client.authenticate()
            info = client.get_device_info()
            device_sn = info.get("deviceId") or device_id
            db.upsert_device(
                device_id=device_id,
                device_sn=device_sn,
                device_type=info.get("deviceType") or "",
                rated_power_kw=float(cfg.get("system_power_kw", 4.0)),
                timezone=str(cfg.get("timezone", "Asia/Ho_Chi_Minh")),
                set_active=True,
            )
            logger.info("Đã xác thực Lumentree HTTP API cho %s (SN=%s)", device_id, device_sn)
        except Exception as exc:
            logger.warning("Chưa xác thực được HTTP API (%s), vẫn khởi động MQTT với SN=%s", exc, device_sn)

        with mqtt_lock:
            old = mqtt_holder["poller"]
            if old is not None:
                old.stop()
            poller = LumentreeMqttPoller(device_sn, poll_interval_sec=int(cfg.get("poll_interval_sec", 5)))
            poller.start()
            mqtt_holder["poller"] = poller

    sync_service = SyncService(db)
    alert_service = AlertService(
        db,
        lambda: get_mqtt().get_snapshot() if get_mqtt() else {"connected": False, "is_fresh": False, "data": {}},
    )

    configure_device(str(current_cfg.get("device_id", "H250521206")))
    sync_service.start()
    alert_service.start()

    # Thread nền lưu realtime_data định kỳ vào SQLite và dọn bản ghi quá hạn
    stop_flag = threading.Event()

    def _realtime_recorder() -> None:
        last_prune_ts = 0.0
        while not stop_flag.is_set():
            cfg = db.get_all_settings()
            save_sec = max(15, int(cfg.get("realtime_save_interval_sec", 60)))
            poller = get_mqtt()
            if poller:
                snap = poller.get_snapshot()
                if snap.get("data") and snap.get("is_fresh"):
                    db.insert_realtime(str(cfg.get("device_id", "H250521206")), snap["data"], True)
            if time.time() - last_prune_ts >= 3600:
                last_prune_ts = time.time()
                db.prune_realtime(int(cfg.get("realtime_retention_days", 7)))
            stop_flag.wait(float(save_sec))

    threading.Thread(target=_realtime_recorder, name="realtime-recorder", daemon=True).start()

    ctx = HubContext(
        db=db,
        sync_service=sync_service,
        alert_service=alert_service,
        web_dir=web_dir,
        started_at=time.time(),
        get_mqtt_fn=get_mqtt,
        reconfigure_device_fn=configure_device,
    )

    server = create_http_server(host, port, ctx)
    logger.info("Lumentree Solar Energy Hub đang chạy tại http://%s:%d", host, port)

    def _shutdown(signum=None, frame=None) -> None:
        logger.info("Đang dừng Lumentree Solar Energy Hub...")
        stop_flag.set()
        alert_service.stop()
        sync_service.stop()
        p = get_mqtt()
        if p:
            p.stop()
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGINT, _shutdown)
    signal.signal(signal.SIGTERM, _shutdown)

    try:
        server.serve_forever()
    finally:
        server.server_close()
        db.close()
        logger.info("Đã dừng HUB an toàn.")


if __name__ == "__main__":
    main()
