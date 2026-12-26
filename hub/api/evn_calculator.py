"""Bộ tính toán điện năng và biểu giá điện bậc thang EVN."""

from __future__ import annotations

from typing import Any


def calculate_evn_bill(
    kwh: float,
    vat_percent: float,
    tiers: list[dict[str, Any]],
) -> dict[str, Any]:
    """Tính tiền điện lũy tiến từng bậc theo cấu hình biểu giá động."""
    kwh = max(0.0, float(kwh))
    vat_percent = max(0.0, float(vat_percent))
    sorted_tiers = sorted(tiers, key=lambda x: int(x.get("tier_index", 0)))

    remaining = kwh
    subtotal = 0.0
    breakdown: list[dict[str, Any]] = []

    for idx, tier in enumerate(sorted_tiers, start=1):
        if remaining <= 0:
            break
        limit_raw = tier.get("limit_kwh", tier.get("limit"))
        limit = float(limit_raw) if limit_raw not in (None, "", "null") else None
        price = max(0.0, float(tier.get("price_vnd", tier.get("price", 0))))
        used = remaining if limit is None else min(remaining, limit)
        amount = used * price
        subtotal += amount
        remaining -= used
        breakdown.append(
            {
                "tier_index": int(tier.get("tier_index", idx)),
                "tier_name": str(tier.get("tier_name", tier.get("name", f"Bậc {idx}"))),
                "kwh": round(used, 2),
                "price_vnd": round(price),
                "amount_vnd": round(amount),
            }
        )

    vat_amount = subtotal * (vat_percent / 100.0)
    total = subtotal + vat_amount

    return {
        "kwh": round(kwh, 2),
        "subtotal_vnd": round(subtotal),
        "vat_percent": vat_percent,
        "vat_amount_vnd": round(vat_amount),
        "total_vnd": round(total),
        "breakdown": breakdown,
    }


def calculate_monthly_economics(
    pv_kwh: float,
    grid_import_kwh: float,
    grid_export_kwh: float,
    total_load_kwh: float,
    bat_charge_kwh: float,
    bat_discharge_kwh: float,
    vat_percent: float,
    tiers: list[dict[str, Any]],
    custom_unit_price_vnd: float = 2500.0,
) -> dict[str, Any]:
    """Tính toán cân bằng điện năng và tiền điện tiết kiệm trong tháng.

    Lưu ý:
    - Không cộng trùng điện sạc/xả pin vào tiêu thụ.
    - Không mặc định điện phát ngược lên lưới được EVN thanh toán.
    - Điện NLMT cấp cho tải = max(0, total_load_kwh - grid_import_kwh - bat_discharge_kwh).
    """
    pv_kwh = max(0.0, float(pv_kwh))
    grid_import_kwh = max(0.0, float(grid_import_kwh))
    grid_export_kwh = max(0.0, float(grid_export_kwh))
    total_load_kwh = max(0.0, float(total_load_kwh))
    bat_charge_kwh = max(0.0, float(bat_charge_kwh))
    bat_discharge_kwh = max(0.0, float(bat_discharge_kwh))

    solar_used_kwh = max(0.0, total_load_kwh - grid_import_kwh - bat_discharge_kwh)

    # 1. Tính theo biểu giá bậc thang EVN
    evn_bill = calculate_evn_bill(grid_import_kwh, vat_percent=vat_percent, tiers=tiers)
    baseline_bill = calculate_evn_bill(total_load_kwh, vat_percent=vat_percent, tiers=tiers)
    savings_tiered_vnd = max(0, baseline_bill["total_vnd"] - evn_bill["total_vnd"])

    # 2. Tính theo đơn giá tùy chỉnh (đồng/kWh)
    custom_price = max(0.0, float(custom_unit_price_vnd))
    custom_evn_vnd = round(grid_import_kwh * custom_price * (1.0 + vat_percent / 100.0))
    custom_baseline_vnd = round(total_load_kwh * custom_price * (1.0 + vat_percent / 100.0))
    savings_custom_vnd = round(solar_used_kwh * custom_price * (1.0 + vat_percent / 100.0))

    return {
        "pv_kwh": round(pv_kwh, 2),
        "solar_used_kwh": round(solar_used_kwh, 2),
        "grid_import_kwh": round(grid_import_kwh, 2),
        "grid_export_kwh": round(grid_export_kwh, 2),
        "total_load_kwh": round(total_load_kwh, 2),
        "bat_charge_kwh": round(bat_charge_kwh, 2),
        "bat_discharge_kwh": round(bat_discharge_kwh, 2),
        "evn_bill": evn_bill,
        "baseline_bill_vnd": baseline_bill["total_vnd"],
        "savings_vnd": savings_tiered_vnd,
        "custom_calc": {
            "unit_price_vnd": round(custom_price),
            "evn_bill_vnd": custom_evn_vnd,
            "baseline_bill_vnd": custom_baseline_vnd,
            "savings_vnd": savings_custom_vnd,
        },
        "is_estimated": total_load_kwh <= 0.0 and pv_kwh > 0.0,
    }
