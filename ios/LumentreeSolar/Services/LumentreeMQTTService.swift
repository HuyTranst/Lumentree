import Foundation
import Network

final class LumentreeMQTTService {
    private let host = NWEndpoint.Host("lesvr.suntcn.com")
    private let port = NWEndpoint.Port(integerLiteral: 1886)

    private static func unmask(_ enc: [UInt8]) -> String {
        String(bytes: enc.map { $0 ^ 0x5A }, encoding: .ascii) ?? ""
    }

    private let username = unmask([0x3B, 0x2A, 0x2A, 0x2F, 0x29, 0x3F, 0x28])
    private let password = unmask([0x3B, 0x2A, 0x2A, 0x6C, 0x6C, 0x6C])

    private var connection: NWConnection?
    private var pollTimer: Timer?
    private var pingTimer: Timer?
    private var watchdogTimer: Timer?
    private var deviceSN: String = ""
    private var intervalSec: TimeInterval = 5
    private var isStopped = false
    private var rxBuffer = Data()
    private var lastDataAt = Date()

    var onSnapshot: ((Bool, RealtimeData?, String?) -> Void)?

    func start(deviceSN: String, intervalSec: Int) {
        stop()
        self.deviceSN = deviceSN
        self.intervalSec = max(3, TimeInterval(intervalSec))
        self.isStopped = false
        connect()
    }

    func stop() {
        isStopped = true
        DispatchQueue.main.async { [weak self] in
            self?.pollTimer?.invalidate()
            self?.pollTimer = nil
            self?.pingTimer?.invalidate()
            self?.pingTimer = nil
            self?.watchdogTimer?.invalidate()
            self?.watchdogTimer = nil
        }
        connection?.cancel()
        connection = nil
        rxBuffer.removeAll()
    }

