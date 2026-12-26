"""HTTP API client cho Lumentree Cloud (lesvr.suntcn.com)."""

from __future__ import annotations

import datetime as dt
import math
from typing import Any

import requests

from config.settings import today_vn

BASE_URL = "http://lesvr.suntcn.com"
URL_GET_SERVER_TIME = "/lesvr/getServerTime"
URL_SHARE_DEVICES = "/lesvr/shareDevices"
URL_DEVICE_MANAGE = "/lesvr/deviceManage"
URL_GET_YEAR_DATA = "/lesvr/getYearData"
URL_GET_MONTH_DATA = "/lesvr/getMonthData"
URL_GET_ALL_DAY_DATA = "/lesvr/getAllDayData"
URL_GET_PV_DAY_DATA = "/lesvr/getPVDayData"
URL_GET_OTHER_DAY_DATA = "/lesvr/getOtherDayData"

DEFAULT_HEADERS = {
    "versionCode": "1.6.3",
    "platform": "2",
    "wifiStatus": "1",
    "User-Agent": (
        "Mozilla/5.0 (Linux; Android 10; SM-G970F) "
        "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/91.0.4472.120 Mobile Safari/537.36"
    ),
    "Accept": "application/json, text/plain, */*",
    "Accept-Language": "en-US,en;q=0.9",
}


class LumentreeApiError(Exception):
    """Lỗi khi gọi HTTP API Lumentree."""


def _finite_or_zero(value: Any) -> float:
    try:
        num = float(value)
        return num if math.isfinite(num) else 0.0
    except (TypeError, ValueError, OverflowError):
        return 0.0


def _kwh_list_from_tenths(vals: Any) -> list[float]:
    """Chuyển mảng giá trị 0.1 kWh sang kWh."""
    if not isinstance(vals, list):
        return []
    return [round(_finite_or_zero(v) / 10.0, 3) for v in vals]


