"""Dịch vụ đồng bộ dữ liệu lịch sử 3 tháng và tính toán thống kê ngày/tháng."""

from __future__ import annotations

import calendar
import datetime as dt
import threading
from typing import Any

from api.evn_calculator import calculate_monthly_economics
from collector.lumentree_api import LumentreeHttpClient
from config.settings import now_vn, today_vn
from database.db import Database


class SyncService:
    """Quản lý đồng bộ ban đầu, đồng bộ hàng ngày lúc 00:15 VN và cập nhật hôm nay."""

    def __init__(self, db: Database) -> None:
        self.db = db
        self._lock = threading.Lock()
        self._stop_event = threading.Event()
        self._thread: threading.Thread | None = None
        self._is_syncing = False
        self._last_daily_sync_date: str | None = None
        self._last_today_sync_ts: float = 0.0

    def start(self) -> None:
        if self._thread and self._thread.is_alive():
            return
        self._stop_event.clear()
        self._thread = threading.Thread(target=self._scheduler_loop, name="sync-scheduler", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._stop_event.set()

    def is_syncing(self) -> bool:
        return self._is_syncing

    def _scheduler_loop(self) -> None:
        # Chạy đồng bộ 3 tháng ban đầu ngay sau khi khởi động 2 giây
        self._stop_event.wait(2.0)
        if not self._stop_event.is_set():
            try:
                self.sync_last_3_months(sync_type="startup_3months")
            except Exception:
                pass

        while not self._stop_event.is_set():
            now = now_vn()
            today_str = now.date().isoformat()

            # Đồng bộ toàn bộ 3 tháng mỗi ngày một lần sau 00:15 giờ Việt Nam
            if now.hour == 0 and now.minute >= 15 and self._last_daily_sync_date != today_str:
                try:
                    self.sync_last_3_months(sync_type="daily_auto")
                    self._last_daily_sync_date = today_str
                except Exception:
                    pass

            # Cập nhật dữ liệu ngày hôm nay mỗi 5 phút
            import time as _time

            if _time.time() - self._last_today_sync_ts >= 300:
                try:
                    self.sync_today_only()
                    self._last_today_sync_ts = _time.time()
                except Exception:
                    pass

            self._stop_event.wait(30.0)

    def _get_recent_months(self, count: int = 3) -> list[tuple[int, int]]:
        today = today_vn()
        months: list[tuple[int, int]] = []
        y, m = today.year, today.month
        for _ in range(count):
            months.append((y, m))
            m -= 1
            if m == 0:
                m = 12
                y -= 1
        months.reverse()
        return months

    def sync_today_only(self, device_id: str | None = None) -> dict[str, Any]:
        """Cập nhật dữ liệu chi tiết ngày hôm nay (kWh + chuỗi 5 phút)."""
        if self._is_syncing:
            return {"ok": False, "message": "Đang đồng bộ nền"}

        cfg = self.db.get_all_settings()
        dev_id = (device_id or cfg.get("device_id") or "").strip()
        if not dev_id:
            return {"ok": False, "message": "Chưa cấu hình Device ID"}

        client = LumentreeHttpClient(dev_id)
        client.authenticate()
        info = client.get_device_info()
        if info:
            self.db.upsert_device(
                device_id=dev_id,
                device_sn=info.get("deviceId") or dev_id,
                device_type=info.get("deviceType") or "",
                rated_power_kw=float(cfg.get("system_power_kw", 4.0)),
                timezone=str(cfg.get("timezone", "Asia/Ho_Chi_Minh")),
            )

        detail = client.get_today_detail()
        action = self.db.upsert_daily_energy(dev_id, detail["summary"])
        self.db.upsert_history_points(dev_id, detail["points"])
        self.recalculate_monthly_stats(dev_id)
        return {"ok": True, "action": action, "date": detail["summary"]["date"]}

    def sync_last_3_months(self, device_id: str | None = None, sync_type: str = "manual") -> dict[str, Any]:
        """Đồng bộ dữ liệu 3 tháng gần nhất bằng UPSERT, ghi nhật ký vào sync_logs."""
        with self._lock:
            if self._is_syncing:
                return {"ok": False, "status": "busy", "message": "Đang có tiến trình đồng bộ khác."}
            self._is_syncing = True

        started_at = now_vn().isoformat(timespec="seconds")
        cfg = self.db.get_all_settings()
        dev_id = (device_id or cfg.get("device_id") or "").strip()

        fetched_count = 0
        inserted_count = 0
        updated_count = 0
        error_count = 0
        status = "success"
        message = ""

        try:
            if not dev_id:
                raise ValueError("Chưa cấu hình Device ID")

            client = LumentreeHttpClient(dev_id)
            client.authenticate()
            info = client.get_device_info()
            self.db.upsert_device(
                device_id=dev_id,
                device_sn=info.get("deviceId") or dev_id,
                device_type=info.get("deviceType") or "",
                rated_power_kw=float(cfg.get("system_power_kw", 4.0)),
                timezone=str(cfg.get("timezone", "Asia/Ho_Chi_Minh")),
            )

            today = today_vn()
            today_str = today.isoformat()
            months = self._get_recent_months(3)

            # Kiểm tra những ngày nào đã có trong DB để tối ưu request trên OpenWrt
            existing_rows = self.db.get_daily_energy(dev_id)
            existing_map = {r["date"]: r for r in existing_rows}

            for year, month in months:
                try:
                    m_data = client.get_month_data(year, month)
                except Exception as exc:
                    error_count += 1
                    message += f"Lỗi getMonthData {month:02d}/{year}: {exc}; "
                    continue

                days_in_month = calendar.monthrange(year, month)[1]
                last_day = today.day if (year == today.year and month == today.month) else days_in_month

                pv_arr = m_data.get("pv", [])
                grid_arr = m_data.get("grid", [])
                home_arr = m_data.get("homeload", [])
                ess_arr = m_data.get("essentialLoad", [])
                bat_arr = m_data.get("bat", [])
                batf_arr = m_data.get("batF", [])

                for day in range(1, last_day + 1):
                    d_str = f"{year}-{month:02d}-{day:02d}"
                    idx = day - 1
                    fetched_count += 1

                    # Ngày hôm nay hoặc 3 ngày gần nhất luôn lấy getAllDayData để có chuỗi 5 phút & phát ngược
                    is_recent = (today - dt.date(year, month, day)).days <= 2
                    need_detail = (d_str == today_str) or is_recent or (d_str not in existing_map)

                    if need_detail:
                        try:
                            detail = client.get_day_detail(d_str)
                            act = self.db.upsert_daily_energy(dev_id, detail["summary"])
                            if detail["points"]:
                                self.db.upsert_history_points(dev_id, detail["points"])
                            if act == "inserted":
                                inserted_count += 1
                            elif act == "updated":
                                updated_count += 1
                            continue
                        except Exception:
                            # Fallback dùng số liệu từ getMonthData nếu getAllDayData lỗi tạm thời
                            pass

                    pv_kwh = pv_arr[idx] if idx < len(pv_arr) else 0.0
                    grid_kwh = grid_arr[idx] if idx < len(grid_arr) else 0.0
                    home_kwh = home_arr[idx] if idx < len(home_arr) else 0.0
                    ess_kwh = ess_arr[idx] if idx < len(ess_arr) else 0.0
                    bat_c = bat_arr[idx] if idx < len(bat_arr) else 0.0
                    bat_d = batf_arr[idx] if idx < len(batf_arr) else 0.0
                    total_load = round(home_kwh + ess_kwh, 3)
                    solar_used = round(max(0.0, total_load - grid_kwh - bat_d), 3)

                    act = self.db.upsert_daily_energy(
                        dev_id,
                        {
                            "date": d_str,
                            "pv_kwh": pv_kwh,
                            "grid_import_kwh": grid_kwh,
                            "grid_export_kwh": existing_map.get(d_str, {}).get("grid_export_kwh", 0.0),
                            "homeload_kwh": home_kwh,
                            "essential_kwh": ess_kwh,
                            "total_load_kwh": total_load,
                            "solar_used_kwh": solar_used,
                            "bat_charge_kwh": bat_c,
                            "bat_discharge_kwh": bat_d,
                            "source": "getMonthData",
                        },
                    )
                    if act == "inserted":
                        inserted_count += 1
                    elif act == "updated":
                        updated_count += 1

            self.recalculate_monthly_stats(dev_id)
            if error_count > 0:
                status = "partial"
            message = message or f"Đồng bộ 3 tháng thành công ({fetched_count} ngày kiểm tra)."
        except Exception as exc:
            status = "error"
            error_count += 1
            message = str(exc)
        finally:
            finished_at = now_vn().isoformat(timespec="seconds")
            self.db.insert_sync_log(
                {
                    "device_id": dev_id or "unknown",
                    "sync_type": sync_type,
                    "started_at": started_at,
                    "finished_at": finished_at,
                    "status": status,
                    "records_fetched": fetched_count,
                    "records_inserted": inserted_count,
                    "records_updated": updated_count,
                    "error_count": error_count,
                    "message": message,
                }
            )
            self._is_syncing = False

        return {
            "ok": status in ("success", "partial"),
            "status": status,
            "records_fetched": fetched_count,
            "records_inserted": inserted_count,
            "records_updated": updated_count,
            "error_count": error_count,
            "message": message,
        }

    def recalculate_monthly_stats(self, device_id: str) -> None:
        """Tính lại toàn bộ thống kê energy_monthly từ dữ liệu energy_daily."""
        daily_rows = self.db.get_daily_energy(device_id)
        if not daily_rows:
            return

        cfg = self.db.get_all_settings()
        tiers = self.db.get_evn_tariff()
        vat_percent = float(cfg.get("vat_percent", 8.0))
        custom_price = float(cfg.get("custom_unit_price_vnd", 2500))

        grouped: dict[str, list[dict[str, Any]]] = {}
        for r in daily_rows:
            ym = r["date"][:7]
            grouped.setdefault(ym, []).append(r)

        for ym, rows in grouped.items():
            pv_sum = sum(float(r["pv_kwh"] or 0.0) for r in rows)
            grid_in_sum = sum(float(r["grid_import_kwh"] or 0.0) for r in rows)
            grid_out_sum = sum(float(r["grid_export_kwh"] or 0.0) for r in rows)
            home_sum = sum(float(r["homeload_kwh"] or 0.0) for r in rows)
            ess_sum = sum(float(r["essential_kwh"] or 0.0) for r in rows)
            load_sum = sum(float(r["total_load_kwh"] or 0.0) for r in rows)
            bat_c_sum = sum(float(r["bat_charge_kwh"] or 0.0) for r in rows)
            bat_d_sum = sum(float(r["bat_discharge_kwh"] or 0.0) for r in rows)

            econ = calculate_monthly_economics(
                pv_kwh=pv_sum,
                grid_import_kwh=grid_in_sum,
                grid_export_kwh=grid_out_sum,
                total_load_kwh=load_sum,
                bat_charge_kwh=bat_c_sum,
                bat_discharge_kwh=bat_d_sum,
                vat_percent=vat_percent,
                tiers=tiers,
                custom_unit_price_vnd=custom_price,
            )

            self.db.upsert_monthly_energy(
                device_id,
                {
                    "year_month": ym,
                    "pv_kwh": econ["pv_kwh"],
                    "grid_import_kwh": econ["grid_import_kwh"],
                    "grid_export_kwh": econ["grid_export_kwh"],
                    "homeload_kwh": round(home_sum, 2),
                    "essential_kwh": round(ess_sum, 2),
                    "total_load_kwh": econ["total_load_kwh"],
                    "solar_used_kwh": econ["solar_used_kwh"],
                    "bat_charge_kwh": econ["bat_charge_kwh"],
                    "bat_discharge_kwh": econ["bat_discharge_kwh"],
                    "evn_bill_vnd": econ["evn_bill"]["total_vnd"],
                    "baseline_bill_vnd": econ["baseline_bill_vnd"],
                    "savings_vnd": econ["savings_vnd"],
                    "days_count": len(rows),
                },
            )
