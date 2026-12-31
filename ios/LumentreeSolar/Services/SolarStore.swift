import Foundation
import SwiftUI

private struct PersistedStore: Codable {
    var settings: AppSettings
    var tiers: [EvnTier]
    var deviceInfo: DeviceInfo
    var daily: [String: DailyEnergy]
    var dayPoints: [String: [PowerPoint]]
    var alerts: [AlertLog]
    var lastSyncAt: String?
}

@MainActor
final class SolarStore: ObservableObject {
    @Published var settings = AppSettings()
    @Published var tiers: [EvnTier] = EvnCalculator.defaultTiers
    @Published var deviceInfo = DeviceInfo(deviceID: "", deviceSN: "", deviceType: "", ratedPowerKw: 4.0)
    @Published var realtime = RealtimeData()
    @Published var mqttConnected = false
    @Published var mqttError: String?
    @Published var dailyMap: [String: DailyEnergy] = [:]
    @Published var dayPointsMap: [String: [PowerPoint]] = [:]
    @Published var alerts: [AlertLog] = []
    @Published var isSyncing = false
    @Published var syncStatusText: String = ""
    @Published var lastSyncAt: String?
    @Published var toastMessage: String?

    private let api = LumentreeAPIService()
    private let mqtt = LumentreeMQTTService()
    private var token: String = ""
    private var todayTimer: Timer?
    private var pvZeroStreak = 0
    private var pvZeroActive = false

