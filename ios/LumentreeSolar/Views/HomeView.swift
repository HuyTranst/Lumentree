import SwiftUI
import Charts

struct HomeView: View {
    @ObservedObject var hub: HubClient

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                // Header trạng thái
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Solar Energy Pro")
                            .font(.title2.bold())
                        Text("Thiết bị: \(hub.dashboard?.device?.device_id ?? "H250521206")")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Label(
                        hub.isHubReachable ? (hub.dashboard?.realtime.connected == true ? "Online" : "Mất Inverter") : "Offline",
                        systemImage: hub.isHubReachable ? "checkmark.circle.fill" : "wifi.slash"
                    )
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background((hub.isHubReachable && hub.dashboard?.realtime.connected == true ? Color.green : Color.red).opacity(0.15))
                    .foregroundColor(hub.isHubReachable && hub.dashboard?.realtime.connected == true ? .green : .red)
                    .clipShape(Capsule())
                }

                // Cảnh báo ngoài mạng LAN
                if !hub.isHubReachable {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Không kết nối được HUB (\(hub.hubIP):\(hub.hubPort))")
                                .font(.caption.bold())
                            Text("Đang hiển thị dữ liệu lưu gần nhất\(hub.dashboard?.realtime.data.updated_at.map { " lúc \($0)" } ?? "").")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                }

                // Cảnh báo sự cố đỏ từ HUB
                if let alerts = hub.dashboard?.alerts_active, let first = alerts.first {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(first.title)
                                .font(.subheadline.bold())
                                .foregroundColor(.red)
                            Text(first.message.components(separatedBy: "\n").prefix(2).joined(separator: " • "))
                                .font(.caption)
                                .foregroundColor(.red.opacity(0.9))
                        }
                        Spacer()
                        Button("Đã xem") {
                            Task { await hub.ackAlerts() }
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
                        Text("Sơ đồ hệ thống điện")
                            .font(.headline)
                        Spacer()
                        Text(hub.dashboard?.realtime.data.updated_at ?? "--:--:--")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    PowerFlowView(
                        data: hub.dashboard?.realtime.data,
                        isConnected: hub.isHubReachable && (hub.dashboard?.realtime.connected ?? false)
                    )
                }
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))

                // Thẻ thông số hôm nay
                let td = hub.dashboard?.today
                let rt = hub.dashboard?.realtime.data
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    MetricBox(title: "Sản lượng PV", value: String(format: "%.2f kWh", td?.pv_kwh ?? 0), sub: "PV: \(Int(rt?.pv_power_w ?? 0)) W", color: .orange)
                    MetricBox(title: "Tiêu thụ hôm nay", value: String(format: "%.2f kWh", td?.total_load_kwh ?? 0), sub: "Tải: \(Int(rt?.load_power_w ?? 0)) W", color: .green)
                    MetricBox(title: "Mua từ EVN", value: String(format: "%.2f kWh", td?.grid_import_kwh ?? 0), sub: "Phát: \(String(format: "%.2f", td?.grid_export_kwh ?? 0)) kWh", color: .red)
                    MetricBox(title: "Biến tần & Pin", value: rt?.battery_soc_pct != nil ? "\(Int(rt!.battery_soc_pct!))%" : "Không có pin", sub: "Nhiệt: \(rt?.device_temp_c.map { String(format: "%.1f°C", $0) } ?? "--")", color: .blue)
                }

                // Biểu đồ công suất hôm nay
                if let series = hub.dashboard?.today_series, !series.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Công suất hôm nay (W)")
                            .font(.headline)
                        Chart(series.indices, id: \.self) { idx in
                            let p = series[idx]
                            LineMark(
                                x: .value("Thời gian", idx),
                                y: .value("PV", p.pv_w)
                            )
                            .foregroundStyle(.yellow)
                            LineMark(
                                x: .value("Thời gian", idx),
                                y: .value("Tải", p.load_w)
                            )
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
            await hub.refreshAll()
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
