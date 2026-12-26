import SwiftUI

struct PowerFlowView: View {
    let data: RealtimeData?
    let isConnected: Bool

    var body: some View {
        let pvW = data?.pv_power_w ?? 0
        let loadW = data?.load_power_w ?? 0
        let gridW = data?.grid_power_w ?? 0
        let batW = data?.battery_power_w ?? 0

        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let phase = CGFloat(timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.0)) * 22.0

            ZStack {
                Canvas { context, size in
                    let w = size.width
                    let h = size.height
                    let center = CGPoint(x: w / 2, y: h / 2)
                    let pvPt = CGPoint(x: w * 0.20, y: h * 0.22)
                    let loadPt = CGPoint(x: w * 0.80, y: h * 0.22)
                    let batPt = CGPoint(x: w * 0.20, y: h * 0.78)
                    let gridPt = CGPoint(x: w * 0.80, y: h * 0.78)

                    func drawFlow(from: CGPoint, to: CGPoint, color: Color, active: Bool, reverse: Bool = false) {
                        var path = Path()
                        path.move(to: from)
                        path.addLine(to: to)

                        context.stroke(path, with: .color(.gray.opacity(0.2)), lineWidth: 3.5)
                        if active {
                            let dashPhase = reverse ? phase : -phase
                            context.stroke(
                                path,
                                with: .color(color),
                                style: StrokeStyle(lineWidth: 4.0, lineCap: .round, dash: [8, 10], dashPhase: dashPhase)
                            )
                        }
                    }

                    drawFlow(from: pvPt, to: center, color: .yellow, active: pvW > 5)
                    drawFlow(from: center, to: loadPt, color: .green, active: loadW > 5)
                    drawFlow(from: gridPt, to: center, color: .orange, active: abs(gridW) > 5, reverse: gridW < -5)
                    drawFlow(from: center, to: batPt, color: .blue, active: abs(batW) > 5, reverse: batW < -5)
                }
                .frame(height: 240)

                VStack {
                    HStack {
                        FlowNodeCard(
                            icon: "sun.max.fill",
                            iconColor: .yellow,
                            title: "NLMT (PV)",
                            value: "\(Int(pvW)) W",
                            sub: data?.pv1_voltage_v != nil ? "PV1 \(Int(data!.pv1_voltage_v!))V" : "Không hỗ trợ"
                        )
                        Spacer()
                        FlowNodeCard(
                            icon: "house.fill",
                            iconColor: .green,
                            title: "TẢI NHÀ",
                            value: "\(Int(loadW)) W",
                            sub: data?.ac_out_voltage_v != nil ? "\(Int(data!.ac_out_voltage_v!))V" : "-- V"
                        )
                    }
                    Spacer()
                    HStack {
                        FlowNodeCard(
                            icon: "battery.100.bolt",
                            iconColor: .blue,
                            title: "PIN",
                            value: "\(Int(batW)) W",
                            sub: data?.battery_soc_pct != nil ? "\(Int(data!.battery_soc_pct!))%" : "-- %"
                        )
                        Spacer()
                        FlowNodeCard(
                            icon: "bolt.fill",
                            iconColor: .orange,
                            title: "LƯỚI EVN",
                            value: "\(Int(abs(gridW))) W",
                            sub: data?.grid_status ?? "--"
                        )
                    }
                }
                .frame(height: 240)

                // Biến tần ở giữa
                VStack(spacing: 4) {
                    Image(systemName: "cpu.fill")
                        .font(.title3)
                        .foregroundColor(.blue)
                    Text("LUMENTREE")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundColor(.blue)
                    Text(isConnected ? "\(String(format: "%.1f", data?.device_temp_c ?? 0))°C" : "Offline")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.blue.opacity(0.5), lineWidth: 1.5)
                )
            }
        }
    }
}

private struct FlowNodeCard: View {
    let icon: String
    let iconColor: Color
    let title: String
    let value: String
    let sub: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundColor(iconColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.secondary)
                Text(value)
                    .font(.system(size: 14, weight: .heavy))
                Text(sub)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: 132, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}
