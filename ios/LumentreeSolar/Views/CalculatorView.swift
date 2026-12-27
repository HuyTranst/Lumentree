import SwiftUI

struct CalculatorView: View {
    @ObservedObject var store: SolarStore
    @State private var customPriceText: String = "2500"

    var body: some View {
        let months = store.monthlyEconomics(range: 12)
        let totalBaseline = months.reduce(0) { $0 + $1.baselineBillVnd }
        let totalEvn = months.reduce(0) { $0 + $1.evnBill.totalVnd }
        let totalSavings = months.reduce(0) { $0 + $1.savingsVnd }
        let totalCustom = months.reduce(0) { $0 + $1.customSavingsVnd }

        ScrollView {
            VStack(spacing: 14) {
                HStack {
                    Text("Tính Tiền Điện EVN")
                        .font(.title2.bold())
                    Spacer()
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    SummaryCard(title: "Nếu không có NLMT", val: formatVND(totalBaseline), color: .primary)
                    SummaryCard(title: "Thực tế trả EVN", val: formatVND(totalEvn), color: .orange)
                    SummaryCard(title: "Tiết kiệm (bậc thang)", val: formatVND(totalSavings), color: .green)
                    SummaryCard(title: "Theo đơn giá tùy chỉnh", val: formatVND(totalCustom), color: .blue)
                }

                HStack {
                    Text("Đơn giá (đ/kWh):")
                        .font(.subheadline)
                    TextField("2500", text: $customPriceText)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                    Button("Tính lại") {
                        hideKeyboard()
                        if let val = Double(customPriceText) {
                            store.settings.customUnitPriceVnd = val
                            store.saveSettingsAndReconnect()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))

                ForEach(months) { m in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Tháng \(m.yearMonth)")
                                .font(.headline)
                            Spacer()
                            Text("Tiết kiệm \(formatVND(m.savingsVnd))")
                                .font(.subheadline.bold())
                                .foregroundColor(.green)
                        }
                        HStack {
                            Text("Không NLMT: \(formatVND(m.baselineBillVnd))")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                            Text("Trả EVN: \(formatVND(m.evnBill.totalVnd))")
                                .font(.caption.bold())
                                .foregroundColor(.orange)
                        }
                    }
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                }

                if let latest = months.last, !latest.evnBill.breakdown.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Chi tiết bậc thang EVN (\(latest.yearMonth))")
                            .font(.headline)
                        ForEach(latest.evnBill.breakdown) { tier in
                            HStack {
                                Text(tier.tierName).font(.caption)
                                Spacer()
                                Text("\(String(format: "%.1f", tier.kwh)) kWh")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Text(formatVND(tier.amountVnd))
                                    .font(.caption.bold())
                                    .frame(width: 90, alignment: .trailing)
                            }
                        }
                    }
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 100)
        }
        .scrollDismissesKeyboard(.interactively)
        .keyboardDismissToolbar()
        .onAppear {
            customPriceText = "\(Int(store.settings.customUnitPriceVnd))"
        }
    }
}

private struct SummaryCard: View {
    let title: String
    let val: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundColor(.secondary)
            Text(val).font(.headline.bold()).foregroundColor(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
