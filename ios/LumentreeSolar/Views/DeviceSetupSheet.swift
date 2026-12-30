import SwiftUI

struct DeviceSetupSheet: View {
    @ObservedObject var store: SolarStore
    @State private var inputID: String = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [.blue, .cyan], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 78, height: 78)
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 36))
                        .foregroundColor(.white)
                }
                .padding(.top, 24)

                Text("Cấu hình thiết bị Lumentree")
                    .font(.title2.bold())

                Text("Máy mới cài đặt lần đầu. Vui lòng nhập Device ID (Serial trên biến tần Lumentree) để bắt đầu theo dõi và đồng bộ dữ liệu.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)

                TextField("Nhập Device ID (ví dụ: H250521206)", text: $inputID)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 24)

                Button {
                    hideKeyboard()
                    store.saveDeviceIDAndConnect(inputID)
                } label: {
                    Text("Lưu & Kết nối")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .disabled(inputID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .padding(.horizontal, 24)

                Spacer()
            }
            .keyboardDismissToolbar()
            .interactiveDismissDisabled(store.needsDeviceSetup)
        }
    }
}
