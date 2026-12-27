import Foundation

final class LumentreeAPIService {
    private let baseURL = "http://lesvr.suntcn.com"
    private let session: URLSession

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 25
        self.session = URLSession(configuration: cfg)
    }

    private func makeRequest(url: URL, method: String = "GET", token: String? = nil, formBody: String? = nil) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("1.6.3", forHTTPHeaderField: "versionCode")
        req.setValue("2", forHTTPHeaderField: "platform")
        req.setValue("1", forHTTPHeaderField: "wifiStatus")
        req.setValue(
            "Mozilla/5.0 (Linux; Android 10; SM-G970F) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/91.0.4472.120 Mobile Safari/537.36",
            forHTTPHeaderField: "User-Agent"
        )
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        if let token, !token.isEmpty {
            req.setValue(token, forHTTPHeaderField: "Authorization")
        }
        if let formBody {
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.setValue("2", forHTTPHeaderField: "source")
            req.httpBody = formBody.data(using: .utf8)
        }
        return req
    }

    func authenticate(deviceID: String) async throws -> (token: String, info: DeviceInfo) {
        let cleanID = deviceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let timeURL = URL(string: "\(baseURL)/lesvr/getServerTime") else {
            throw URLError(.badURL)
        }
        let (tData, _) = try await session.data(for: makeRequest(url: timeURL))
        let tJSON = try JSONSerialization.jsonObject(with: tData) as? [String: Any]
        guard let stNum = (tJSON?["data"] as? [String: Any])?["serverTime"] as? NSNumber else {
            throw NSError(domain: "LumentreeAPI", code: 1, userInfo: [NSLocalizedDescriptionKey: "Không lấy được serverTime"])
        }
        let stStr = String(stNum.int64Value)

        guard let shareURL = URL(string: "\(baseURL)/lesvr/shareDevices") else {
            throw URLError(.badURL)
        }
        let form = "deviceIds=\(cleanID)&serverTime=\(stStr)"
        let (sData, _) = try await session.data(for: makeRequest(url: shareURL, method: "POST", formBody: form))
        let sJSON = try JSONSerialization.jsonObject(with: sData) as? [String: Any]
        guard let token = (sJSON?["data"] as? [String: Any])?["token"] as? String, !token.isEmpty else {
            throw NSError(domain: "LumentreeAPI", code: 2, userInfo: [NSLocalizedDescriptionKey: "Không lấy được token cho \(cleanID)"])
        }

        var info = DeviceInfo(deviceID: cleanID, deviceSN: cleanID, deviceType: "", ratedPowerKw: 4.0)
        if let devURL = URL(string: "\(baseURL)/lesvr/deviceManage?page=1&snName=\(cleanID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cleanID)") {
            if let (dData, _) = try? await session.data(for: makeRequest(url: devURL, method: "POST", token: token)),
               let dJSON = try? JSONSerialization.jsonObject(with: dData) as? [String: Any],
               let devs = (dJSON["data"] as? [String: Any])?["devices"] as? [[String: Any]],
               let first = devs.first {
                info.deviceSN = (first["deviceId"] as? String) ?? cleanID
                info.deviceType = (first["deviceType"] as? String) ?? ""
            }
        }
        return (token, info)
    }

    func fetchDayDetail(deviceSN: String, token: String, dateStr: String) async throws -> (DailyEnergy, [PowerPoint]) {
        guard let url = URL(string: "\(baseURL)/lesvr/getAllDayData?deviceId=\(deviceSN)&queryDate=\(dateStr)") else {
            throw URLError(.badURL)
        }
        let (data, _) = try await session.data(for: makeRequest(url: url, token: token))
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard (json?["returnValue"] as? Int) == 1,
              let body = json?["data"] as? [String: Any],
              let titleParams = body["titleParams"] as? [[String: Any]] else {
            throw NSError(domain: "LumentreeAPI", code: 3, userInfo: [NSLocalizedDescriptionKey: "Không có dữ liệu ngày \(dateStr)"])
        }

        var sum = DailyEnergy(
            date: dateStr, pvKwh: 0, gridImportKwh: 0, gridExportKwh: 0,
            homeloadKwh: 0, essentialKwh: 0, totalLoadKwh: 0, solarUsedKwh: 0,
            batChargeKwh: 0, batDischargeKwh: 0
        )
        var series: [String: [Double]] = [:]
        var maxLen = 0

        for item in titleParams {
            guard let key = item["tableKey"] as? String else { continue }
            let rawVal = (item["tableValue"] as? NSNumber)?.doubleValue ?? 0
            let valKwh = ((rawVal / 10.0) * 1000).rounded() / 1000

            switch key {
            case "pv": sum.pvKwh = valKwh
            case "grid": sum.gridImportKwh = valKwh
            case "homeload": sum.homeloadKwh = valKwh
            case "essentialLoad": sum.essentialKwh = valKwh
            case "bat": sum.batChargeKwh = valKwh
            case "batF": sum.batDischargeKwh = valKwh
            default: break
            }

            if let arr = item["tableValueInfo"] as? [NSNumber] {
                let doubles = arr.map { $0.doubleValue }
                series[key] = doubles
                maxLen = max(maxLen, doubles.count)
            }
        }

        if let gridArr = series["grid"] {
            let exp = gridArr.filter { $0 < 0 }.reduce(0.0) { $0 + (-$1) * (5.0 / 60.0) / 1000.0 }
            sum.gridExportKwh = (exp * 1000).rounded() / 1000
        }
        sum.totalLoadKwh = ((sum.homeloadKwh + sum.essentialKwh) * 1000).rounded() / 1000
        sum.solarUsedKwh = (max(0, sum.totalLoadKwh - sum.gridImportKwh - sum.batDischargeKwh) * 1000).rounded() / 1000

        var points: [PowerPoint] = []
        if maxLen > 0 {
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            df.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")
            let baseDate = df.date(from: dateStr) ?? Date()
            let tsFmt = DateFormatter()
            tsFmt.dateFormat = "yyyy-MM-dd HH:mm:00"
            tsFmt.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")

            let pvArr = series["pv"] ?? []
            let gridArr = series["grid"] ?? []
            let loadArr = series["homeload"] ?? []
            let essArr = series["essentialLoad"] ?? []
            let batArr = series["bat"] ?? []

            for i in 0..<min(maxLen, 288) {
                let ts = tsFmt.string(from: baseDate.addingTimeInterval(Double(i * 5 * 60)))
                points.append(PowerPoint(
                    timestamp: ts,
                    pvW: i < pvArr.count ? pvArr[i] : 0,
                    gridW: i < gridArr.count ? gridArr[i] : 0,
                    loadW: i < loadArr.count ? loadArr[i] : 0,
                    essentialW: i < essArr.count ? essArr[i] : 0,
                    batW: i < batArr.count ? batArr[i] : 0
                ))
            }
        }
        return (sum, points)
    }
}
