import SwiftUI

@main
struct LumentreeSolarApp: App {
    @StateObject private var hub = HubClient()
    @State private var selectedTab: AppTab = .home

    var colorSchemeOverride: ColorScheme? {
        switch hub.appTheme {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    var body: some Scene {
        WindowGroup {
            ZStack(alignment: .bottom) {
                Group {
                    switch selectedTab {
                    case .home:
                        HomeView(hub: hub)
                    case .data:
                        DataView(hub: hub)
                    case .calc:
                        CalculatorView(hub: hub)
                    case .settings:
                        SettingsView(hub: hub)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemGroupedBackground))

                FloatingDock(selectedTab: $selectedTab)
                    .padding(.bottom, 8)
            }
            .overlay(alignment: .top) {
                if let toast = hub.toastMessage {
                    Text(toast)
                        .font(.subheadline.bold())
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.ultraThickMaterial, in: Capsule())
                        .shadow(radius: 8)
                        .padding(.top, 12)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .preferredColorScheme(colorSchemeOverride)
            .onAppear {
                hub.startPolling()
            }
        }
    }
}
