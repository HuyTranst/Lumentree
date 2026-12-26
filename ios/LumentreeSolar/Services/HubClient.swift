import Foundation
import SwiftUI

@MainActor
final class HubClient: ObservableObject {
    @AppStorage("hub_ip") var hubIP: String = "192.168.1.1"
    @AppStorage("hub_port") var hubPort: Int = 8080
    @AppStorage("refresh_interval") var refreshInterval: Double = 5.0
    @AppStorage("app_theme") var appTheme: String = "light"

    @Published var dashboard: DashboardResponse?
    @Published var monthsData: [MonthlyEconomics] = []
    @Published var evnAnalytics: EvnAnalyticsResponse?
    @Published var alerts: [AlertItem] = []
    @Published var hubSettings: HubSettings?

    @Published var isHubReachable: Bool = false
    @Published var lastSuccessDate: Date?
    @Published var statusMessage: String = "Đang kết nối HUB..."
    @Published var toastMessage: String?

    private var timer: Timer?
    private let cacheKey = "cached_dashboard_v1"

    var baseURL: String {
        let cleanIP = hubIP.trimmingCharacters(in: .whitespacesAndNewlines)
        return "http://\(cleanIP):\(hubPort)"
    }

    init() {
        loadCachedDashboard()
    }

    func startPolling() {
        stopPolling()
        Task { await refreshAll() }
        timer = Timer.scheduledTimer(withTimeInterval: max(3.0, refreshInterval), repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshDashboard()
            }
        }
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    private func loadCachedDashboard() {
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let decoded = try? JSONDecoder().decode(DashboardResponse.self, from: data) else { return }
        self.dashboard = decoded
    }

    func refreshAll() async {
        await refreshDashboard()
        await fetchHistory(range: 3)
        await fetchAnalytics(customPrice: 2500)
        await fetchAlerts()
        await fetchSettings()
    }

    func refreshDashboard() async {
        guard let url = URL(string: "\(baseURL)/api/dashboard") else { return }
        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 5.0
            let (data, _) = try await URLSession.shared.data(for: req)
            let decoded = try JSONDecoder().decode(DashboardResponse.self, from: data)
            self.dashboard = decoded
            self.isHubReachable = true
            self.lastSuccessDate = Date()
            self.statusMessage = decoded.realtime.connected ? "Biến tần Online" : "Mất kết nối biến tần"
            UserDefaults.standard.set(data, forKey: cacheKey)
        } catch {
            self.isHubReachable = false
            self.statusMessage = "Ngoài mạng LAN / Không kết nối được HUB"
        }
    }

    func fetchHistory(range: Int) async {
        guard let url = URL(string: "\(baseURL)/api/history/months?range=\(range)") else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let decoded = try? JSONDecoder().decode(MonthsHistoryResponse.self, from: data) {
            self.monthsData = decoded.months
        }
    }

    func fetchAnalytics(customPrice: Int) async {
        guard let url = URL(string: "\(baseURL)/api/analytics/evn?range=12&custom_price=\(customPrice)") else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let decoded = try? JSONDecoder().decode(EvnAnalyticsResponse.self, from: data) {
            self.evnAnalytics = decoded
        }
    }

    func fetchAlerts() async {
        guard let url = URL(string: "\(baseURL)/api/alerts") else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let decoded = try? JSONDecoder().decode(AlertsResponse.self, from: data) {
            self.alerts = decoded.alerts
        }
    }

    func fetchSettings() async {
        guard let url = URL(string: "\(baseURL)/api/settings") else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url),
           let decoded = try? JSONDecoder().decode(HubSettingsResponse.self, from: data) {
            self.hubSettings = decoded.settings
        }
    }

    func postJSON<T: Encodable>(path: String, body: T) async -> GenericOkResponse? {
        guard let url = URL(string: "\(baseURL)\(path)") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONEncoder().encode(body)
        if let (data, _) = try? await URLSession.shared.data(for: req),
           let res = try? JSONDecoder().decode(GenericOkResponse.self, from: data) {
            return res
        }
        return nil
    }

    func triggerSync() async {
        let res = await postJSON(path: "/api/sync/trigger", body: ["trigger": true])
        showToast(res?.message ?? "Không gửi được lệnh đồng bộ")
    }

    func testNtfy() async {
        let res = await postJSON(path: "/api/alerts/test-ntfy", body: ["test": true])
        showToast(res?.status ?? res?.error ?? "Lỗi gửi ntfy")
    }

    func ackAlerts() async {
        _ = await postJSON(path: "/api/alerts/ack", body: ["ack": true])
        await refreshDashboard()
        await fetchAlerts()
    }

    func showToast(_ msg: String) {
        toastMessage = msg
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if toastMessage == msg {
                toastMessage = nil
            }
        }
    }
}