    private var storeURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("lumentree_store.json")
    }

    init() {
        loadFromDisk()
        mqtt.onSnapshot = { [weak self] connected, data, err in
            Task { @MainActor in
                guard let self else { return }
                self.mqttConnected = connected
                self.mqttError = err
                if let data {
                    self.realtime = data
                    self.evaluatePvAlert(data)
                }
            }
        }
    }

    var needsDeviceSetup: Bool {
        settings.deviceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func start() {
        guard !needsDeviceSetup else { return }
        Task {
            await connectAndSync(forceAll: false)
        }
        todayTimer?.invalidate()
        todayTimer = Timer.scheduledTimer(withTimeInterval: 180, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshTodayOnly()
            }
        }
    }

    func handleAppBecameActive() {
        guard !needsDeviceSetup else { return }
        let sn = deviceInfo.deviceSN.isEmpty ? settings.deviceID : deviceInfo.deviceSN
        mqtt.start(deviceSN: sn, intervalSec: settings.pollIntervalSec)
        Task {
            await refreshTodayOnly()
        }
    }

    func handleAppWentBackground() {
        mqtt.stop()
        mqttConnected = false
    }

    func saveDeviceIDAndConnect(_ newID: String) {
        let clean = newID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !clean.isEmpty else {
            showToast("Vui lòng nhập Device ID")
            return
        }
        if clean != settings.deviceID {
            dailyMap.removeAll()
            dayPointsMap.removeAll()
            token = ""
            realtime = RealtimeData()
        }
        settings.deviceID = clean
        deviceInfo = DeviceInfo(deviceID: clean, deviceSN: clean, deviceType: "", ratedPowerKw: settings.systemPowerKw)
        saveToDisk()
        start()
        showToast("Đã lưu Device ID: \(clean)")
    }

    var todayString: String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")
        return df.string(from: Date())
    }

    var todayEnergy: DailyEnergy {
        dailyMap[todayString] ?? DailyEnergy(
            date: todayString, pvKwh: 0, gridImportKwh: 0, gridExportKwh: 0,
            homeloadKwh: 0, essentialKwh: 0, totalLoadKwh: 0, solarUsedKwh: 0,
            batChargeKwh: 0, batDischargeKwh: 0
        )
    }

    var todaySeries: [PowerPoint] {
        dayPointsMap[todayString] ?? []
    }

    func monthlyEconomics(range: Int? = nil) -> [MonthlyEconomics] {
        let sortedDaily = dailyMap.values.sorted { $0.date < $1.date }
        let all = EvnCalculator.buildMonthlyEconomics(
            daily: sortedDaily,
            tiers: tiers,
            vatPercent: settings.vatPercent,
            customPrice: settings.customUnitPriceVnd
        )
        if let range, all.count > range {
            return Array(all.suffix(range))
        }
        return all
    }

    func connectAndSync(forceAll: Bool) async {
        let devID = settings.deviceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !devID.isEmpty else { return }

        do {
            let auth = try await api.authenticate(deviceID: devID)
            self.token = auth.token
            self.deviceInfo = auth.info
            saveToDisk()
            mqtt.start(deviceSN: auth.info.deviceSN, intervalSec: settings.pollIntervalSec)
            await syncLast3Months(forceAll: forceAll)
        } catch {
            self.mqttError = error.localizedDescription
            mqtt.start(deviceSN: devID, intervalSec: settings.pollIntervalSec)
        }
    }

    func refreshTodayOnly() async {
        guard !token.isEmpty else { return }
        let tStr = todayString
        if let (sum, pts) = try? await api.fetchDayDetail(deviceSN: deviceInfo.deviceSN, token: token, dateStr: tStr) {
            dailyMap[tStr] = sum
            if !pts.isEmpty { dayPointsMap[tStr] = pts }
            saveToDisk()
        }
    }

    func syncLast3Months(forceAll: Bool = false) async {
        guard !isSyncing else { return }
        isSyncing = true
        syncStatusText = "Đang xác thực Lumentree..."
        defer { isSyncing = false }

        do {
            if token.isEmpty {
                let auth = try await api.authenticate(deviceID: settings.deviceID)
                token = auth.token
                deviceInfo = auth.info
            }

            let tz = TimeZone(identifier: "Asia/Ho_Chi_Minh") ?? .current
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = tz
            let now = Date()
            let tStr = todayString

            var dates: [String] = []
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            df.timeZone = tz

            for offset in 0..<3 {
                if let mDate = cal.date(byAdding: .month, value: -offset, to: now),
                   let range = cal.range(of: .day, in: .month, for: mDate) {
                    let comps = cal.dateComponents([.year, .month], from: mDate)
                    let maxDay = (offset == 0) ? cal.component(.day, from: now) : range.count
                    for d in 1...maxDay {
                        if let dt = cal.date(from: DateComponents(year: comps.year, month: comps.month, day: d)) {
                            let dStr = df.string(from: dt)
                            let isRecent = abs(now.timeIntervalSince(dt)) <= 48 * 3600
                            if forceAll || dStr == tStr || isRecent || dailyMap[dStr] == nil {
                                dates.append(dStr)
                            }
                        }
                    }
                }
            }

            let totalToFetch = dates.count
            var doneCount = 0
            var successCount = 0
            var lastErrMsg: String?

            let sn = deviceInfo.deviceSN
            let tok = token
            let apiRef = api
            syncStatusText = "Đang tải 0/\(totalToFetch) ngày..."

            await withTaskGroup(of: (String, DailyEnergy?, [PowerPoint]?, String?).self) { group in
                var iterator = dates.makeIterator()
                func addNext() {
                    if let dStr = iterator.next() {
                        group.addTask {
                            do {
                                let res = try await apiRef.fetchDayDetail(deviceSN: sn, token: tok, dateStr: dStr)
                                return (dStr, res.0, res.1, nil)
                            } catch {
                                // Thử lại 1 lần nếu lỗi mạng tạm thời
                                do {
                                    let res = try await apiRef.fetchDayDetail(deviceSN: sn, token: tok, dateStr: dStr)
                                    return (dStr, res.0, res.1, nil)
                                } catch {
                                    return (dStr, nil, nil, error.localizedDescription)
                                }
                            }
                        }
                    }
                }

                for _ in 0..<4 { addNext() }

                while let (dStr, sum, pts, errMsg) = await group.next() {
                    doneCount += 1
                    if let sum {
                        dailyMap[dStr] = sum
                        successCount += 1
                    } else if let errMsg {
                        lastErrMsg = errMsg
                    }
                    if let pts, !pts.isEmpty, (dStr == tStr || dailyMap.count < 5) {
                        dayPointsMap[dStr] = pts
                    }
                    syncStatusText = "Đang tải \(doneCount)/\(totalToFetch) ngày..."
                    addNext()
                }
            }

            let tsFmt = DateFormatter()
            tsFmt.dateFormat = "HH:mm dd/MM/yyyy"
            tsFmt.timeZone = tz
            lastSyncAt = tsFmt.string(from: Date())
            saveToDisk()

            if totalToFetch > 0 && successCount == 0 {
                let msg = "Lỗi đồng bộ: \(lastErrMsg ?? "Không nhận được dữ liệu")"
                syncStatusText = msg
                showToast(msg)
            } else {
                syncStatusText = "Đã đồng bộ \(successCount)/\(totalToFetch) ngày lúc \(lastSyncAt ?? "")"
                showToast("Đồng bộ thành công \(successCount) ngày")
            }
        } catch {
            let msg = "Lỗi xác thực: \(error.localizedDescription)"
            syncStatusText = msg
            showToast(msg)
        }
    }

    func testNtfy() async {
        let srv = settings.ntfyServerURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let topic = settings.ntfyTopic.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !srv.isEmpty, !topic.isEmpty, let url = URL(string: "\(srv)/\(topic)") else {
            showToast("Vui lòng nhập Server URL và Topic ntfy")
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Lumentree Solar Pro - Test", forHTTPHeaderField: "Title")
        req.setValue("high", forHTTPHeaderField: "Priority")
        if !settings.ntfyToken.isEmpty {
            req.setValue("Bearer \(settings.ntfyToken)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = "KIỂM TRA KẾT NỐI NTFY\nThiết bị: \(settings.deviceID)\nỨng dụng Solar Energy Pro hoạt động bình thường.".data(using: .utf8)
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            showToast(code >= 200 && code < 300 ? "Đã gửi thông báo thử nghiệm ntfy!" : "ntfy trả về HTTP \(code)")
        } catch {
            showToast("Lỗi gửi ntfy: \(error.localizedDescription)")
        }
    }

    private func evaluatePvAlert(_ data: RealtimeData) {
        guard settings.pvZeroAlertEnabled, let pv = data.pvPowerW else { return }
        let cal = Calendar(identifier: .gregorian)
        let hour = cal.component(.hour, from: Date())
        guard hour >= 7 && hour < 17 else {
            pvZeroStreak = 0
            return
        }
        if pv <= settings.pvZeroThresholdW {
            pvZeroStreak += 1
            if pvZeroStreak >= 10 && !pvZeroActive {
                pvZeroActive = true
                let al = AlertLog(
                    id: UUID().uuidString,
                    title: "CẢNH BÁO BIẾN TẦN LUMENTREE",
                    message: "Thiết bị \(settings.deviceID): Công suất PV = \(Int(pv))W liên tục.",
                    createdAt: data.updatedAt ?? "",
                    resolved: false
                )
                alerts.insert(al, at: 0)
                saveToDisk()
            }
        } else {
            pvZeroStreak = 0
            pvZeroActive = false
        }
    }

    func ackAlerts() {
        for i in alerts.indices { alerts[i].resolved = true }
        saveToDisk()
    }

    func saveSettingsAndReconnect() {
        saveToDisk()
        Task { await connectAndSync(forceAll: false) }
        showToast("Đã lưu cài đặt")
    }

    func showToast(_ msg: String) {
        toastMessage = msg
        Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if toastMessage == msg { toastMessage = nil }
        }
    }

    private func saveToDisk() {
        let payload = PersistedStore(
            settings: settings,
            tiers: tiers,
            deviceInfo: deviceInfo,
            daily: dailyMap,
            dayPoints: dayPointsMap,
            alerts: alerts,
            lastSyncAt: lastSyncAt
        )
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: storeURL, options: .atomic)
        }
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: storeURL),
              let loaded = try? JSONDecoder().decode(PersistedStore.self, from: data) else { return }
        self.settings = loaded.settings
        if !loaded.tiers.isEmpty { self.tiers = loaded.tiers }
        self.deviceInfo = loaded.deviceInfo
        self.dailyMap = loaded.daily
        self.dayPointsMap = loaded.dayPoints
        self.alerts = loaded.alerts
        self.lastSyncAt = loaded.lastSyncAt
    }
}
