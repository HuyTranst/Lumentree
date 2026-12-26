"""Quản lý cơ sở dữ liệu SQLite cho Lumentree Solar Energy Hub."""

from __future__ import annotations

import json
import sqlite3
import threading
from pathlib import Path
from typing import Any

from config.settings import DEFAULT_EVN_TIERS, DEFAULT_SETTINGS, now_vn


SCHEMA_SQL = """
PRAGMA journal_mode=WAL;
PRAGMA synchronous=NORMAL;
PRAGMA temp_store=MEMORY;
PRAGMA cache_size=-2000;

CREATE TABLE IF NOT EXISTS devices (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    device_id TEXT NOT NULL UNIQUE,
    device_sn TEXT NOT NULL,
    name TEXT DEFAULT '',
    device_type TEXT DEFAULT '',
    rated_power_kw REAL DEFAULT 4.0,
    timezone TEXT DEFAULT 'Asia/Ho_Chi_Minh',
    is_active INTEGER DEFAULT 1,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS realtime_data (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    device_id TEXT NOT NULL,
    timestamp TEXT NOT NULL,
    pv_power_w REAL,
    pv1_power_w REAL,
    pv1_voltage_v REAL,
    pv2_power_w REAL,
    pv2_voltage_v REAL,
    load_power_w REAL,
    ac_out_power_w REAL,
    ac_out_voltage_v REAL,
    ac_out_freq_hz REAL,
    grid_power_w REAL,
    grid_voltage_v REAL,
    grid_status TEXT,
    battery_soc_pct REAL,
    battery_power_w REAL,
    battery_voltage_v REAL,
    battery_current_a REAL,
    battery_status TEXT,
    device_temp_c REAL,
    inverter_status TEXT,
    error_code TEXT,
    is_connected INTEGER DEFAULT 0,
    raw_json TEXT
);

CREATE INDEX IF NOT EXISTS idx_realtime_dev_ts ON realtime_data(device_id, timestamp DESC);

CREATE TABLE IF NOT EXISTS energy_daily (
    device_id TEXT NOT NULL,
    date TEXT NOT NULL,
    pv_kwh REAL DEFAULT 0.0,
    grid_import_kwh REAL DEFAULT 0.0,
    grid_export_kwh REAL DEFAULT 0.0,
    homeload_kwh REAL DEFAULT 0.0,
    essential_kwh REAL DEFAULT 0.0,
    total_load_kwh REAL DEFAULT 0.0,
    solar_used_kwh REAL DEFAULT 0.0,
    bat_charge_kwh REAL DEFAULT 0.0,
    bat_discharge_kwh REAL DEFAULT 0.0,
    source TEXT DEFAULT 'api',
    updated_at TEXT NOT NULL,
    PRIMARY KEY (device_id, date)
);

CREATE TABLE IF NOT EXISTS energy_monthly (
    device_id TEXT NOT NULL,
    year_month TEXT NOT NULL,
    pv_kwh REAL DEFAULT 0.0,
    grid_import_kwh REAL DEFAULT 0.0,
    grid_export_kwh REAL DEFAULT 0.0,
    homeload_kwh REAL DEFAULT 0.0,
    essential_kwh REAL DEFAULT 0.0,
    total_load_kwh REAL DEFAULT 0.0,
    solar_used_kwh REAL DEFAULT 0.0,
    bat_charge_kwh REAL DEFAULT 0.0,
    bat_discharge_kwh REAL DEFAULT 0.0,
    evn_bill_vnd INTEGER DEFAULT 0,
    baseline_bill_vnd INTEGER DEFAULT 0,
    savings_vnd INTEGER DEFAULT 0,
    days_count INTEGER DEFAULT 0,
    updated_at TEXT NOT NULL,
    PRIMARY KEY (device_id, year_month)
);

CREATE TABLE IF NOT EXISTS energy_history (
    device_id TEXT NOT NULL,
    timestamp TEXT NOT NULL,
    pv_w REAL DEFAULT 0.0,
    grid_w REAL DEFAULT 0.0,
    load_w REAL DEFAULT 0.0,
    essential_w REAL DEFAULT 0.0,
    bat_w REAL DEFAULT 0.0,
    PRIMARY KEY (device_id, timestamp)
);

CREATE INDEX IF NOT EXISTS idx_history_dev_ts ON energy_history(device_id, timestamp);

CREATE TABLE IF NOT EXISTS evn_tariff (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    profile_name TEXT NOT NULL DEFAULT 'Sinh hoạt EVN',
    tier_index INTEGER NOT NULL,
    tier_name TEXT NOT NULL,
    limit_kwh REAL,
    price_vnd REAL NOT NULL,
    vat_percent REAL NOT NULL DEFAULT 8.0,
    is_active INTEGER NOT NULL DEFAULT 1,
    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS settings (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS alerts (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    device_id TEXT NOT NULL,
    alert_type TEXT NOT NULL,
    severity TEXT NOT NULL DEFAULT 'warning',
    title TEXT NOT NULL,
    message TEXT NOT NULL,
    error_code TEXT,
    ntfy_sent INTEGER DEFAULT 0,
    ntfy_status TEXT DEFAULT '',
    resolved INTEGER DEFAULT 0,
    created_at TEXT NOT NULL,
    resolved_at TEXT
);

CREATE INDEX IF NOT EXISTS idx_alerts_dev_created ON alerts(device_id, created_at DESC);

CREATE TABLE IF NOT EXISTS sync_logs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    device_id TEXT NOT NULL,
    sync_type TEXT NOT NULL,
    started_at TEXT NOT NULL,
    finished_at TEXT,
    status TEXT NOT NULL,
    records_fetched INTEGER DEFAULT 0,
    records_inserted INTEGER DEFAULT 0,
    records_updated INTEGER DEFAULT 0,
    error_count INTEGER DEFAULT 0,
    message TEXT DEFAULT ''
);

CREATE INDEX IF NOT EXISTS idx_synclogs_created ON sync_logs(started_at DESC);
"""


