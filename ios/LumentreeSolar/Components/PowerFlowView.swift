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
            let phase = CGFloat(t.truncatingRemainder(dividingBy: 1.6)) * 24.0
            let p1 = CGFloat((t * 0.55).truncatingRemainder(dividingBy: 1.0))
            let p2 = CGFloat(((t * 0.55) + 0.5).truncatingRemainder(dividingBy: 1.0))
            let sunAngle = Angle.degrees(t.truncatingRemainder(dividingBy: 20.0) * 18.0)

            ZStack {
                // Nền gradient nhẹ tạo chiều sâu Solar Pro
                RoundedRectangle(cornerRadius: 18)
                    .fill(
                        RadialGradient(
                            colors: [Color.blue.opacity(0.10), Color(.secondarySystemGroupedBackground)],
                            center: .center,
                            startRadius: 20,
                            endRadius: 220
                        )
                    )

                // Dây dẫn & Hạt năng lượng chuyển động
                Canvas { context, size in
                    let w = size.width
                    let h = size.height
                    let center = CGPoint(x: w / 2, y: h / 2)
                    let pvPt = CGPoint(x: w * 0.22, y: h * 0.24)
                    let loadPt = CGPoint(x: w * 0.78, y: h * 0.24)
                    let batPt = CGPoint(x: w * 0.22, y: h * 0.76)
                    let gridPt = CGPoint(x: w * 0.78, y: h * 0.76)

                    func drawWire(from: CGPoint, to: CGPoint, color: Color, active: Bool, reverse: Bool = false) {
                        var path = Path()
                        path.move(to: from)
                        let midX = (from.x + to.x) / 2
                        path.addCurve(to: to, control1: CGPoint(x: midX, y: from.y), control2: CGPoint(x: midX, y: to.y))

                        context.stroke(path, with: .color(Color.gray.opacity(0.22)), lineWidth: 3.5)
                        if active {
                            context.stroke(path, with: .color(color.opacity(0.25)), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                            let dashPhase = reverse ? phase : -phase
                            context.stroke(
                                path,
                                with: .color(color),
                                style: StrokeStyle(lineWidth: 3.6, lineCap: .round, dash: [8, 10], dashPhase: dashPhase)
                            )
                            for progBase in [p1, p2] {
                                let prog = reverse ? (1.0 - progBase) : progBase
                                let pt = cubicBezier(p0: from, p1: CGPoint(x: midX, y: from.y), p2: CGPoint(x: midX, y: to.y), p3: to, t: prog)
                                context.fill(Path(ellipseIn: CGRect(x: pt.x - 5.5, y: pt.y - 5.5, width: 11, height: 11)), with: .color(color))
                                context.fill(Path(ellipseIn: CGRect(x: pt.x - 2.5, y: pt.y - 2.5, width: 5, height: 5)), with: .color(.white))
                            }
                        }
                    }

                    drawWire(from: pvPt, to: center, color: .yellow, active: pvW > 5)
                    drawWire(from: center, to: loadPt, color: .green, active: loadW > 5)
                    drawWire(from: gridPt, to: center, color: .orange, active: abs(gridW) > 5, reverse: gridW < -5)
                    drawWire(from: center, to: batPt, color: .blue, active: abs(batW) > 5, reverse: batW < -5)
                }
                .frame(height: 310)

                // 4 Node góc
                VStack {
                    HStack {
                        SolarPanelGraphicNode(powerW: pvW, volt: data.pv1VoltageV, sunAngle: sunAngle)
                        Spacer()
                        HouseGraphicNode(powerW: loadW, acVolt: data.acOutVoltageV)
                    }
                    Spacer()
                    HStack {
                        BatteryGraphicNode(powerW: batW, soc: data.batterySocPct, volt: data.batteryVoltageV)
                        Spacer()
                        EvnTowerGraphicNode(powerW: gridW, status: data.gridStatus ?? "--")
                    }
                }
                .padding(10)
                .frame(height: 310)

                // Biến tần trung tâm
                InverterCenterNode(
                    isConnected: isConnected,
                    tempC: data.deviceTempC,
                    freqHz: data.acOutFreqHz,
                    pvActive: pvW > 5
                )
            }
        }
    }

    private func cubicBezier(p0: CGPoint, p1: CGPoint, p2: CGPoint, p3: CGPoint, t: CGFloat) -> CGPoint {
        let u = 1 - t
        let tt = t * t
        let uu = u * u
        let uuu = uu * u
        let ttt = tt * t
        return CGPoint(
            x: uuu * p0.x + 3 * uu * t * p1.x + 3 * u * tt * p2.x + ttt * p3.x,
            y: uuu * p0.y + 3 * uu * t * p1.y + 3 * u * tt * p2.y + ttt * p3.y
        )
    }
}

