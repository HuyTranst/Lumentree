import SwiftUI

struct CalculatorView: View {
    @ObservedObject var hub: HubClient
    @State private var customPriceText: String = "2500"

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack {
                    Text("Tính Tiền Điện EVN")
                        .font(.title2.bold())
                    Spacer()
                }

                if let analytics = hub.evnAnalytics {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        SummaryCard(title: "Nếu không có NLMT", val: formatVND(analytics.totals.baseline_bill_vnd), color: .primary)
                        SummaryCard(title: "Thực tế trả EVN", val: formatVND(analytics.totals.evn_bill_vnd), color: .orange)
                        SummaryCard(title: "Tiết kiệm (bậc thang)", val: formatVND(analytics.totals.savings_vnd), color: .green)
                        SummaryCard(title: "Tổng tích lũy HUB", val: formatVND(analytics.lifetime_savings_vnd), color: .blue)
                    }

                    // Tùy chỉnh đơn giá
                    HStack {
                        Text("Đơn giá tùy chỉnh (đ/kWh):")
                            .font(.subheadline)
                        TextField("2500", text: $customPriceText)
                            .keyboardType(.numberPad)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 90)
                        Button("Tính lại") {
                            let p = Int(customPriceText) ?? 2500
                            Task { await hub.fetchAnalytics(customPrice: p) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))

                    // Bảng chi tiết từng tháng
                    ForEach(analytics.months) { m in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Tháng \(m.year_month)")
                                    .font(.headline)
                                Spacer()
                                Text("Tiết kiệm \(formatVND(m.savings_vnd ?? 0))")
                                    .font(.subheadline.bold())
                                    .foregroundColor(.green)
                            }
                            HStack {
                                Text("Không NLMT: \(formatVND(m.baseline_bill_vnd ?? 0))")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text("Trả EVN: \(formatVND(m.evn_bill?.total_vnd ?? 0))")
                                    .font(.caption.bold())
                                    .foregroundColor(.orange)
                            }
                        }
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                    }

                    // Bậc thang tháng gần nhất
                    if let latest = analytics.months.last, let breakdown = latest.evn_bill?.breakdown, !breakdown.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Chi tiết bậc thang EVN (\(latest.year_month))")
                                .font(.headline)
                            ForEach(breakdown) { tier in
                                HStack {
                                    Text(tier.tier_name)
                                        .font(.caption)
                                    Spacer()
                                    Text("\(String(format: "%.1f", tier.kwh)) kWh")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    Text(formatVND(tier.amount_vnd))
                                        .font(.caption.bold())
                                        .frame(width: 90, alignment: .trailing)
                                }
                            }
                        }
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                    }
                } else {
                    ProgressView("Đang tải dữ liệu tính toán...")
                        .padding(.top, 40)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 100)
        }
        .task {
            let p = Int(customPriceText) ?? 2500
            await hub.fetchAnalytics(customPrice: p)
        }
    }
}

private struct SummaryCard: View {
    let title: String
    let val: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(val)
                .font(.headline.bold())
                .foregroundColor(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