    private func connect() {
        guard !isStopped, !deviceSN.isEmpty else { return }
        rxBuffer.removeAll()
        lastDataAt = Date()
        let conn = NWConnection(host: host, port: port, using: .tcp)
        self.connection = conn

        conn.viabilityUpdateHandler = { [weak self] isViable in
            guard let self, !self.isStopped else { return }
            if !isViable {
                self.onSnapshot?(false, nil, "Mạng gián đoạn, đang kết nối lại...")
                self.reconnectNow()
            }
        }

        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.lastDataAt = Date()
                self.sendConnect()
                self.receiveLoop()
            case .waiting(let err):
                self.onSnapshot?(false, nil, "Đang chờ mạng: \(err.localizedDescription)")
            case .failed(let err):
                self.onSnapshot?(false, nil, "Lỗi MQTT: \(err.localizedDescription)")
                self.scheduleReconnect()
            case .cancelled:
                break
            default:
                break
            }
        }
        conn.start(queue: .global(qos: .utility))
    }

    private func reconnectNow() {
        guard !isStopped else { return }
        connection?.cancel()
        connection = nil
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.connect()
        }
    }

    private func scheduleReconnect() {
        guard !isStopped else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + 4) { [weak self] in
            self?.connect()
        }
    }

    private func encodeStr(_ s: String) -> Data {
        let bytes = Data(s.utf8)
        var out = Data()
        var len = UInt16(bytes.count).bigEndian
        out.append(Data(bytes: &len, count: 2))
        out.append(bytes)
        return out
    }

    private func encodeRemLen(_ len: Int) -> Data {
        var n = len
        var out = Data()
        repeat {
            var b = UInt8(n % 128)
            n /= 128
            if n > 0 { b |= 0x80 }
            out.append(b)
        } while n > 0
        return out
    }

    private func sendConnect() {
        var vh = Data()
        vh.append(encodeStr("MQTT"))
        vh.append(4)
        vh.append(0xC2)
        vh.append(contentsOf: [0, 20])
        vh.append(encodeStr("ios-lumentree-\(deviceSN)-\(Int(Date().timeIntervalSince1970))"))
        vh.append(encodeStr(username))
        vh.append(encodeStr(password))

        var pkt = Data([0x10])
        pkt.append(encodeRemLen(vh.count))
        pkt.append(vh)
        connection?.send(content: pkt, completion: .contentProcessed { _ in })
    }

    private func sendSubscribeAndStartPolling() {
        var sub = Data([0, 1])
        sub.append(encodeStr("reportApp/\(deviceSN)"))
        sub.append(0)
        var pkt = Data([0x82])
        pkt.append(encodeRemLen(sub.count))
        pkt.append(sub)
        connection?.send(content: pkt, completion: .contentProcessed { [weak self] _ in
            self?.publishModbusRead()
        })

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pollTimer?.invalidate()
            self.pollTimer = Timer.scheduledTimer(withTimeInterval: self.intervalSec, repeats: true) { [weak self] _ in
                self?.publishModbusRead()
            }
            self.pingTimer?.invalidate()
            self.pingTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
                self?.connection?.send(content: Data([0xC0, 0x00]), completion: .contentProcessed { _ in })
            }
            self.watchdogTimer?.invalidate()
            self.watchdogTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                guard let self, !self.isStopped else { return }
                if Date().timeIntervalSince(self.lastDataAt) > 15 {
                    self.lastDataAt = Date()
                    self.onSnapshot?(false, nil, "Kết nối quá hạn, đang mở lại...")
                    self.reconnectNow()
                }
            }
        }
    }

    private func publishModbusRead() {
        let adu: [UInt8] = [1, 3, 0, 0, 0, 151]
        let crc = crc16Modbus(Data(adu))
        var frame = Data(adu)
        frame.append(UInt8(crc & 0xFF))
        frame.append(UInt8(crc >> 8))

        var pub = encodeStr("listenApp/\(deviceSN)")
        pub.append(frame)
        var pkt = Data([0x30])
        pkt.append(encodeRemLen(pub.count))
        pkt.append(pub)
        connection?.send(content: pkt, completion: .contentProcessed { _ in })
    }

    private func receiveLoop() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.rxBuffer.append(data)
                self.processBuffer()
            }
            if isComplete || error != nil {
                self.onSnapshot?(false, nil, "Mất kết nối MQTT, đang kết nối lại...")
                self.scheduleReconnect()
                return
            }
            self.receiveLoop()
        }
    }

    private func processBuffer() {
        while rxBuffer.count >= 2 {
            let hdr = rxBuffer[0]
            var idx = 1
            var remLen = 0
            var mult = 1
            var completeVar = false
            while idx < rxBuffer.count {
                let b = rxBuffer[idx]
                remLen += Int(b & 0x7F) * mult
                mult *= 128
                idx += 1
                if (b & 0x80) == 0 {
                    completeVar = true
                    break
                }
            }
            if !completeVar || rxBuffer.count < idx + remLen { break }
            let payload = rxBuffer.subdata(in: idx..<(idx + remLen))
            rxBuffer.removeSubrange(0..<(idx + remLen))

            let pktType = hdr >> 4
            if pktType == 2 { // CONNACK
                if payload.count >= 2 && payload[1] == 0 {
                    onSnapshot?(true, nil, nil)
                    sendSubscribeAndStartPolling()
                }
            } else if pktType == 3, payload.count > 2 { // PUBLISH
                let tLen = Int(UInt16(payload[0]) << 8 | UInt16(payload[1]))
                if 2 + tLen < payload.count {
                    let msg = payload.subdata(in: (2 + tLen)..<payload.count)
                    let hexStr = msg.map { String(format: "%02x", $0) }.joined()
                    if let parsed = parseModbusHex(hexStr) {
                        lastDataAt = Date()
                        onSnapshot?(true, parsed, nil)
                    }
                }
            }
        }
    }

    private func crc16Modbus(_ data: Data) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for b in data {
            crc ^= UInt16(b)
            for _ in 0..<8 {
                if (crc & 1) != 0 {
                    crc = (crc >> 1) ^ 0xA001
                } else {
                    crc >>= 1
                }
            }
        }
        return crc
    }

    private func readReg(_ db: Data, _ regIdx: Int, signed: Bool = false, factor: Double = 1.0) -> Double? {
        let off = regIdx * 2
        guard off + 2 <= db.count else { return nil }
        let rawU = UInt16(db[off]) << 8 | UInt16(db[off + 1])
        let val = signed ? Double(Int16(bitPattern: rawU)) * factor : Double(rawU) * factor
        return (val * 100).rounded() / 100
    }

    private func parseModbusHex(_ payloadHex: String) -> RealtimeData? {
        let sep = "2b2b2b2b"
        var respHex: String?
        if let r = payloadHex.range(of: sep) {
            let after = String(payloadHex[r.upperBound...])
            if after.hasPrefix("0103") { respHex = after }
        } else if payloadHex.hasPrefix("0103") {
            respHex = payloadHex
        }
        guard let respHex, respHex.count >= 12 else { return nil }

        var frame = Data()
        var i = respHex.startIndex
        while i < respHex.endIndex {
            let next = respHex.index(i, offsetBy: 2, limitedBy: respHex.endIndex) ?? respHex.endIndex
            guard next <= respHex.endIndex, let b = UInt8(respHex[i..<next], radix: 16) else { return nil }
            frame.append(b)
            i = next
        }
        guard frame.count >= 6 else { return nil }
        let expCrc = UInt16(frame[frame.count - 2]) | (UInt16(frame[frame.count - 1]) << 8)
        guard crc16Modbus(frame.subdata(in: 0..<(frame.count - 2))) == expCrc else { return nil }

        let db = frame.subdata(in: 3..<(frame.count - 2))
        guard [190, 198, 202, 302].contains(db.count) else { return nil }

        let pv1 = readReg(db, 22)
        let pv2 = readReg(db, 74)
        let pvTotal: Double? = (pv1 != nil || pv2 != nil) ? ((pv1 ?? 0) + (pv2 ?? 0)) : nil

        let batP = readReg(db, 61, signed: true).map { -$0 }
        let batSt = (batP ?? 0) > 0 ? "Đang sạc" : ((batP ?? 0) < 0 ? "Đang xả" : "Nghỉ")

        let gridW = readReg(db, 59, signed: true)
        let gridSt = (gridW ?? 0) > 0 ? "Đang mua EVN" : ((gridW ?? 0) < 0 ? "Đang phát lưới" : "Không tải")

        var tempC: Double?
        if let tr = readReg(db, 24, signed: true) {
            let t = (((tr - 1000.0) / 10.0) * 10).rounded() / 10
            if t > -40 && t < 150 { tempC = t }
        }

        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        df.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")

        return RealtimeData(
            pvPowerW: pvTotal,
            pv1PowerW: pv1,
            pv1VoltageV: readReg(db, 20),
            pv2PowerW: pv2,
            pv2VoltageV: readReg(db, 72),
            batterySocPct: readReg(db, 50),
            batteryPowerW: batP,
            batteryStatus: batSt,
            batteryVoltageV: readReg(db, 11, factor: 0.01),
            batteryCurrentA: readReg(db, 12, signed: true, factor: 0.01).map { -$0 },
            gridPowerW: gridW,
            gridStatus: gridSt,
            gridVoltageV: readReg(db, 15, factor: 0.1),
            loadPowerW: readReg(db, 67, signed: true),
            acOutPowerW: readReg(db, 18),
            acOutVoltageV: readReg(db, 13, factor: 0.1),
            acOutFreqHz: readReg(db, 16, factor: 0.01),
            deviceTempC: tempC,
            inverterStatus: "Đang hoạt động",
            updatedAt: df.string(from: Date())
        )
    }
}
