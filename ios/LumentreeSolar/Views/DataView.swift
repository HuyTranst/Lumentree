import SwiftUI
import Charts

struct DataView: View {
    @ObservedObject var store: SolarStore
    @State private var selectedRange: Int = 3

    var body: some View {
        let months = store.monthlyEconomics(range: selectedRange)

        ScrollView {
            VStack(spacing: 14) {
                HStack {
                    Text("Dữ Liệu Lịch Sử")
                        .font(.title2.bold())
                    Spacer()
                    Picker("Khoảng", selection: $selectedRange) {
                        Text("1 tháng").tag(1)
                        Text("3 tháng").tag(3)
                        Text("6 tháng").tag(6)
                        Text("12 tháng").tag(12)
                    }
                    .pickerStyle(.menu)

                    Button {
                        Task { await store.syncLast3Months(forceAll: true) }
                    } label: {
                        if store.isSyncing {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                    }
                    .buttonStyle(.bordered)
                }

                if !store.syncStatusText.isEmpty {
                    Text(store.syncStatusText)
                        .font(.caption)
                        .foregroundColor(store.syncStatusText.hasPrefix("Lỗi") ? .red : .secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if !months.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Sản lượng & Tiêu thụ theo tháng (kWh)")
                            .font(.headline)
                        Chart(months) { m in
                            BarMark(x: .value("Tháng", m.yearMonth), y: .value("PV", m.pvKwh))
                                .foregroundStyle(.yellow)
                                .position(by: .value("Loại", "PV"))

                            BarMark(x: .value("Tháng", m.yearMonth), y: .value("Tiêu thụ", m.totalLoadKwh))
                                .foregroundStyle(.green)
                                .position(by: .value("Loại", "Tiêu thụ"))

                            BarMark(x: .value("Tháng", m.yearMonth), y: .value("EVN", m.gridImportKwh))
                                .foregroundStyle(.orange)
                                .position(by: .value("Loại", "EVN"))
                        }
                        .frame(height: 220)
                    }
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                }

                ForEach(months) { m in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Tháng \(m.yearMonth)")
                                .font(.headline)
                            Spacer()
                            Text("Tiết kiệm: \(formatVND(m.savingsVnd))")
                                .font(.caption.bold())
                                .foregroundColor(.green)
                        }
                        Divider()
                        GridRowText(label: "NLMT sản xuất", val: "\(String(format: "%.2f", m.pvKwh)) kWh")
                        GridRowText(label: "NLMT cấp cho tải", val: "\(String(format: "%.2f", m.solarUsedKwh)) kWh")
                        GridRowText(label: "Mua từ EVN", val: "\(String(format: "%.2f", m.gridImportKwh)) kWh")
                        GridRowText(label: "Phát ngược lưới", val: "\(String(format: "%.2f", m.gridExportKwh)) kWh")
                        GridRowText(label: "Tổng tiêu thụ", val: "\(String(format: "%.2f", m.totalLoadKwh)) kWh")
                    }
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 100)
        }
    }
}

private struct GridRowText: View {
    let label: String
    let val: String
    var body: some View {
        HStack {
            Text(label).font(.subheadline).foregroundColor(.secondary)
            Spacer()
            Text(val).font(.subheadline.bold())
        }
    }
}

func formatVND(_ amount: Int) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.groupingSeparator = "."
    let str = formatter.string(from: NSNumber(value: amount)) ?? "\(amount)"
    return "\(str) đ"
}