private struct SolarPanelGraphicNode: View {
    let powerW: Double
    let volt: Double?
    let sunAngle: Angle

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                // Mặt trời xoay tia nắng
                ZStack {
                    Circle().fill(Color.yellow.opacity(0.25)).frame(width: 24, height: 24)
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 16))
                        .foregroundColor(.orange)
                        .rotationEffect(sunAngle)
                }
                // Giàn tấm pin 3D vẽ vector
                Canvas { ctx, size in
                    var panel = Path()
                    panel.move(to: CGPoint(x: 8, y: 2))
                    panel.addLine(to: CGPoint(x: size.width - 2, y: 2))
                    panel.addLine(to: CGPoint(x: size.width - 8, y: size.height - 2))
                    panel.addLine(to: CGPoint(x: 2, y: size.height - 2))
                    panel.closeSubpath()
                    ctx.fill(panel, with: .linearGradient(
                        Gradient(colors: [Color(red: 0.12, green: 0.25, blue: 0.69), Color(red: 0.06, green: 0.09, blue: 0.16)]),
                        startPoint: .zero,
                        endPoint: CGPoint(x: size.width, y: size.height)
                    ))
                    ctx.stroke(panel, with: .color(Color.cyan.opacity(0.8)), lineWidth: 1.5)
                    for i in 1...2 {
                        let y = (size.height / 3) * CGFloat(i)
                        var hLine = Path()
                        hLine.move(to: CGPoint(x: 6 - CGFloat(i), y: y))
                        hLine.addLine(to: CGPoint(x: size.width - 4 - CGFloat(i), y: y))
                        ctx.stroke(hLine, with: .color(Color.blue.opacity(0.55)), lineWidth: 1)
                    }
                    for j in 1...3 {
                        let x = (size.width / 4) * CGFloat(j)
                        var vLine = Path()
                        vLine.move(to: CGPoint(x: x + 2, y: 2))
                        vLine.addLine(to: CGPoint(x: x - 3, y: size.height - 2))
                        ctx.stroke(vLine, with: .color(Color.blue.opacity(0.55)), lineWidth: 1)
                    }
                }
                .frame(width: 58, height: 34)
            }
            Text("NLMT (PV)")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundColor(.secondary)
            Text("\(Int(powerW)) W")
                .font(.system(size: 17, weight: .heavy))
                .foregroundColor(.orange)
            Text(volt.map { "PV1 \(Int($0))V" } ?? "-- V")
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
        .padding(10)
        .frame(width: 138, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.yellow.opacity(0.35), lineWidth: 1.2))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 3)
    }
}

private struct HouseGraphicNode: View {
    let powerW: Double
    let acVolt: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            // Ngôi nhà Flat Pro vẽ vector
            Canvas { ctx, size in
                var roof = Path()
                roof.move(to: CGPoint(x: size.width / 2, y: 2))
                roof.addLine(to: CGPoint(x: size.width - 2, y: 18))
                roof.addLine(to: CGPoint(x: 2, y: 18))
                roof.closeSubpath()
                ctx.fill(roof, with: .linearGradient(
                    Gradient(colors: [.cyan, .blue]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: size.width, y: 18)
                ))
                let wall = CGRect(x: 7, y: 18, width: size.width - 14, height: size.height - 20)
                ctx.fill(Path(roundedRect: wall, cornerRadius: 2), with: .color(Color(.systemBackground)))
                ctx.stroke(Path(roundedRect: wall, cornerRadius: 2), with: .color(Color.gray.opacity(0.4)), lineWidth: 1)
                let win = CGRect(x: 12, y: 22, width: 9, height: 8)
                ctx.fill(Path(roundedRect: win, cornerRadius: 1.5), with: .color(powerW > 5 ? .yellow : .gray.opacity(0.3)))
                let door = CGRect(x: 26, y: 22, width: 9, height: 14)
                ctx.fill(Path(roundedRect: door, cornerRadius: 1.5), with: .color(.blue))
            }
            .frame(width: 46, height: 36)

