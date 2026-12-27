import Foundation

enum EvnCalculator {
    static let defaultTiers: [EvnTier] = [
        EvnTier(tierIndex: 1, tierName: "Bậc 1 (0 - 50 kWh)", limitKwh: 50, priceVnd: 1893),
        EvnTier(tierIndex: 2, tierName: "Bậc 2 (51 - 100 kWh)", limitKwh: 50, priceVnd: 1956),
        EvnTier(tierIndex: 3, tierName: "Bậc 3 (101 - 200 kWh)", limitKwh: 100, priceVnd: 2271),
        EvnTier(tierIndex: 4, tierName: "Bậc 4 (201 - 300 kWh)", limitKwh: 100, priceVnd: 2860),
        EvnTier(tierIndex: 5, tierName: "Bậc 5 (301 - 400 kWh)", limitKwh: 100, priceVnd: 3197),
        EvnTier(tierIndex: 6, tierName: "Bậc 6 (401 kWh trở lên)", limitKwh: nil, priceVnd: 3302),
    ]

    static func calculateBill(kwh: Double, vatPercent: Double, tiers: [EvnTier]) -> EvnBill {
        let sorted = tiers.sorted { $0.tierIndex < $1.tierIndex }
        var remaining = max(0, kwh)
        var subtotal = 0.0
        var breakdown: [EvnTierBreakdown] = []

        for t in sorted {
            if remaining <= 0 { break }
            let used = t.limitKwh.map { min(remaining, $0) } ?? remaining
            let amount = used * t.priceVnd
            subtotal += amount
            remaining -= used
            breakdown.append(
                EvnTierBreakdown(
                    tierIndex: t.tierIndex,
                    tierName: t.tierName,
                    kwh: (used * 100).rounded() / 100,
                    priceVnd: Int(t.priceVnd.rounded()),
                    amountVnd: Int(amount.rounded())
                )
            )
        }

        let vatAmount = subtotal * (vatPercent / 100.0)
        return EvnBill(
            kwh: (max(0, kwh) * 100).rounded() / 100,
            subtotalVnd: Int(subtotal.rounded()),
            vatPercent: vatPercent,
            vatAmountVnd: Int(vatAmount.rounded()),
            totalVnd: Int((subtotal + vatAmount).rounded()),
            breakdown: breakdown
        )
    }

    static func buildMonthlyEconomics(
        daily: [DailyEnergy],
        tiers: [EvnTier],
        vatPercent: Double,
        customPrice: Double
    ) -> [MonthlyEconomics] {
        let grouped = Dictionary(grouping: daily) { String($0.date.prefix(7)) }
        let months = grouped.keys.sorted()

        return months.map { ym in
            let rows = grouped[ym] ?? []
            let pv = rows.reduce(0.0) { $0 + $1.pvKwh }
            let gIn = rows.reduce(0.0) { $0 + $1.gridImportKwh }
            let gOut = rows.reduce(0.0) { $0 + $1.gridExportKwh }
            let load = rows.reduce(0.0) { $0 + $1.totalLoadKwh }
            let bC = rows.reduce(0.0) { $0 + $1.batChargeKwh }
            let bD = rows.reduce(0.0) { $0 + $1.batDischargeKwh }
            let solUsed = max(0, load - gIn - bD)

            let evn = calculateBill(kwh: gIn, vatPercent: vatPercent, tiers: tiers)
            let base = calculateBill(kwh: load, vatPercent: vatPercent, tiers: tiers)
            let sav = max(0, base.totalVnd - evn.totalVnd)
            let custSav = Int((solUsed * customPrice * (1.0 + vatPercent / 100.0)).rounded())

            return MonthlyEconomics(
                yearMonth: ym,
                daysCount: rows.count,
                pvKwh: (pv * 100).rounded() / 100,
                solarUsedKwh: (solUsed * 100).rounded() / 100,
                gridImportKwh: (gIn * 100).rounded() / 100,
                gridExportKwh: (gOut * 100).rounded() / 100,
                totalLoadKwh: (load * 100).rounded() / 100,
                batChargeKwh: (bC * 100).rounded() / 100,
                batDischargeKwh: (bD * 100).rounded() / 100,
                evnBill: evn,
                baselineBillVnd: base.totalVnd,
                savingsVnd: sav,
                customSavingsVnd: custSav
            )
        }
    }
}
