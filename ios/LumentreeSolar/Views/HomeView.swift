import SwiftUI
import Charts

struct HomeView: View {
    @ObservedObject var store: SolarStore

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                // Header
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Solar Energy Pro")
                            .font(.title2.bold())
                        Text("Thiết bị: \(store.settings.deviceID) \(store.deviceInfo.deviceType.isEmpty ? "" : "• " + store.deviceInfo.deviceType)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Label(
                        store.mqttConnected ? "Online" : "Đang kết nối",
                        systemImage: store.mqttConnected ? "checkmark.circle.fill" : "antenna.radiowaves.left.and.right"
                    )
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background((store.mqttConnected ? Color.green : Color.orange).opacity(0.15))
                    .foregroundColor(store.mqttConnected ? .green : .orange)
                    .clipShape(Capsule())
                }

                // Cảnh báo chưa xử lý
                if let first = store.alerts.first(where: { !$0.resolved }) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(first.title)
                                .font(.subheadline.bold())
                                .foregroundColor(.red)
                            Text(first.message)
                                .font(.caption)
                                .foregroundColor(.red.opacity(0.9))
                        }
                        Spacer()
                        Button("Đã xem") {
                            store.ackAlerts()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .font(.caption.bold())
                    }
                    .padding(12)
                    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                }

                // Sơ đồ dòng điện
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Sơ đồ dòng điện thời gian thực")
                            .font(.headline)
                        Spacer()
                        Text(store.realtime.updatedAt ?? "--:--:--")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    PowerFlowView(data: store.realtime, isConnected: store.mqttConnected)
                }
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))

                // Thẻ thông số hôm nay
                let td = store.todayEnergy
                let rt = store.realtime
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    MetricBox(title: "Sản lượng PV", value: String(format: "%.2f kWh", td.pvKwh), sub: "PV: \(Int(rt.pvPowerW ?? 0)) W", color: .orange)
                    MetricBox(title: "Tiêu thụ hôm nay", value: String(format: "%.2f kWh", td.totalLoadKwh), sub: "Tải: \(Int(rt.loadPowerW ?? 0)) W", color: .green)
                    MetricBox(title: "Mua từ EVN", value: String(format: "%.2f kWh", td.gridImportKwh), sub: "Phát: \(String(format: "%.2f", td.gridExportKwh)) kWh", color: .red)
                    MetricBox(title: "Biến tần & Pin", value: rt.batterySocPct != nil ? "\(Int(rt.batterySocPct!))%" : "Không có pin", sub: "Nhiệt: \(rt.deviceTempC.map { String(format: "%.1f°C", $0) } ?? "--")", color: .blue)
                }

                // Biểu đồ công suất hôm nay
                let series = store.todaySeries
                if !series.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Công suất hôm nay (5 phút/điểm)")
                            .font(.headline)
                        Chart(series.indices, id: \.self) { idx in
                            let p = series[idx]
                            LineMark(x: .value("Thời gian", idx), y: .value("PV", p.pvW))
                                .foregroundStyle(.yellow)
                            LineMark(x: .value("Thời gian", idx), y: .value("Tải", p.loadW))
                                .foregroundStyle(.green)
                        }
                        .frame(height: 180)
                    }
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 100)
        }
        .refreshable {
            await store.refreshTodayOnly()
        }
    }
}

private struct MetricBox: View {
    let title: String
    let value: String
    let sub: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.bold())
                .foregroundColor(.secondary)
            Text(value)
                .font(.title3.bold())
                .foregroundColor(color)
            Text(sub)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
