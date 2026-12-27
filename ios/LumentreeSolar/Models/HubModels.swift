import Foundation

struct DeviceInfo: Codable {
    var deviceID: String
    var deviceSN: String
    var deviceType: String
    var ratedPowerKw: Double
}

struct RealtimeData: Codable {
    var pvPowerW: Double?
    var pv1PowerW: Double?
    var pv1VoltageV: Double?
    var pv2PowerW: Double?
    var pv2VoltageV: Double?
    var batterySocPct: Double?
    var batteryPowerW: Double?
    var batteryStatus: String?
    var batteryVoltageV: Double?
    var batteryCurrentA: Double?
    var gridPowerW: Double?
    var gridStatus: String?
    var gridVoltageV: Double?
    var loadPowerW: Double?
    var acOutPowerW: Double?
    var acOutVoltageV: Double?
    var acOutFreqHz: Double?
    var deviceTempC: Double?
    var inverterStatus: String?
    var updatedAt: String?
}

struct DailyEnergy: Codable, Identifiable {
    var id: String { date }
    let date: String
    var pvKwh: Double
    var gridImportKwh: Double
    var gridExportKwh: Double
    var homeloadKwh: Double
    var essentialKwh: Double
    var totalLoadKwh: Double
    var solarUsedKwh: Double
    var batChargeKwh: Double
    var batDischargeKwh: Double
}

struct PowerPoint: Codable, Identifiable {
    var id: String { timestamp }
    let timestamp: String
    let pvW: Double
    let gridW: Double
    let loadW: Double
    let essentialW: Double
    let batW: Double
}

struct EvnTier: Codable, Identifiable {
    var id: Int { tierIndex }
    var tierIndex: Int
    var tierName: String
    var limitKwh: Double?
    var priceVnd: Double
}

struct EvnTierBreakdown: Identifiable {
    var id: Int { tierIndex }
    let tierIndex: Int
    let tierName: String
    let kwh: Double
    let priceVnd: Int
    let amountVnd: Int
}

struct EvnBill {
    let kwh: Double
    let subtotalVnd: Int
    let vatPercent: Double
    let vatAmountVnd: Int
    let totalVnd: Int
    let breakdown: [EvnTierBreakdown]
}

struct MonthlyEconomics: Identifiable {
    var id: String { yearMonth }
    let yearMonth: String
    let daysCount: Int
    let pvKwh: Double
    let solarUsedKwh: Double
    let gridImportKwh: Double
    let gridExportKwh: Double
    let totalLoadKwh: Double
    let batChargeKwh: Double
    let batDischargeKwh: Double
    let evnBill: EvnBill
    let baselineBillVnd: Int
    let savingsVnd: Int
    let customSavingsVnd: Int
}

struct AlertLog: Codable, Identifiable {
    let id: String
    let title: String
    let message: String
    let createdAt: String
    var resolved: Bool
}

struct AppSettings: Codable {
    var deviceID: String = "H250521206"
    var systemPowerKw: Double = 4.0
    var pollIntervalSec: Int = 5
    var vatPercent: Double = 8.0
    var customUnitPriceVnd: Double = 2500
    var theme: String = "light"
    var ntfyEnabled: Bool = false
    var ntfyServerURL: String = "https://ntfy.sh"
    var ntfyTopic: String = ""
    var ntfyToken: String = ""
    var pvZeroAlertEnabled: Bool = true
    var pvZeroThresholdW: Double = 0
}
