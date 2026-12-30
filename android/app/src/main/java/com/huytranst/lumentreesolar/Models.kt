package com.huytranst.lumentreesolar

data class RealtimeData(
    val pvPowerW: Double? = null,
    val pv1VoltageV: Double? = null,
    val batterySocPct: Double? = null,
    val batteryPowerW: Double? = null,
    val batteryVoltageV: Double? = null,
    val gridPowerW: Double? = null,
    val gridStatus: String? = null,
    val gridVoltageV: Double? = null,
    val loadPowerW: Double? = null,
    val acOutVoltageV: Double? = null,
    val acOutFreqHz: Double? = null,
    val deviceTempC: Double? = null,
    val updatedAt: String? = null,
)

data class DailyEnergy(
    val date: String,
    val pvKwh: Double = 0.0,
    val gridImportKwh: Double = 0.0,
    val gridExportKwh: Double = 0.0,
    val homeloadKwh: Double = 0.0,
    val essentialKwh: Double = 0.0,
    val totalLoadKwh: Double = 0.0,
    val solarUsedKwh: Double = 0.0,
    val batChargeKwh: Double = 0.0,
    val batDischargeKwh: Double = 0.0,
)

data class PowerPoint(
    val timestamp: String,
    val pvW: Double,
    val gridW: Double,
    val loadW: Double,
)

data class EvnTier(
    val tierIndex: Int,
    val tierName: String,
    val limitKwh: Double?,
    val priceVnd: Double,
)

data class EvnTierBreakdown(
    val tierIndex: Int,
    val tierName: String,
    val kwh: Double,
    val priceVnd: Long,
    val amountVnd: Long,
)

data class EvnBill(
    val kwh: Double,
    val subtotalVnd: Long,
    val vatPercent: Double,
    val vatAmountVnd: Long,
    val totalVnd: Long,
    val breakdown: List<EvnTierBreakdown>,
)

data class MonthlyEconomics(
    val yearMonth: String,
    val daysCount: Int,
    val pvKwh: Double,
    val solarUsedKwh: Double,
    val gridImportKwh: Double,
    val gridExportKwh: Double,
    val totalLoadKwh: Double,
    val evnBill: EvnBill,
    val baselineBillVnd: Long,
    val savingsVnd: Long,
    val customSavingsVnd: Long,
)

data class AppSettings(
    val deviceID: String = "",
    val systemPowerKw: Double = 4.0,
    val pollIntervalSec: Int = 5,
    val vatPercent: Double = 8.0,
    val customUnitPriceVnd: Double = 2500.0,
    val ntfyEnabled: Boolean = false,
    val ntfyServerURL: String = "https://ntfy.sh",
    val ntfyTopic: String = "",
    val ntfyToken: String = "",
    val themeMode: String = "light",
)
