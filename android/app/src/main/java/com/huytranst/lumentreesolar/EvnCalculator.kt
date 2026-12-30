package com.huytranst.lumentreesolar

import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToLong

object EvnCalculator {
    val defaultTiers = listOf(
        EvnTier(1, "Bậc 1 (0 - 50 kWh)", 50.0, 1893.0),
        EvnTier(2, "Bậc 2 (51 - 100 kWh)", 50.0, 1956.0),
        EvnTier(3, "Bậc 3 (101 - 200 kWh)", 100.0, 2271.0),
        EvnTier(4, "Bậc 4 (201 - 300 kWh)", 100.0, 2860.0),
        EvnTier(5, "Bậc 5 (301 - 400 kWh)", 100.0, 3197.0),
        EvnTier(6, "Bậc 6 (401 kWh trở lên)", null, 3302.0),
    )

    fun calculateBill(kwh: Double, vatPercent: Double, tiers: List<EvnTier>): EvnBill {
        var remaining = max(0.0, kwh)
        var subtotal = 0.0
        val breakdown = mutableListOf<EvnTierBreakdown>()

        for (t in tiers.sortedBy { it.tierIndex }) {
            if (remaining <= 0) break
            val used = if (t.limitKwh != null) min(remaining, t.limitKwh) else remaining
            val amount = used * t.priceVnd
            subtotal += amount
            remaining -= used
            breakdown.add(
                EvnTierBreakdown(
                    tierIndex = t.tierIndex,
                    tierName = t.tierName,
                    kwh = Math.round(used * 100.0) / 100.0,
                    priceVnd = t.priceVnd.roundToLong(),
                    amountVnd = amount.roundToLong(),
                )
            )
        }

        val vatAmt = subtotal * (vatPercent / 100.0)
        return EvnBill(
            kwh = Math.round(max(0.0, kwh) * 100.0) / 100.0,
            subtotalVnd = subtotal.roundToLong(),
            vatPercent = vatPercent,
            vatAmountVnd = vatAmt.roundToLong(),
            totalVnd = (subtotal + vatAmt).roundToLong(),
            breakdown = breakdown,
        )
    }

    fun buildMonthlyEconomics(
        daily: List<DailyEnergy>,
        tiers: List<EvnTier>,
        vatPercent: Double,
        customPrice: Double,
    ): List<MonthlyEconomics> {
        return daily.groupBy { it.date.take(7) }
            .toSortedMap()
            .map { (ym, rows) ->
                val pv = rows.sumOf { it.pvKwh }
                val gIn = rows.sumOf { it.gridImportKwh }
                val gOut = rows.sumOf { it.gridExportKwh }
                val load = rows.sumOf { it.totalLoadKwh }
                val bD = rows.sumOf { it.batDischargeKwh }
                val solUsed = max(0.0, load - gIn - bD)

                val evn = calculateBill(gIn, vatPercent, tiers)
                val base = calculateBill(load, vatPercent, tiers)
                val sav = max(0L, base.totalVnd - evn.totalVnd)
                val custSav = (solUsed * customPrice * (1.0 + vatPercent / 100.0)).roundToLong()

                MonthlyEconomics(
                    yearMonth = ym,
                    daysCount = rows.size,
                    pvKwh = Math.round(pv * 100.0) / 100.0,
                    solarUsedKwh = Math.round(solUsed * 100.0) / 100.0,
                    gridImportKwh = Math.round(gIn * 100.0) / 100.0,
                    gridExportKwh = Math.round(gOut * 100.0) / 100.0,
                    totalLoadKwh = Math.round(load * 100.0) / 100.0,
                    evnBill = evn,
                    baselineBillVnd = base.totalVnd,
                    savingsVnd = sav,
                    customSavingsVnd = custSav,
                )
            }
    }
}
