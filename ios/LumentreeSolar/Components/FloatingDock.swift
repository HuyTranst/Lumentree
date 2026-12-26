import SwiftUI

enum AppTab: Int, CaseIterable {
    case home = 0
    case data = 1
    case calc = 2
    case settings = 3

    var title: String {
        switch self {
        case .home: return "Trang Chủ"
        case .data: return "Dữ Liệu"
        case .calc: return "Tính Toán"
        case .settings: return "Cài Đặt"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .data: return "chart.bar.fill"
        case .calc: return "function"
        case .settings: return "gearshape.fill"
        }
    }
}

struct FloatingDock: View {
    @Binding var selectedTab: AppTab

    var body: some View {
        HStack(spacing: 6) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                let isSelected = selectedTab == tab
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                        selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 16, weight: .semibold))
                        if isSelected {
                            Text(tab.title)
                                .font(.system(size: 13, weight: .bold))
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, isSelected ? 16 : 14)
                    .padding(.vertical, 11)
                    .foregroundColor(isSelected ? .white : .secondary)
                    .background(
                        Capsule()
                            .fill(isSelected ? Color.blue : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(7)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.14), radius: 18, x: 0, y: 8)
    }
}