class LumentreeHttpClient:
    """Client đồng bộ nhẹ gọi HTTP API Lumentree."""

    def __init__(self, device_id: str, timeout: int = 20) -> None:
        self.device_id = device_id.strip()
        self.timeout = timeout
        self.session = requests.Session()
        self.session.headers.update(DEFAULT_HEADERS)
        self.token: str | None = None
        self.device_sn: str = self.device_id
        self.device_info: dict[str, Any] = {}

    def _request(
        self,
        method: str,
        endpoint: str,
        params: dict[str, Any] | None = None,
        data: dict[str, Any] | None = None,
        extra_headers: dict[str, str] | None = None,
        requires_auth: bool = True,
    ) -> dict[str, Any]:
        url = f"{BASE_URL}{endpoint}"
        headers: dict[str, str] = {}
        if extra_headers:
            headers.update(extra_headers)
        if requires_auth:
            if not self.token:
                self.authenticate()
            headers["Authorization"] = self.token or ""

        resp = self.session.request(
            method, url, params=params, data=data, headers=headers, timeout=self.timeout
        )
        try:
            payload = resp.json()
        except ValueError as exc:
            raise LumentreeApiError(f"Phản hồi không hợp lệ từ {endpoint}: {resp.text[:200]}") from exc

        if requires_auth and (payload.get("returnValue") == 203 or resp.status_code in (401, 403)):
            self.authenticate()
            headers["Authorization"] = self.token or ""
            resp = self.session.request(
                method, url, params=params, data=data, headers=headers, timeout=self.timeout
            )
            payload = resp.json()

        if endpoint == URL_GET_SERVER_TIME and "data" in payload:
            return payload

        if payload.get("returnValue") != 1:
            msg = payload.get("msg", "Lỗi không xác định")
            raise LumentreeApiError(f"API {endpoint} lỗi (code={payload.get('returnValue')}): {msg}")

        return payload

    def authenticate(self) -> str:
        """Lấy serverTime và đổi lấy token qua shareDevices."""
        time_resp = self._request("GET", URL_GET_SERVER_TIME, requires_auth=False)
        server_time = time_resp.get("data", {}).get("serverTime")
        if not server_time:
            raise LumentreeApiError("Không lấy được serverTime từ Lumentree")

        token_resp = self._request(
            "POST",
            URL_SHARE_DEVICES,
            data={"deviceIds": self.device_id, "serverTime": str(server_time)},
            extra_headers={"source": "2", "Content-Type": "application/x-www-form-urlencoded"},
            requires_auth=False,
        )
        token = token_resp.get("data", {}).get("token")
        if not token:
            raise LumentreeApiError("Không lấy được token. Vui lòng kiểm tra lại Device ID.")
        self.token = token
        return token

    def get_device_info(self) -> dict[str, Any]:
        """Lấy thông tin inverter (deviceId/SN, deviceType, firmware, onlineStatus)."""
        resp = self._request(
            "POST",
            URL_DEVICE_MANAGE,
            params={"page": "1", "snName": self.device_id},
            requires_auth=True,
        )
        devices = resp.get("data", {}).get("devices") or []
        if devices and isinstance(devices[0], dict):
            self.device_info = devices[0]
            self.device_sn = devices[0].get("deviceId") or self.device_id
            return self.device_info
        return {"deviceId": self.device_id}

    def get_year_data(self, year: int) -> dict[str, list[float]]:
        """Lấy dữ liệu 12 tháng trong năm (đơn vị kWh, index 0 = tháng 1)."""
        resp = self._request(
            "GET",
            URL_GET_YEAR_DATA,
            params={"deviceId": self.device_sn, "year": str(year)},
            requires_auth=True,
        )
        data = resp.get("data") or {}
        if not isinstance(data, dict):
            data = {}

        result: dict[str, list[float]] = {}
        for key in ("pv", "grid", "homeload", "essentialLoad", "bat", "batF"):
            item = data.get(key)
            raw_vals = item.get("tableValueInfo") if isinstance(item, dict) else None
            vals = _kwh_list_from_tenths(raw_vals)
            if len(vals) < 12:
                vals = vals + [0.0] * (12 - len(vals))
            result[key] = vals[:12]
        return result

    def get_month_data(self, year: int, month: int) -> dict[str, list[float]]:
        """Lấy dữ liệu từng ngày trong tháng (đơn vị kWh)."""
        resp = self._request(
            "GET",
            URL_GET_MONTH_DATA,
            params={"deviceId": self.device_sn, "year": str(year), "month": str(month)},
            requires_auth=True,
        )
        data = resp.get("data") or {}
        if not isinstance(data, dict):
            data = {}

        result: dict[str, list[float]] = {}
        for key in ("pv", "grid", "homeload", "essentialLoad", "bat", "batF"):
            item = data.get(key)
            raw_vals = item.get("tableValueInfo") if isinstance(item, dict) else None
            result[key] = _kwh_list_from_tenths(raw_vals)
        return result

    def get_day_detail(self, query_date: str) -> dict[str, Any]:
        """Lấy tổng sản lượng ngày + chuỗi 288 điểm công suất (5 phút/điểm) từ /lesvr/getAllDayData."""
        summary = {
            "date": query_date,
            "pv_kwh": 0.0,
            "grid_import_kwh": 0.0,
            "grid_export_kwh": 0.0,
            "homeload_kwh": 0.0,
            "essential_kwh": 0.0,
            "total_load_kwh": 0.0,
            "solar_used_kwh": 0.0,
            "bat_charge_kwh": 0.0,
            "bat_discharge_kwh": 0.0,
            "source": "getAllDayData",
        }
        series: dict[str, list[float]] = {}

        try:
            resp = self._request(
                "GET",
                URL_GET_ALL_DAY_DATA,
                params={"deviceId": self.device_sn, "queryDate": query_date},
                requires_auth=True,
            )
            data = resp.get("data") or {}
            title_params = data.get("titleParams") if isinstance(data, dict) else None

            if isinstance(title_params, list):
                for item in title_params:
                    if not isinstance(item, dict):
                        continue
                    key = item.get("tableKey")
                    val_kwh = round(_finite_or_zero(item.get("tableValue")) / 10.0, 3)
                    raw_arr = item.get("tableValueInfo")
                    if key == "pv":
                        summary["pv_kwh"] = val_kwh
                    elif key == "grid":
                        summary["grid_import_kwh"] = val_kwh
                    elif key == "homeload":
                        summary["homeload_kwh"] = val_kwh
                    elif key == "essentialLoad":
                        summary["essential_kwh"] = val_kwh
                    elif key == "bat":
                        summary["bat_charge_kwh"] = val_kwh
                    elif key == "batF":
                        summary["bat_discharge_kwh"] = val_kwh

                    if isinstance(raw_arr, list) and key:
                        series[key] = [_finite_or_zero(x) for x in raw_arr]

            # Tính điện phát ngược lên lưới từ chuỗi 5 phút (điểm âm của grid)
            grid_arr = series.get("grid", [])
            if grid_arr:
                export_kwh = sum(-w for w in grid_arr if w < 0) * (5.0 / 60.0) / 1000.0
                summary["grid_export_kwh"] = round(export_kwh, 3)

            summary["total_load_kwh"] = round(summary["homeload_kwh"] + summary["essential_kwh"], 3)
            summary["solar_used_kwh"] = round(
                max(0.0, summary["total_load_kwh"] - summary["grid_import_kwh"] - summary["bat_discharge_kwh"]),
                3,
            )

            # Chuẩn hóa thành danh sách điểm theo timestamp YYYY-MM-DD HH:MM:00
            points: list[dict[str, Any]] = []
            max_len = max((len(v) for v in series.values()), default=0)
            if max_len > 0:
                base_dt = dt.datetime.strptime(query_date, "%Y-%m-%d")
                for idx in range(min(max_len, 288)):
                    ts_str = (base_dt + dt.timedelta(minutes=idx * 5)).strftime("%Y-%m-%d %H:%M:00")
                    points.append(
                        {
                            "timestamp": ts_str,
                            "pv_w": series.get("pv", [0.0] * max_len)[idx] if idx < len(series.get("pv", [])) else 0.0,
                            "grid_w": series.get("grid", [0.0] * max_len)[idx] if idx < len(series.get("grid", [])) else 0.0,
                            "load_w": series.get("homeload", [0.0] * max_len)[idx] if idx < len(series.get("homeload", [])) else 0.0,
                            "essential_w": series.get("essentialLoad", [0.0] * max_len)[idx] if idx < len(series.get("essentialLoad", [])) else 0.0,
                            "bat_w": series.get("bat", [0.0] * max_len)[idx] if idx < len(series.get("bat", [])) else 0.0,
                        }
                    )

            return {"summary": summary, "points": points}
        except LumentreeApiError:
            # Fallback sang legacy endpoint nếu thiết bị không hỗ trợ getAllDayData
            params = {"deviceId": self.device_sn, "queryDate": query_date}
            summary["source"] = "legacy_day"
            try:
                pv_resp = self._request("GET", URL_GET_PV_DAY_DATA, params=params, requires_auth=True)
                pv_val = (pv_resp.get("data") or {}).get("pv", {}).get("tableValue")
                summary["pv_kwh"] = round(_finite_or_zero(pv_val) / 10.0, 3)
            except LumentreeApiError:
                pass
            try:
                other_resp = self._request("GET", URL_GET_OTHER_DAY_DATA, params=params, requires_auth=True)
                other_data = other_resp.get("data") or {}
                summary["grid_import_kwh"] = round(_finite_or_zero((other_data.get("grid") or {}).get("tableValue")) / 10.0, 3)
                summary["homeload_kwh"] = round(_finite_or_zero((other_data.get("homeload") or {}).get("tableValue")) / 10.0, 3)
                summary["essential_kwh"] = round(_finite_or_zero((other_data.get("essentialLoad") or {}).get("tableValue")) / 10.0, 3)
                summary["total_load_kwh"] = round(summary["homeload_kwh"] + summary["essential_kwh"], 3)
                summary["solar_used_kwh"] = round(max(0.0, summary["total_load_kwh"] - summary["grid_import_kwh"]), 3)
            except LumentreeApiError:
                pass
            return {"summary": summary, "points": []}

    def get_today_detail(self) -> dict[str, Any]:
        return self.get_day_detail(today_vn().isoformat())
