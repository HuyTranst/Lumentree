"""HTTP API Server & Static Web UI server thuần stdlib (tối ưu RAM cho OpenWrt)."""

from __future__ import annotations

import datetime as dt
import json
import mimetypes
import os
import threading
import time
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, urlparse

from api.evn_calculator import calculate_monthly_economics
from collector.lumentree_api import LumentreeHttpClient
from config.settings import now_vn, today_vn
from database.db import Database
from ntfy.alert_service import AlertService
from scheduler.sync_service import SyncService


def _read_system_metrics() -> dict[str, Any]:
    """Đọc mức sử dụng RAM/CPU nhẹ (tương thích cả Linux/OpenWrt và Windows)."""
    info: dict[str, Any] = {"platform": os.name}
    meminfo = Path("/proc/meminfo")
    if meminfo.exists():
        try:
            vals: dict[str, int] = {}
            for line in meminfo.read_text(encoding="utf-8").splitlines():
                parts = line.split(":")
                if len(parts) == 2:
                    num = parts[1].strip().split()[0]
                    vals[parts[0]] = int(num)
            total_kb = vals.get("MemTotal", 0)
            avail_kb = vals.get("MemAvailable", vals.get("MemFree", 0))
            if total_kb > 0:
                info["ram_total_mb"] = round(total_kb / 1024.0, 1)
                info["ram_used_mb"] = round((total_kb - avail_kb) / 1024.0, 1)
                info["ram_used_pct"] = round(((total_kb - avail_kb) / total_kb) * 100.0, 1)
        except Exception:
            pass
    loadavg = Path("/proc/loadavg")
    if loadavg.exists():
        try:
            info["cpu_load_1m"] = float(loadavg.read_text(encoding="utf-8").split()[0])
        except Exception:
            pass
    return info


class HubContext:
    """Chứa các service dùng chung cho HTTP handler."""

    def __init__(
        self,
        db: Database,
        sync_service: SyncService,
        alert_service: AlertService,
        web_dir: Path,
        started_at: float,
        get_mqtt_fn: Any,
        reconfigure_device_fn: Any,
    ) -> None:
        self.db = db
        self.sync_service = sync_service
        self.alert_service = alert_service
        self.web_dir = web_dir
        self.started_at = started_at
        self.get_mqtt_fn = get_mqtt_fn
        self.reconfigure_device_fn = reconfigure_device_fn


