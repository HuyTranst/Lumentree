import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: SolarStore

    var body: some View {
        Form {
            Section("Thiết bị Lumentree (Kết nối trực tiếp)") {
                HStack {
                    Text("Device ID")
                    Spacer()
                    TextField("Nhập Device ID", text: $store.settings.deviceID)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }
                HStack {
                    Text("Công suất hệ thống (kW)")
                    Spacer()
                    TextField("4.0", value: $store.settings.systemPowerKw, format: .number)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.decimalPad)
                }
                HStack {
                    Text("Chu kỳ MQTT (giây)")
                    Spacer()
                    TextField("5", value: $store.settings.pollIntervalSec, format: .number)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numberPad)
                }
                Button("Lưu ID & Kết nối lại") {
                    hideKeyboard()
                    store.saveDeviceIDAndConnect(store.settings.deviceID)
                }
                Button("Đồng bộ dữ liệu 3 tháng ngay") {
                    hideKeyboard()
                    Task { await store.syncLast3Months(forceAll: true) }
                }
                if let syncAt = store.lastSyncAt {
                    Text("Đồng bộ gần nhất: \(syncAt)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Section("Biểu giá điện EVN") {
                HStack {
                    Text("Thuế VAT (%)")
                    Spacer()
                    TextField("8", value: $store.settings.vatPercent, format: .number)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.decimalPad)
                }
                ForEach($store.tiers) { $tier in
                    HStack {
                        Text(tier.tierName)
                            .font(.caption)
                        Spacer()
                        TextField("Giá", value: $tier.priceVnd, format: .number)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.numberPad)
                            .frame(width: 80)
                    }
                }
                Button("Lưu biểu giá EVN") {
                    hideKeyboard()
                    store.saveSettingsAndReconnect()
                }
            }

            Section("CẢNH BÁO HỆ THỐNG (Cloud ntfy)") {
                Toggle("Bật cảnh báo ntfy", isOn: $store.settings.ntfyEnabled)
                TextField("Server URL (https://ntfy.sh)", text: $store.settings.ntfyServerURL)
                    .autocorrectionDisabled()
                TextField("Topic ntfy", text: $store.settings.ntfyTopic)
                    .autocorrectionDisabled()
                SecureField("Token (tùy chọn)", text: $store.settings.ntfyToken)
                Toggle("Cảnh báo PV = 0 (07:00–17:00)", isOn: $store.settings.pvZeroAlertEnabled)
                Button("Gửi tin nhắn thử nghiệm ntfy") {
                    hideKeyboard()
                    Task { await store.testNtfy() }
                }
            }

            Section("Giao diện") {
                Picker("Chế độ màu", selection: $store.settings.theme) {
                    Text("Sáng").tag("light")
                    Text("Tối").tag("dark")
                    Text("Theo hệ thống").tag("system")
                }
                .pickerStyle(.segmented)
            }

            Section("Lịch sử cảnh báo") {
                if store.alerts.isEmpty {
                    Text("Chưa có sự cố nào.")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(store.alerts.prefix(15)) { a in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.title).font(.subheadline.bold())
                            Text(a.message).font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .keyboardDismissToolbar()
        .safeAreaInset(edge: .bottom) {
            Color.clear.frame(height: 84)
        }
    }
}