            Text("TẢI NHÀ")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundColor(.secondary)
            Text("\(Int(powerW)) W")
                .font(.system(size: 17, weight: .heavy))
                .foregroundColor(.green)
            Text(acVolt.map { "AC \(Int($0))V" } ?? "-- V")
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
        .padding(10)
        .frame(width: 138, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.green.opacity(0.35), lineWidth: 1.2))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 3)
    }
}

private struct BatteryGraphicNode: View {
    let powerW: Double
    let soc: Double?
    let volt: Double?

    var body: some View {
        let pct = max(0, min(1, (soc ?? 0) / 100.0))
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color.blue, lineWidth: 2)
                        .frame(width: 24, height: 32)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.blue.opacity(0.85))
                        .frame(width: 18, height: max(4, 26 * pct))
                        .padding(.bottom, 3)
                }
                Text(soc.map { "\(Int($0))%" } ?? "--%")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.blue)
            }
            Text("PIN LƯU TRỮ")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundColor(.secondary)
            Text("\(Int(powerW)) W")
                .font(.system(size: 16, weight: .heavy))
                .foregroundColor(.blue)
            Text(volt.map { String(format: "%.1f V", $0) } ?? "-- V")
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
        .padding(10)
        .frame(width: 138, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.blue.opacity(0.3), lineWidth: 1.2))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 3)
    }
}

private struct EvnTowerGraphicNode: View {
    let powerW: Double
    let status: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            // Trụ điện EVN vẽ vector
            Canvas { ctx, size in
                let cx = size.width / 2
                var tower = Path()
                tower.move(to: CGPoint(x: cx, y: 2))
                tower.addLine(to: CGPoint(x: cx - 11, y: size.height - 2))
                tower.move(to: CGPoint(x: cx, y: 2))
                tower.addLine(to: CGPoint(x: cx + 11, y: size.height - 2))
                tower.move(to: CGPoint(x: 4, y: 10))
                tower.addLine(to: CGPoint(x: size.width - 4, y: 10))
                tower.move(to: CGPoint(x: 6, y: 20))
                tower.addLine(to: CGPoint(x: size.width - 6, y: 20))
                tower.move(to: CGPoint(x: cx - 6, y: 20))
                tower.addLine(to: CGPoint(x: cx + 8, y: 30))
                tower.move(to: CGPoint(x: cx + 6, y: 20))
                tower.addLine(to: CGPoint(x: cx - 8, y: 30))
                ctx.stroke(tower, with: .color(.orange), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            .frame(width: 40, height: 34)

            Text("TRỤ ĐIỆN EVN")
                .font(.system(size: 9.5, weight: .bold))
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
        .frame(width: 138, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.orange.opacity(0.35), lineWidth: 1.2))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 3)
    }
}

private struct InverterCenterNode: View {
    let isConnected: Bool
    let tempC: Double?
    let freqHz: Double?
    let pvActive: Bool

    var body: some View {
        VStack(spacing: 5) {
            Capsule()
                .fill(Color.gray.opacity(0.3))
                .frame(width: 46, height: 4)
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(red: 0.06, green: 0.09, blue: 0.16))
                .frame(width: 84, height: 48)
                .overlay(
                    VStack(spacing: 2) {
                        Text("LUMENTREE")
                            .font(.system(size: 9, weight: .black))
                            .foregroundColor(.cyan)
                        Text(isConnected ? "ONLINE" : "OFFLINE")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(isConnected ? .green : .red)
                        Text("\(tempC.map { String(format: "%.1f°C", $0) } ?? "--") • \(freqHz.map { String(format: "%.0fHz", $0) } ?? "--")")
                            .font(.system(size: 8))
                            .foregroundColor(.gray)
                    }
                )
            HStack(spacing: 7) {
                Circle().fill(isConnected ? Color.green : Color.red).frame(width: 6, height: 6)
                Circle().fill(Color.blue).frame(width: 6, height: 6)
                Circle().fill(pvActive ? Color.yellow : Color.gray).frame(width: 6, height: 6)
            }
        }
        .padding(9)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.blue.opacity(0.65), lineWidth: 2))
        .shadow(color: .blue.opacity(0.22), radius: 12)
    }
}