def make_handler(ctx: HubContext):
    class HubRequestHandler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, format: str, *args: Any) -> None:
            # Tắt log console mặc định của BaseHTTPRequestHandler để tránh rác log OpenWrt
            return

        def _send_json(self, data: Any, status: int = 200) -> None:
            body = json.dumps(data, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Content-Type")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def _read_json_body(self) -> dict[str, Any]:
            length = int(self.headers.get("Content-Length", "0") or 0)
            if length <= 0 or length > 1024 * 1024:
                return {}
            raw = self.rfile.read(length)
            try:
                parsed = json.loads(raw.decode("utf-8"))
                return parsed if isinstance(parsed, dict) else {}
            except Exception:
                return {}

        def do_OPTIONS(self) -> None:
            self.send_response(HTTPStatus.NO_CONTENT)
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Content-Type")
            self.send_header("Content-Length", "0")
            self.end_headers()

        def do_GET(self) -> None:
            parsed = urlparse(self.path)
            path = parsed.path
            qs = parse_qs(parsed.query)

            if path.startswith("/api/"):
                self._handle_api_get(path, qs)
                return

            self._serve_static(path)

        def do_POST(self) -> None:
            parsed = urlparse(self.path)
            path = parsed.path
            body = self._read_json_body()
            self._handle_api_post(path, body)

        def _serve_static(self, req_path: str) -> None:
            rel = "index.html" if req_path in ("/", "") else req_path.lstrip("/")
            target = (ctx.web_dir / rel).resolve()
            if not str(target).startswith(str(ctx.web_dir.resolve())) or not target.is_file():
                target = ctx.web_dir / "index.html"
            if not target.is_file():
                self._send_json({"error": "Web UI not found"}, status=404)
                return

            ctype, _ = mimetypes.guess_type(str(target))
            if not ctype:
                ctype = "application/octet-stream"
            if ctype.startswith("text/") or ctype in ("application/javascript", "application/json"):
                ctype = f"{ctype}; charset=utf-8"

            data = target.read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def _handle_api_get(self, path: str, qs: dict[str, list[str]]) -> None:
            cfg = ctx.db.get_all_settings()
            dev_id = str(cfg.get("device_id", "H250521206")).strip()
            poller = ctx.get_mqtt_fn()
            snap = poller.get_snapshot() if poller else {"connected": False, "is_fresh": False, "data": {}, "error": "Chưa khởi tạo MQTT"}

            if path == "/api/health":
                uptime_sec = int(time.time() - ctx.started_at)
                self._send_json(
                    {
                        "ok": True,
                        "status": "running",
                        "hub_time": now_vn().isoformat(timespec="seconds"),
                        "timezone": cfg.get("timezone", "Asia/Ho_Chi_Minh"),
                        "uptime_sec": uptime_sec,
                        "device_id": dev_id,
                        "mqtt_connected": snap.get("connected", False),
                        "mqtt_fresh": snap.get("is_fresh", False),
                        "mqtt_error": snap.get("error"),
                        "syncing": ctx.sync_service.is_syncing(),
                        "system": _read_system_metrics(),
                        "database": ctx.db.get_stats(),
                    }
                )
                return

            if path == "/api/realtime":
                latest_db = ctx.db.get_latest_realtime(dev_id)
                self._send_json(
                    {
                        "ok": True,
                        "device_id": dev_id,
                        "connected": snap.get("connected", False),
                        "is_fresh": snap.get("is_fresh", False),
                        "data_age_sec": snap.get("data_age_sec"),
                        "reconnect_count": snap.get("reconnect_count", 0),
                        "error": snap.get("error"),
                        "data": snap.get("data") or {},
                        "last_db_record": latest_db,
                    }
                )
                return

            if path == "/api/dashboard":
                today_str = today_vn().isoformat()
                daily_rows = ctx.db.get_daily_energy(dev_id, start_date=today_str, end_date=today_str)
                today_energy = daily_rows[0] if daily_rows else {
                    "date": today_str,
                    "pv_kwh": 0.0,
                    "grid_import_kwh": 0.0,
                    "grid_export_kwh": 0.0,
                    "homeload_kwh": 0.0,
                    "essential_kwh": 0.0,
                    "total_load_kwh": 0.0,
                    "solar_used_kwh": 0.0,
                    "bat_charge_kwh": 0.0,
                    "bat_discharge_kwh": 0.0,
                }
                active_dev = ctx.db.get_active_device()
                unresolved_alerts = ctx.db.get_alerts(dev_id, unresolved_only=True, limit=20)
                day_points = ctx.db.get_day_history_points(dev_id, today_str)
                self._send_json(
                    {
                        "ok": True,
                        "hub_time": now_vn().isoformat(timespec="seconds"),
                        "device": active_dev,
                        "realtime": {
                            "connected": snap.get("connected", False),
                            "is_fresh": snap.get("is_fresh", False),
                            "data_age_sec": snap.get("data_age_sec"),
                            "error": snap.get("error"),
                            "data": snap.get("data") or {},
                        },
                        "today": today_energy,
                        "today_series": day_points,
                        "alerts_active": unresolved_alerts,
                        "monitor": ctx.alert_service.get_monitor_state(),
                    }
                )
                return

            if path == "/api/history/day":
                q_date = (qs.get("date") or [today_vn().isoformat()])[0]
                points = ctx.db.get_day_history_points(dev_id, q_date)
                daily = ctx.db.get_daily_energy(dev_id, start_date=q_date, end_date=q_date)
                self._send_json(
                    {
                        "ok": True,
                        "device_id": dev_id,
                        "date": q_date,
                        "summary": daily[0] if daily else None,
                        "points": points,
                    }
                )
                return

            if path == "/api/history/months":
                limit_str = (qs.get("range") or ["3"])[0]
                start_ym = (qs.get("from") or [None])[0]
                end_ym = (qs.get("to") or [None])[0]
                try:
                    limit = max(1, min(36, int(limit_str)))
                except ValueError:
                    limit = 3

                months = ctx.db.get_monthly_energy(dev_id, limit=limit, start_ym=start_ym, end_ym=end_ym)
                tiers = ctx.db.get_evn_tariff()
                vat_percent = float(cfg.get("vat_percent", 8.0))
                custom_price = float((qs.get("custom_price") or [cfg.get("custom_unit_price_vnd", 2500)])[0])

                enriched: list[dict[str, Any]] = []
                for m in months:
                    econ = calculate_monthly_economics(
                        pv_kwh=m["pv_kwh"],
                        grid_import_kwh=m["grid_import_kwh"],
                        grid_export_kwh=m["grid_export_kwh"],
                        total_load_kwh=m["total_load_kwh"],
                        bat_charge_kwh=m["bat_charge_kwh"],
                        bat_discharge_kwh=m["bat_discharge_kwh"],
                        vat_percent=vat_percent,
                        tiers=tiers,
                        custom_unit_price_vnd=custom_price,
                    )
                    enriched.append({**m, **econ})

                # Dữ liệu từng ngày trong khoảng
                end_date = today_vn().isoformat()
                start_date = (today_vn() - dt.timedelta(days=92)).isoformat()
                daily = ctx.db.get_daily_energy(dev_id, start_date=start_date, end_date=end_date)

                self._send_json(
                    {
                        "ok": True,
                        "device_id": dev_id,
                        "months": enriched,
                        "daily": daily,
                        "vat_percent": vat_percent,
                        "custom_unit_price_vnd": custom_price,
                    }
                )
                return

            if path == "/api/analytics/evn":
                limit_str = (qs.get("range") or ["3"])[0]
                try:
                    limit = max(1, min(36, int(limit_str)))
                except ValueError:
                    limit = 3
                custom_price = float((qs.get("custom_price") or [cfg.get("custom_unit_price_vnd", 2500)])[0])
                months = ctx.db.get_monthly_energy(dev_id, limit=limit)
                tiers = ctx.db.get_evn_tariff()
                vat_percent = float(cfg.get("vat_percent", 8.0))

                items: list[dict[str, Any]] = []
                totals = {
                    "pv_kwh": 0.0,
                    "solar_used_kwh": 0.0,
                    "grid_import_kwh": 0.0,
                    "grid_export_kwh": 0.0,
                    "total_load_kwh": 0.0,
                    "bat_charge_kwh": 0.0,
                    "bat_discharge_kwh": 0.0,
                    "evn_bill_vnd": 0,
                    "baseline_bill_vnd": 0,
                    "savings_vnd": 0,
                    "custom_savings_vnd": 0,
                }

                for m in months:
                    econ = calculate_monthly_economics(
                        pv_kwh=m["pv_kwh"],
                        grid_import_kwh=m["grid_import_kwh"],
                        grid_export_kwh=m["grid_export_kwh"],
                        total_load_kwh=m["total_load_kwh"],
                        bat_charge_kwh=m["bat_charge_kwh"],
                        bat_discharge_kwh=m["bat_discharge_kwh"],
                        vat_percent=vat_percent,
                        tiers=tiers,
                        custom_unit_price_vnd=custom_price,
                    )
                    items.append({"year_month": m["year_month"], "days_count": m["days_count"], **econ})
                    totals["pv_kwh"] += econ["pv_kwh"]
                    totals["solar_used_kwh"] += econ["solar_used_kwh"]
                    totals["grid_import_kwh"] += econ["grid_import_kwh"]
                    totals["grid_export_kwh"] += econ["grid_export_kwh"]
                    totals["total_load_kwh"] += econ["total_load_kwh"]
                    totals["bat_charge_kwh"] += econ["bat_charge_kwh"]
                    totals["bat_discharge_kwh"] += econ["bat_discharge_kwh"]
                    totals["evn_bill_vnd"] += econ["evn_bill"]["total_vnd"]
                    totals["baseline_bill_vnd"] += econ["baseline_bill_vnd"]
                    totals["savings_vnd"] += econ["savings_vnd"]
                    totals["custom_savings_vnd"] += econ["custom_calc"]["savings_vnd"]

                for k in ("pv_kwh", "solar_used_kwh", "grid_import_kwh", "grid_export_kwh", "total_load_kwh", "bat_charge_kwh", "bat_discharge_kwh"):
                    totals[k] = round(totals[k], 2)

                # Tổng tiết kiệm toàn bộ dữ liệu đã lưu
                all_months = ctx.db.get_monthly_energy(dev_id, limit=120)
                lifetime_savings = sum(int(x.get("savings_vnd", 0)) for x in all_months)

                self._send_json(
                    {
                        "ok": True,
                        "device_id": dev_id,
                        "months": items,
                        "totals": totals,
                        "lifetime_savings_vnd": lifetime_savings,
                        "vat_percent": vat_percent,
                        "custom_unit_price_vnd": custom_price,
                        "tiers": tiers,
                    }
                )
                return

            if path == "/api/settings":
                self._send_json(
                    {
                        "ok": True,
                        "settings": cfg,
                        "devices": ctx.db.get_devices(),
                        "tiers": ctx.db.get_evn_tariff(),
                    }
                )
                return

            if path == "/api/evn-tariff":
                self._send_json(
                    {
                        "ok": True,
                        "vat_percent": cfg.get("vat_percent", 8.0),
                        "tiers": ctx.db.get_evn_tariff(),
                    }
                )
                return

            if path == "/api/devices":
                self._send_json({"ok": True, "devices": ctx.db.get_devices()})
                return

            if path == "/api/sync/logs":
                self._send_json(
                    {
                        "ok": True,
                        "syncing": ctx.sync_service.is_syncing(),
                        "logs": ctx.db.get_sync_logs(limit=30),
                    }
                )
                return

            if path == "/api/alerts":
                self._send_json(
                    {
                        "ok": True,
                        "monitor": ctx.alert_service.get_monitor_state(),
                        "alerts": ctx.db.get_alerts(limit=50),
                    }
                )
                return

            if path == "/api/database/stats":
                self._send_json({"ok": True, "database": ctx.db.get_stats()})
                return

            self._send_json({"ok": False, "error": f"Endpoint không tồn tại: {path}"}, status=404)

        def _handle_api_post(self, path: str, body: dict[str, Any]) -> None:
            cfg = ctx.db.get_all_settings()
            dev_id = str(cfg.get("device_id", "H250521206")).strip()

            if path == "/api/settings":
                old_dev = dev_id
                allowed_keys = set(cfg.keys())
                updates = {k: v for k, v in body.items() if k in allowed_keys}
                if "device_id" in updates:
                    updates["device_id"] = str(updates["device_id"]).strip()
                    if not updates["device_id"]:
                        self._send_json({"ok": False, "error": "Device ID không được để trống."}, status=400)
                        return

                new_cfg = ctx.db.update_settings(updates)
                new_dev = str(new_cfg.get("device_id", old_dev)).strip()
                if new_dev != old_dev or body.get("reconnect"):
                    try:
                        ctx.reconfigure_device_fn(new_dev)
                    except Exception as exc:
                        self._send_json({"ok": False, "error": f"Đã lưu nhưng lỗi kết nối thiết bị: {exc}"}, status=400)
                        return

                if "poll_interval_sec" in updates and ctx.get_mqtt_fn():
                    ctx.get_mqtt_fn().set_poll_interval(int(updates["poll_interval_sec"]))

                self._send_json({"ok": True, "settings": new_cfg})
                return

            if path == "/api/evn-tariff":
                tiers = body.get("tiers")
                vat_percent = float(body.get("vat_percent", cfg.get("vat_percent", 8.0)))
                profile_name = str(body.get("profile_name", "Sinh hoạt EVN"))
                if not isinstance(tiers, list) or not tiers:
                    self._send_json({"ok": False, "error": "Danh sách bậc thang không hợp lệ."}, status=400)
                    return
                saved_tiers = ctx.db.replace_evn_tariff(tiers, vat_percent=vat_percent, profile_name=profile_name)
                ctx.db.update_settings({"vat_percent": vat_percent})
                ctx.sync_service.recalculate_monthly_stats(dev_id)
                self._send_json({"ok": True, "tiers": saved_tiers, "vat_percent": vat_percent})
                return

            if path == "/api/devices":
                new_dev = str(body.get("device_id", "")).strip()
                if not new_dev:
                    self._send_json({"ok": False, "error": "Thiếu device_id"}, status=400)
                    return
                name = str(body.get("name", f"Lumentree {new_dev}"))
                kw = float(body.get("rated_power_kw", 4.0))
                set_active = bool(body.get("set_active", True))
                dev = ctx.db.upsert_device(new_dev, name=name, rated_power_kw=kw, set_active=set_active)
                if set_active:
                    ctx.db.update_settings({"device_id": new_dev, "system_power_kw": kw})
                    try:
                        ctx.reconfigure_device_fn(new_dev)
                    except Exception:
                        pass
                self._send_json({"ok": True, "device": dev, "devices": ctx.db.get_devices()})
                return

            if path == "/api/sync/trigger":
                def _bg_sync() -> None:
                    ctx.sync_service.sync_last_3_months(device_id=dev_id, sync_type="manual")

                threading.Thread(target=_bg_sync, daemon=True).start()
                self._send_json({"ok": True, "message": "Đã bắt đầu đồng bộ dữ liệu 3 tháng ở chế độ nền."})
                return

            if path == "/api/alerts/test-ntfy":
                res = ctx.alert_service.send_test_notification()
                status = 200 if res.get("ok") else 400
                self._send_json(res, status=status)
                return

            if path == "/api/alerts/ack":
                alert_type = body.get("alert_type")
                cnt = ctx.db.resolve_alerts(dev_id, alert_type)
                self._send_json({"ok": True, "resolved_count": cnt})
                return

            if path == "/api/database/vacuum":
                ctx.db.vacuum()
                self._send_json({"ok": True, "database": ctx.db.get_stats()})
                return

            self._send_json({"ok": False, "error": f"Endpoint không tồn tại: {path}"}, status=404)

    return HubRequestHandler


def create_http_server(host: str, port: int, ctx: HubContext) -> ThreadingHTTPServer:
    handler_cls = make_handler(ctx)
    ThreadingHTTPServer.allow_reuse_address = True
    return ThreadingHTTPServer((host, port), handler_cls)