class Database:
    """Wrapper SQLite thread-safe tối ưu cho thiết bị OpenWrt."""

    def __init__(self, db_path: Path) -> None:
        self.db_path = Path(db_path)
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = threading.RLock()
        self._conn = sqlite3.connect(str(self.db_path), check_same_thread=False, timeout=15.0)
        self._conn.row_factory = sqlite3.Row
        self._init_schema()

    def _init_schema(self) -> None:
        with self._lock:
            self._conn.executescript(SCHEMA_SQL)
            self._seed_defaults()
            self._conn.commit()

    def _seed_defaults(self) -> None:
        ts = now_vn().isoformat(timespec="seconds")
        for key, val in DEFAULT_SETTINGS.items():
            self._conn.execute(
                "INSERT OR IGNORE INTO settings(key, value, updated_at) VALUES (?, ?, ?)",
                (key, json.dumps(val, ensure_ascii=False), ts),
            )
        count = self._conn.execute("SELECT COUNT(*) FROM evn_tariff").fetchone()[0]
        if count == 0:
            for tier in DEFAULT_EVN_TIERS:
                self._conn.execute(
                    """
                    INSERT INTO evn_tariff(profile_name, tier_index, tier_name, limit_kwh, price_vnd, vat_percent, is_active, updated_at)
                    VALUES ('Sinh hoạt EVN', ?, ?, ?, ?, 8.0, 1, ?)
                    """,
                    (
                        tier["tier_index"],
                        tier["tier_name"],
                        tier["limit_kwh"],
                        tier["price_vnd"],
                        ts,
                    ),
                )
        dev_count = self._conn.execute("SELECT COUNT(*) FROM devices").fetchone()[0]
        if dev_count == 0:
            dev_id = str(DEFAULT_SETTINGS["device_id"])
            self._conn.execute(
                """
                INSERT INTO devices(device_id, device_sn, name, device_type, rated_power_kw, timezone, is_active, created_at, updated_at)
                VALUES (?, ?, ?, '', ?, ?, 1, ?, ?)
                """,
                (dev_id, dev_id, f"Lumentree {dev_id}", 4.0, "Asia/Ho_Chi_Minh", ts, ts),
            )

    def close(self) -> None:
        with self._lock:
            self._conn.close()

    # ---------- Settings ----------
    def get_all_settings(self) -> dict[str, Any]:
        with self._lock:
            rows = self._conn.execute("SELECT key, value FROM settings").fetchall()
        res: dict[str, Any] = dict(DEFAULT_SETTINGS)
        for row in rows:
            try:
                res[row["key"]] = json.loads(row["value"])
            except Exception:
                res[row["key"]] = row["value"]
        return res

    def update_settings(self, updates: dict[str, Any]) -> dict[str, Any]:
        ts = now_vn().isoformat(timespec="seconds")
        with self._lock:
            for k, v in updates.items():
                self._conn.execute(
                    """
                    INSERT INTO settings(key, value, updated_at) VALUES (?, ?, ?)
                    ON CONFLICT(key) DO UPDATE SET value=excluded.value, updated_at=excluded.updated_at
                    """,
                    (k, json.dumps(v, ensure_ascii=False), ts),
                )
            self._conn.commit()
        return self.get_all_settings()

    # ---------- Devices ----------
    def get_devices(self) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute("SELECT * FROM devices ORDER BY is_active DESC, id ASC").fetchall()
        return [dict(r) for r in rows]

    def get_active_device(self) -> dict[str, Any] | None:
        with self._lock:
            row = self._conn.execute("SELECT * FROM devices WHERE is_active=1 ORDER BY id ASC LIMIT 1").fetchone()
            if row is None:
                row = self._conn.execute("SELECT * FROM devices ORDER BY id ASC LIMIT 1").fetchone()
        return dict(row) if row else None

    def upsert_device(
        self,
        device_id: str,
        device_sn: str | None = None,
        name: str = "",
        device_type: str = "",
        rated_power_kw: float = 4.0,
        timezone: str = "Asia/Ho_Chi_Minh",
        set_active: bool = False,
    ) -> dict[str, Any]:
        ts = now_vn().isoformat(timespec="seconds")
        device_id = device_id.strip()
        sn = (device_sn or device_id).strip()
        with self._lock:
            if set_active:
                self._conn.execute("UPDATE devices SET is_active=0")
            self._conn.execute(
                """
                INSERT INTO devices(device_id, device_sn, name, device_type, rated_power_kw, timezone, is_active, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(device_id) DO UPDATE SET
                    device_sn=excluded.device_sn,
                    name=CASE WHEN excluded.name != '' THEN excluded.name ELSE devices.name END,
                    device_type=CASE WHEN excluded.device_type != '' THEN excluded.device_type ELSE devices.device_type END,
                    rated_power_kw=excluded.rated_power_kw,
                    timezone=excluded.timezone,
                    is_active=CASE WHEN ? THEN 1 ELSE devices.is_active END,
                    updated_at=excluded.updated_at
                """,
                (device_id, sn, name or f"Lumentree {device_id}", device_type, rated_power_kw, timezone, 1 if set_active else 0, ts, ts, 1 if set_active else 0),
            )
            self._conn.commit()
            row = self._conn.execute("SELECT * FROM devices WHERE device_id=?", (device_id,)).fetchone()
        return dict(row) if row else {}

    # ---------- EVN Tariff ----------
    def get_evn_tariff(self) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute(
                "SELECT * FROM evn_tariff WHERE is_active=1 ORDER BY tier_index ASC"
            ).fetchall()
        return [dict(r) for r in rows]

    def replace_evn_tariff(self, tiers: list[dict[str, Any]], vat_percent: float, profile_name: str = "Sinh hoạt EVN") -> list[dict[str, Any]]:
        ts = now_vn().isoformat(timespec="seconds")
        with self._lock:
            self._conn.execute("DELETE FROM evn_tariff")
            for idx, t in enumerate(tiers, start=1):
                limit_val = t.get("limit_kwh", t.get("limit"))
                limit_num = float(limit_val) if limit_val not in (None, "", "null") else None
                self._conn.execute(
                    """
                    INSERT INTO evn_tariff(profile_name, tier_index, tier_name, limit_kwh, price_vnd, vat_percent, is_active, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?, 1, ?)
                    """,
                    (
                        profile_name,
                        int(t.get("tier_index", idx)),
                        str(t.get("tier_name", t.get("name", f"Bậc {idx}"))),
                        limit_num,
                        float(t.get("price_vnd", t.get("price", 0))),
                        float(vat_percent),
                        ts,
                    ),
                )
            self._conn.commit()
        return self.get_evn_tariff()

    # ---------- Realtime ----------
    def insert_realtime(self, device_id: str, snap: dict[str, Any], is_connected: bool) -> None:
        ts = now_vn().isoformat(timespec="seconds")
        with self._lock:
            self._conn.execute(
                """
                INSERT INTO realtime_data(
                    device_id, timestamp, pv_power_w, pv1_power_w, pv1_voltage_v, pv2_power_w, pv2_voltage_v,
                    load_power_w, ac_out_power_w, ac_out_voltage_v, ac_out_freq_hz,
                    grid_power_w, grid_voltage_v, grid_status,
                    battery_soc_pct, battery_power_w, battery_voltage_v, battery_current_a, battery_status,
                    device_temp_c, inverter_status, error_code, is_connected, raw_json
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    device_id,
                    ts,
                    snap.get("pv_power_w"),
                    snap.get("pv1_power_w"),
                    snap.get("pv1_voltage_v"),
                    snap.get("pv2_power_w"),
                    snap.get("pv2_voltage_v"),
                    snap.get("load_power_w"),
                    snap.get("ac_out_power_w"),
                    snap.get("ac_out_voltage_v"),
                    snap.get("ac_out_freq_hz"),
                    snap.get("grid_power_w"),
                    snap.get("grid_voltage_v"),
                    snap.get("grid_status"),
                    snap.get("battery_soc_pct"),
                    snap.get("battery_power_w"),
                    snap.get("battery_voltage_v"),
                    snap.get("battery_current_a"),
                    snap.get("battery_status"),
                    snap.get("device_temp_c"),
                    snap.get("inverter_status"),
                    snap.get("error_code"),
                    1 if is_connected else 0,
                    json.dumps(snap, ensure_ascii=False),
                ),
            )
            self._conn.commit()

    def get_latest_realtime(self, device_id: str) -> dict[str, Any] | None:
        with self._lock:
            row = self._conn.execute(
                "SELECT * FROM realtime_data WHERE device_id=? ORDER BY id DESC LIMIT 1",
                (device_id,),
            ).fetchone()
        return dict(row) if row else None

    def prune_realtime(self, retention_days: int = 7) -> int:
        cutoff = (now_vn() - __import__("datetime").timedelta(days=max(1, retention_days))).isoformat(timespec="seconds")
        with self._lock:
            cur = self._conn.execute("DELETE FROM realtime_data WHERE timestamp < ?", (cutoff,))
            self._conn.commit()
            return cur.rowcount

    # ---------- Daily & 5-min History (UPSERT) ----------
    def upsert_daily_energy(self, device_id: str, row: dict[str, Any]) -> str:
        """UPSERT một bản ghi energy_daily. Trả về 'inserted', 'updated', hoặc 'unchanged'."""
        ts = now_vn().isoformat(timespec="seconds")
        date_str = row["date"]
        with self._lock:
            existing = self._conn.execute(
                "SELECT pv_kwh, grid_import_kwh, grid_export_kwh, homeload_kwh, essential_kwh, bat_charge_kwh, bat_discharge_kwh FROM energy_daily WHERE device_id=? AND date=?",
                (device_id, date_str),
            ).fetchone()

            if existing is None:
                action = "inserted"
            else:
                changed = any(
                    abs(float(existing[k] or 0.0) - float(row.get(k, 0.0) or 0.0)) > 0.001
                    for k in ("pv_kwh", "grid_import_kwh", "grid_export_kwh", "homeload_kwh", "essential_kwh", "bat_charge_kwh", "bat_discharge_kwh")
                )
                if not changed:
                    return "unchanged"
                action = "updated"

            self._conn.execute(
                """
                INSERT INTO energy_daily(
                    device_id, date, pv_kwh, grid_import_kwh, grid_export_kwh,
                    homeload_kwh, essential_kwh, total_load_kwh, solar_used_kwh,
                    bat_charge_kwh, bat_discharge_kwh, source, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(device_id, date) DO UPDATE SET
                    pv_kwh=excluded.pv_kwh,
                    grid_import_kwh=excluded.grid_import_kwh,
                    grid_export_kwh=excluded.grid_export_kwh,
                    homeload_kwh=excluded.homeload_kwh,
                    essential_kwh=excluded.essential_kwh,
                    total_load_kwh=excluded.total_load_kwh,
                    solar_used_kwh=excluded.solar_used_kwh,
                    bat_charge_kwh=excluded.bat_charge_kwh,
                    bat_discharge_kwh=excluded.bat_discharge_kwh,
                    source=excluded.source,
                    updated_at=excluded.updated_at
                """,
                (
                    device_id,
                    date_str,
                    round(float(row.get("pv_kwh", 0.0)), 3),
                    round(float(row.get("grid_import_kwh", 0.0)), 3),
                    round(float(row.get("grid_export_kwh", 0.0)), 3),
                    round(float(row.get("homeload_kwh", 0.0)), 3),
                    round(float(row.get("essential_kwh", 0.0)), 3),
                    round(float(row.get("total_load_kwh", 0.0)), 3),
                    round(float(row.get("solar_used_kwh", 0.0)), 3),
                    round(float(row.get("bat_charge_kwh", 0.0)), 3),
                    round(float(row.get("bat_discharge_kwh", 0.0)), 3),
                    str(row.get("source", "api")),
                    ts,
                ),
            )
            self._conn.commit()
            return action

    def upsert_history_points(self, device_id: str, points: list[dict[str, Any]]) -> int:
        if not points:
            return 0
        with self._lock:
            self._conn.executemany(
                """
                INSERT INTO energy_history(device_id, timestamp, pv_w, grid_w, load_w, essential_w, bat_w)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(device_id, timestamp) DO UPDATE SET
                    pv_w=excluded.pv_w,
                    grid_w=excluded.grid_w,
                    load_w=excluded.load_w,
                    essential_w=excluded.essential_w,
                    bat_w=excluded.bat_w
                """,
                [
                    (
                        device_id,
                        p["timestamp"],
                        float(p.get("pv_w", 0.0)),
                        float(p.get("grid_w", 0.0)),
                        float(p.get("load_w", 0.0)),
                        float(p.get("essential_w", 0.0)),
                        float(p.get("bat_w", 0.0)),
                    )
                    for p in points
                ],
            )
            self._conn.commit()
        return len(points)

    def get_daily_energy(self, device_id: str, start_date: str | None = None, end_date: str | None = None) -> list[dict[str, Any]]:
        query = "SELECT * FROM energy_daily WHERE device_id=?"
        params: list[Any] = [device_id]
        if start_date:
            query += " AND date >= ?"
            params.append(start_date)
        if end_date:
            query += " AND date <= ?"
            params.append(end_date)
        query += " ORDER BY date ASC"
        with self._lock:
            rows = self._conn.execute(query, params).fetchall()
        return [dict(r) for r in rows]

    def get_day_history_points(self, device_id: str, date_str: str) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute(
                "SELECT * FROM energy_history WHERE device_id=? AND timestamp LIKE ? ORDER BY timestamp ASC",
                (device_id, f"{date_str}%"),
            ).fetchall()
        return [dict(r) for r in rows]

    def upsert_monthly_energy(self, device_id: str, row: dict[str, Any]) -> None:
        ts = now_vn().isoformat(timespec="seconds")
        with self._lock:
            self._conn.execute(
                """
                INSERT INTO energy_monthly(
                    device_id, year_month, pv_kwh, grid_import_kwh, grid_export_kwh,
                    homeload_kwh, essential_kwh, total_load_kwh, solar_used_kwh,
                    bat_charge_kwh, bat_discharge_kwh, evn_bill_vnd, baseline_bill_vnd, savings_vnd,
                    days_count, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(device_id, year_month) DO UPDATE SET
                    pv_kwh=excluded.pv_kwh,
                    grid_import_kwh=excluded.grid_import_kwh,
                    grid_export_kwh=excluded.grid_export_kwh,
                    homeload_kwh=excluded.homeload_kwh,
                    essential_kwh=excluded.essential_kwh,
                    total_load_kwh=excluded.total_load_kwh,
                    solar_used_kwh=excluded.solar_used_kwh,
                    bat_charge_kwh=excluded.bat_charge_kwh,
                    bat_discharge_kwh=excluded.bat_discharge_kwh,
                    evn_bill_vnd=excluded.evn_bill_vnd,
                    baseline_bill_vnd=excluded.baseline_bill_vnd,
                    savings_vnd=excluded.savings_vnd,
                    days_count=excluded.days_count,
                    updated_at=excluded.updated_at
                """,
                (
                    device_id,
                    row["year_month"],
                    round(float(row.get("pv_kwh", 0.0)), 2),
                    round(float(row.get("grid_import_kwh", 0.0)), 2),
                    round(float(row.get("grid_export_kwh", 0.0)), 2),
                    round(float(row.get("homeload_kwh", 0.0)), 2),
                    round(float(row.get("essential_kwh", 0.0)), 2),
                    round(float(row.get("total_load_kwh", 0.0)), 2),
                    round(float(row.get("solar_used_kwh", 0.0)), 2),
                    round(float(row.get("bat_charge_kwh", 0.0)), 2),
                    round(float(row.get("bat_discharge_kwh", 0.0)), 2),
                    int(row.get("evn_bill_vnd", 0)),
                    int(row.get("baseline_bill_vnd", 0)),
                    int(row.get("savings_vnd", 0)),
                    int(row.get("days_count", 0)),
                    ts,
                ),
            )
            self._conn.commit()

    def get_monthly_energy(self, device_id: str, limit: int = 12, start_ym: str | None = None, end_ym: str | None = None) -> list[dict[str, Any]]:
        query = "SELECT * FROM energy_monthly WHERE device_id=?"
        params: list[Any] = [device_id]
        if start_ym:
            query += " AND year_month >= ?"
            params.append(start_ym)
        if end_ym:
            query += " AND year_month <= ?"
            params.append(end_ym)
        query += " ORDER BY year_month DESC LIMIT ?"
        params.append(limit)
        with self._lock:
            rows = self._conn.execute(query, params).fetchall()
        res = [dict(r) for r in rows]
        res.reverse()
        return res

    # ---------- Alerts ----------
    def create_alert(
        self,
        device_id: str,
        alert_type: str,
        severity: str,
        title: str,
        message: str,
        error_code: str = "",
        ntfy_sent: bool = False,
        ntfy_status: str = "",
    ) -> int:
        ts = now_vn().isoformat(timespec="seconds")
        with self._lock:
            cur = self._conn.execute(
                """
                INSERT INTO alerts(device_id, alert_type, severity, title, message, error_code, ntfy_sent, ntfy_status, resolved, created_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, ?)
                """,
                (device_id, alert_type, severity, title, message, error_code, 1 if ntfy_sent else 0, ntfy_status, ts),
            )
            self._conn.commit()
            return int(cur.lastrowid or 0)

    def resolve_alerts(self, device_id: str, alert_type: str | None = None) -> int:
        ts = now_vn().isoformat(timespec="seconds")
        with self._lock:
            if alert_type:
                cur = self._conn.execute(
                    "UPDATE alerts SET resolved=1, resolved_at=? WHERE device_id=? AND alert_type=? AND resolved=0",
                    (ts, device_id, alert_type),
                )
            else:
                cur = self._conn.execute(
                    "UPDATE alerts SET resolved=1, resolved_at=? WHERE device_id=? AND resolved=0",
                    (ts, device_id),
                )
            self._conn.commit()
            return cur.rowcount

    def get_alerts(self, device_id: str | None = None, unresolved_only: bool = False, limit: int = 50) -> list[dict[str, Any]]:
        query = "SELECT * FROM alerts WHERE 1=1"
        params: list[Any] = []
        if device_id:
            query += " AND device_id=?"
            params.append(device_id)
        if unresolved_only:
            query += " AND resolved=0"
        query += " ORDER BY id DESC LIMIT ?"
        params.append(limit)
        with self._lock:
            rows = self._conn.execute(query, params).fetchall()
        return [dict(r) for r in rows]

    # ---------- Sync Logs ----------
    def insert_sync_log(self, log: dict[str, Any]) -> int:
        with self._lock:
            cur = self._conn.execute(
                """
                INSERT INTO sync_logs(device_id, sync_type, started_at, finished_at, status, records_fetched, records_inserted, records_updated, error_count, message)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    log["device_id"],
                    log["sync_type"],
                    log["started_at"],
                    log.get("finished_at"),
                    log["status"],
                    int(log.get("records_fetched", 0)),
                    int(log.get("records_inserted", 0)),
                    int(log.get("records_updated", 0)),
                    int(log.get("error_count", 0)),
                    str(log.get("message", "")),
                ),
            )
            self._conn.commit()
            return int(cur.lastrowid or 0)

    def get_sync_logs(self, device_id: str | None = None, limit: int = 30) -> list[dict[str, Any]]:
        query = "SELECT * FROM sync_logs"
        params: list[Any] = []
        if device_id:
            query += " WHERE device_id=?"
            params.append(device_id)
        query += " ORDER BY id DESC LIMIT ?"
        params.append(limit)
        with self._lock:
            rows = self._conn.execute(query, params).fetchall()
        return [dict(r) for r in rows]

    # ---------- Stats & Maintenance ----------
    def get_stats(self) -> dict[str, Any]:
        tables = (
            "devices",
            "realtime_data",
            "energy_daily",
            "energy_monthly",
            "energy_history",
            "evn_tariff",
            "settings",
            "alerts",
            "sync_logs",
        )
        counts: dict[str, int] = {}
        with self._lock:
            for tbl in tables:
                counts[tbl] = int(self._conn.execute(f"SELECT COUNT(*) FROM {tbl}").fetchone()[0])
        size_bytes = self.db_path.stat().st_size if self.db_path.exists() else 0
        return {
            "db_path": str(self.db_path),
            "size_bytes": size_bytes,
            "size_kb": round(size_bytes / 1024.0, 2),
            "counts": counts,
        }

    def vacuum(self) -> None:
        with self._lock:
            self._conn.execute("VACUUM")
