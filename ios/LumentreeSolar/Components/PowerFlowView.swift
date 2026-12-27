import SwiftUI

struct PowerFlowView: View {
    let data: RealtimeData
    let isConnected: Bool

    var body: some View {
        let pvW = data.pvPowerW ?? 0
        let loadW = data.loadPowerW ?? 0
        let gridW = data.gridPowerW ?? 0
        let batW = data.batteryPowerW ?? 0

        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let phase = CGFloat(t.truncatingRemainder(dividingBy: 1.8)) * 22.0
            let particleT = CGFloat((t * 0.65).truncatingRemainder(dividingBy: 1.0))

            ZStack {
                Canvas { context, size in
                    let w = size.width
                    let h = size.height
                    let center = CGPoint(x: w / 2, y: h / 2)
                    let pvPt = CGPoint(x: w * 0.22, y: h * 0.22)
                    let loadPt = CGPoint(x: w * 0.78, y: h * 0.22)
                    let batPt = CGPoint(x: w * 0.22, y: h * 0.78)
                    let gridPt = CGPoint(x: w * 0.78, y: h * 0.78)

                    func drawWire(from: CGPoint, to: CGPoint, color: Color, active: Bool, reverse: Bool = false) {
                        var path = Path()
                        path.move(to: from)
                        let midX = (from.x + to.x) / 2
                        path.addCurve(to: to, control1: CGPoint(x: midX, y: from.y), control2: CGPoint(x: midX, y: to.y))

                        context.stroke(path, with: .color(.gray.opacity(0.22)), lineWidth: 3.5)
                        if active {
                            // Glow mềm
                            context.stroke(path, with: .color(color.opacity(0.28)), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                            let dashPhase = reverse ? phase : -phase
                            context.stroke(
                                path,
                                with: .color(color),
                                style: StrokeStyle(lineWidth: 3.8, lineCap: .round, dash: [8, 10], dashPhase: dashPhase)
                            )
                            // Hạt năng lượng chạy dọc đường cong Bezier
                            let prog = reverse ? (1.0 - particleT) : particleT
                            let pt = cubicBezier(p0: from, p1: CGPoint(x: midX, y: from.y), p2: CGPoint(x: midX, y: to.y), p3: to, t: prog)
                            let orb = CGRect(x: pt.x - 5, y: pt.y - 5, width: 10, height: 10)
                            context.fill(Path(ellipseIn: orb), with: .color(color))
                            let core = CGRect(x: pt.x - 2.5, y: pt.y - 2.5, width: 5, height: 5)
                            context.fill(Path(ellipseIn: core), with: .color(.white))
                        }
                    }

                    drawWire(from: pvPt, to: center, color: .yellow, active: pvW > 5)
                    drawWire(from: center, to: loadPt, color: .green, active: loadW > 5)
                    drawWire(from: gridPt, to: center, color: .orange, active: abs(gridW) > 5, reverse: gridW < -5)
                    drawWire(from: center, to: batPt, color: .blue, active: abs(batW) > 5, reverse: batW < -5)
                }
                .frame(height: 290)

                VStack {
                    HStack {
                        // 1. Mặt trời + Tấm pin NLMT
                        SolarPanelNode(
                            powerW: pvW,
                            sub: data.pv1VoltageV != nil ? "PV1 \(Int(data.pv1VoltageV!))V" : "-- V"
                        )
                        Spacer()
                        // 2. Ngôi nhà hiện đại
                        HouseNode(
                            powerW: loadW,
                            sub: data.acOutVoltageV != nil ? "\(Int(data.acOutVoltageV!))V" : "-- V"
                        )
                    }
                    Spacer()
                    HStack {
                        // 4. Pin lưu trữ
                        BatteryNode(
                            powerW: batW,
                            soc: data.batterySocPct,
                            volt: data.batteryVoltageV
                        )
                        Spacer()
                        // 5. Trụ điện EVN
                        EvnTowerNode(
                            powerW: gridW,
                            status: data.gridStatus ?? "--"
                        )
                    }
                }
                .frame(height: 290)

                // 3. Biến tần LUMENTREE trung tâm
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color(red: 0.06, green: 0.09, blue: 0.16))
                        .frame(width: 78, height: 42)
                        .overlay(
                            VStack(spacing: 2) {
                                Text("LUMENTREE")
                                    .font(.system(size: 8.5, weight: .black))
                                    .foregroundColor(.cyan)
                                Text(isConnected ? "ONLINE" : "OFFLINE")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(isConnected ? .green : .red)
                                Text("\(data.deviceTempC.map { String(format: "%.1f°C", $0) } ?? "--") • \(data.acOutFreqHz.map { String(format: "%.0fHz", $0) } ?? "--")")
                                    .font(.system(size: 7.5))
                                    .foregroundColor(.gray)
                            }
                        )
                    HStack(spacing: 6) {
                        Circle().fill(isConnected ? Color.green : Color.gray).frame(width: 5, height: 5)
                        Circle().fill(Color.blue).frame(width: 5, height: 5)
                        Circle().fill(pvW > 5 ? Color.yellow : Color.gray).frame(width: 5, height: 5)
                    }
                }
                .padding(8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.blue.opacity(0.6), lineWidth: 2))
                .shadow(color: .blue.opacity(0.18), radius: 10)
            }
        }
    }

    private func cubicBezier(p0: CGPoint, p1: CGPoint, p2: CGPoint, p3: CGPoint, t: CGFloat) -> CGPoint {
        let u = 1 - t
        let tt = t * t
        let uu = u * u
        let uuu = uu * u
        let ttt = tt * t
        let x = uuu * p0.x + 3 * uu * t * p1.x + 3 * u * tt * p2.x + ttt * p3.x
        let y = uuu * p0.y + 3 * uu * t * p1.y + 3 * u * tt * p2.y + ttt * p3.y
        return CGPoint(x: x, y: y)
    }
}

