import SwiftUI

struct SettingsView: View {
    @ObservedObject var hub: HubClient
    @State private var deviceId: String = "H250521206"
    @State private var ntfyEnabled: Bool = false
    @State private var ntfyServer: String = "https://ntfy.sh"
    @State private var ntfyTopic: String = ""
    @State private var ntfyToken: String = ""
    @State private var pvZeroEnabled: Bool = true
    @State private var pvZeroThreshold: String = "0"

    var body: some View {
        Form {
            Section("Kết nối OpenWrt HUB (Mạng LAN)") {
                HStack {
                    Text("IP HUB")
                    Spacer()
                    TextField("192.168.1.1", text: $hub.hubIP)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.decimalPad)
                }
                HStack {
                    Text("Cổng (Port)")
                    Spacer()
                    TextField("8080", value: $hub.hubPort, format: .number)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numberPad)
                }
                HStack {
                    Text("Chu kỳ cập nhật (giây)")
                    Spacer()
                    TextField("5", value: $hub.refreshInterval, format: .number)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numberPad)
                }
                Button("Áp dụng & Kết nối lại HUB") {
                    hub.startPolling()
                    hub.showToast("Đã cập nhật địa chỉ HUB")
                }
            }

            Section("Thiết bị Lumentree") {
                HStack {
                    Text("Device ID")
                    Spacer()
                    TextField("H250521206", text: $deviceId)
                        .multilineTextAlignment(.trailing)
                }
                Button("Lưu Device ID lên HUB") {
                    Task {
                        let res = await hub.postJSON(path: "/api/settings", body: ["device_id": deviceId])
                        hub.showToast(res?.ok == true ? "Đã lưu Device ID" : (res?.error ?? "Lỗi kết nối HUB"))
                        await hub.refreshAll()
                    }
                }
                Button("Đồng bộ lịch sử 3 tháng ngay") {
                    Task { await hub.triggerSync() }
                }
            }

            Section("CẢNH BÁO HỆ THỐNG (Cloud ntfy)") {
                Toggle("Bật cảnh báo ntfy", isOn: $ntfyEnabled)
                TextField("Server URL (https://ntfy.sh)", text: $ntfyServer)
                TextField("Topic ntfy", text: $ntfyTopic)
                SecureField("Token (tùy chọn)", text: $ntfyToken)
                Toggle("Cảnh báo PV = 0 (07:00–17:00, 10x3p)", isOn: $pvZeroEnabled)
                HStack {
                    Text("Ngưỡng PV (W)")
                    Spacer()
                    TextField("0", text: $pvZeroThreshold)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numberPad)
                }
                Button("Lưu cấu hình cảnh báo") {
                    Task {
                        struct NtfyPayload: Encodable {
                            let ntfy_enabled: Bool
                            let ntfy_server_url: String
                            let ntfy_topic: String
                            let ntfy_token: String
                            let pv_zero_alert_enabled: Bool
                            let pv_zero_threshold_w: Double
                        }
                        let payload = NtfyPayload(
                            ntfy_enabled: ntfyEnabled,
                            ntfy_server_url: ntfyServer,
                            ntfy_topic: ntfyTopic,
                            ntfy_token: ntfyToken,
                            pv_zero_alert_enabled: pvZeroEnabled,
                            pv_zero_threshold_w: Double(pvZeroThreshold) ?? 0
                        )
                        let res = await hub.postJSON(path: "/api/settings", body: payload)
                        hub.showToast(res?.ok == true ? "Đã lưu cấu hình ntfy" : (res?.error ?? "Lỗi"))
                    }
                }
                Button("Gửi tin nhắn thử nghiệm ntfy") {
                    Task { await hub.testNtfy() }
                }
            }

            Section("Giao diện") {
                Picker("Chế độ màu", selection: $hub.appTheme) {
                    Text("Sáng").tag("light")
                    Text("Tối").tag("dark")
                    Text("Theo hệ thống").tag("system")
                }
                .pickerStyle(.segmented)
            }

            Section("Lịch sử sự cố & Cảnh báo") {
                if hub.alerts.isEmpty {
                    Text("Chưa có sự cố nào được ghi nhận.")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(hub.alerts.prefix(15)) { a in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(a.title).font(.subheadline.bold())
                                Spacer()
                                Text(a.resolved == 1 ? "Đã xử lý" : "Đang mở")
                                    .font(.caption2.bold())
                                    .foregroundColor(a.resolved == 1 ? .green : .red)
                            }
                            Text(a.created_at)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Color.clear.frame(height: 84)
        }
        .onAppear {
            if let s = hub.hubSettings {
                deviceId = s.device_id
                ntfyEnabled = s.ntfy_enabled
                ntfyServer = s.ntfy_server_url
                ntfyTopic = s.ntfy_topic
                ntfyToken = s.ntfy_token
                pvZeroEnabled = s.pv_zero_alert_enabled
                pvZeroThreshold = "\(Int(s.pv_zero_threshold_w))"
            }
        }
    }
}
