import SwiftUI
import Charts

struct DataView: View {
    @ObservedObject var hub: HubClient
    @State private var selectedRange: Int = 3

    var body: some View {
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
                    .onChange(of: selectedRange) { newVal in
                        Task { await hub.fetchHistory(range: newVal) }
                    }

                    Button {
                        Task { await hub.triggerSync() }
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.bordered)
                }

                // Biểu đồ cột so sánh tháng
                if !hub.monthsData.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Sản lượng & Tiêu thụ theo tháng (kWh)")
                            .font(.headline)
                        Chart(hub.monthsData) { m in
                            BarMark(
                                x: .value("Tháng", m.year_month),
                                y: .value("PV", m.pv_kwh)
                            )
                            .foregroundStyle(.yellow)
                            .position(by: .value("Loại", "PV"))

                            BarMark(
                                x: .value("Tháng", m.year_month),
                                y: .value("Tiêu thụ", m.total_load_kwh)
                            )
                            .foregroundStyle(.green)
                            .position(by: .value("Loại", "Tiêu thụ"))

                            BarMark(
                                x: .value("Tháng", m.year_month),
                                y: .value("EVN", m.grid_import_kwh)
                            )
                            .foregroundStyle(.orange)
                            .position(by: .value("Loại", "EVN"))
                        }
                        .frame(height: 220)
                    }
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                }

                // Danh sách chi tiết từng tháng
                ForEach(hub.monthsData) { m in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Tháng \(m.year_month)")
                                .font(.headline)
                            Spacer()
                            Text("Tiết kiệm: \(formatVND(m.savings_vnd ?? 0))")
                                .font(.caption.bold())
                                .foregroundColor(.green)
                        }
                        Divider()
                        GridRowText(label: "NLMT sản xuất", val: "\(String(format: "%.2f", m.pv_kwh)) kWh")
                        GridRowText(label: "NLMT cấp cho tải", val: "\(String(format: "%.2f", m.solar_used_kwh)) kWh")
                        GridRowText(label: "Mua từ EVN", val: "\(String(format: "%.2f", m.grid_import_kwh)) kWh")
                        GridRowText(label: "Phát ngược lưới", val: "\(String(format: "%.2f", m.grid_export_kwh)) kWh")
                        GridRowText(label: "Tổng tiêu thụ", val: "\(String(format: "%.2f", m.total_load_kwh)) kWh")
                    }
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 100)
        }
        .task {
            await hub.fetchHistory(range: selectedRange)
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
