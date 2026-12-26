import Foundation

struct DashboardResponse: Codable {
    let ok: Bool
    let hub_time: String?
    let device: DeviceInfo?
    let realtime: RealtimeSnapshot
    let today: DailyEnergy?
    let today_series: [PowerPoint]?
    let alerts_active: [AlertItem]?
}

struct DeviceInfo: Codable {
    let device_id: String
    let device_sn: String?
    let name: String?
    let device_type: String?
    let rated_power_kw: Double?
}

struct RealtimeSnapshot: Codable {
    let connected: Bool
    let is_fresh: Bool
    let data_age_sec: Double?
    let error: String?
    let data: RealtimeData
}

struct RealtimeData: Codable {
    let pv_power_w: Double?
    let pv1_power_w: Double?
    let pv1_voltage_v: Double?
    let pv2_power_w: Double?
    let pv2_voltage_v: Double?
    let battery_soc_pct: Double?
    let battery_power_w: Double?
    let battery_status: String?
    let battery_voltage_v: Double?
    let battery_current_a: Double?
    let grid_power_w: Double?
    let grid_status: String?
    let grid_voltage_v: Double?
    let load_power_w: Double?
    let ac_out_power_w: Double?
    let ac_out_voltage_v: Double?
    let ac_out_freq_hz: Double?
    let device_temp_c: Double?
    let inverter_status: String?
    let error_code: String?
    let updated_at: String?
    let timestamp: String?
}

struct DailyEnergy: Codable, Identifiable {
    var id: String { date }
    let date: String
    let pv_kwh: Double
    let grid_import_kwh: Double
    let grid_export_kwh: Double
    let homeload_kwh: Double
    let essential_kwh: Double
    let total_load_kwh: Double
    let solar_used_kwh: Double
    let bat_charge_kwh: Double
    let bat_discharge_kwh: Double
}

struct PowerPoint: Codable, Identifiable {
    var id: String { timestamp }
    let timestamp: String
    let pv_w: Double
    let grid_w: Double
    let load_w: Double
    let essential_w: Double
    let bat_w: Double
}

struct MonthsHistoryResponse: Codable {
    let ok: Bool
    let months: [MonthlyEconomics]
}

struct EvnAnalyticsResponse: Codable {
    let ok: Bool
    let months: [MonthlyEconomics]
    let totals: TotalsSummary
    let lifetime_savings_vnd: Int
}

struct MonthlyEconomics: Codable, Identifiable {
    var id: String { year_month }
    let year_month: String
    let pv_kwh: Double
    let solar_used_kwh: Double
    let grid_import_kwh: Double
    let grid_export_kwh: Double
    let total_load_kwh: Double
    let bat_charge_kwh: Double
    let bat_discharge_kwh: Double
    let evn_bill: EvnBill?
    let baseline_bill_vnd: Int?
    let savings_vnd: Int?
}

struct EvnBill: Codable {
    let kwh: Double
    let subtotal_vnd: Int
    let vat_percent: Double
    let vat_amount_vnd: Int
    let total_vnd: Int
    let breakdown: [EvnTierBreakdown]
}

struct EvnTierBreakdown: Codable, Identifiable {
    var id: Int { tier_index }
    let tier_index: Int
    let tier_name: String
    let kwh: Double
    let price_vnd: Int
    let amount_vnd: Int
}

struct TotalsSummary: Codable {
    let pv_kwh: Double
    let solar_used_kwh: Double
    let grid_import_kwh: Double
    let grid_export_kwh: Double
    let total_load_kwh: Double
    let evn_bill_vnd: Int
    let baseline_bill_vnd: Int
    let savings_vnd: Int
    let custom_savings_vnd: Int?
}

struct AlertItem: Codable, Identifiable {
    let id: Int
    let device_id: String
    let alert_type: String
    let severity: String
    let title: String
    let message: String
    let resolved: Int
    let created_at: String
}

struct AlertsResponse: Codable {
    let ok: Bool
    let alerts: [AlertItem]
}

struct HubSettingsResponse: Codable {
    let ok: Bool
    let settings: HubSettings
}

struct HubSettings: Codable {
    var device_id: String
    var system_power_kw: Double
    var poll_interval_sec: Int
    var vat_percent: Double
    var custom_unit_price_vnd: Double
    var ntfy_enabled: Bool
    var ntfy_server_url: String
    var ntfy_topic: String
    var ntfy_token: String
    var ntfy_priority: String
    var pv_zero_alert_enabled: Bool
    var pv_zero_threshold_w: Double
}

struct GenericOkResponse: Codable {
    let ok: Bool
    let message: String?
    let error: String?
    let status: String?
}