private struct SolarPanelNode: View {
    let powerW: Double
    let sub: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "sun.max.fill")
                    .foregroundColor(.orange)
                    .font(.system(size: 16))
                Image(systemName: "rectangle.grid.3x2.fill")
                    .foregroundColor(.blue)
                    .font(.system(size: 18))
            }
            Text("NLMT (PV)")
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.secondary)
            Text("\(Int(powerW)) W")
                .font(.system(size: 16, weight: .heavy))
                .foregroundColor(.orange)
            Text(sub)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
        .padding(10)
        .frame(width: 132, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

private struct HouseNode: View {
    let powerW: Double
    let sub: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "house.fill")
                .foregroundColor(.green)
                .font(.system(size: 20))
            Text("TẢI NHÀ")
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.secondary)
            Text("\(Int(powerW)) W")
                .font(.system(size: 16, weight: .heavy))
                .foregroundColor(.green)
            Text(sub)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
        .padding(10)
        .frame(width: 132, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

private struct BatteryNode: View {
    let powerW: Double
    let soc: Double?
    let volt: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "battery.100.bolt")
                .foregroundColor(.blue)
                .font(.system(size: 20))
            Text("PIN LƯU TRỮ")
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.secondary)
            Text("\(Int(powerW)) W")
                .font(.system(size: 16, weight: .heavy))
                .foregroundColor(.blue)
            Text("\(soc.map { "\(Int($0))%" } ?? "--%") • \(volt.map { String(format: "%.1fV", $0) } ?? "--V")")
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
        .padding(10)
        .frame(width: 132, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

private struct EvnTowerNode: View {
    let powerW: Double
    let status: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "bolt.horizontal.circle.fill")
                .foregroundColor(.orange)
                .font(.system(size: 20))
            Text("TRỤ ĐIỆN EVN")
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.secondary)
            Text("\(Int(abs(powerW))) W")
                .font(.system(size: 16, weight: .heavy))
                .foregroundColor(.orange)
            Text(status)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(width: 132, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}
