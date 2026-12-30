import SwiftUI

@main
struct LumentreeSolarApp: App {
    @StateObject private var store = SolarStore()
    @State private var selectedTab: AppTab = .home

    var colorSchemeOverride: ColorScheme? {
        switch store.settings.theme {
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
                        HomeView(store: store)
                    case .data:
                        DataView(store: store)
                    case .calc:
                        CalculatorView(store: store)
                    case .settings:
                        SettingsView(store: store)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemGroupedBackground))

                FloatingDock(selectedTab: $selectedTab)
                    .padding(.bottom, 8)
            }
            .overlay(alignment: .top) {
                if let toast = store.toastMessage {
                    Text(toast)
                        .font(.subheadline.bold())
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.ultraThickMaterial, in: Capsule())
                        .shadow(radius: 8)
                        .padding(.top, 12)
                }
            }
            .preferredColorScheme(colorSchemeOverride)
            .sheet(isPresented: Binding(
                get: { store.needsDeviceSetup },
                set: { _ in }
            )) {
                DeviceSetupSheet(store: store)
            }
            .onAppear {
                store.start()
            }
        }
    }
}
