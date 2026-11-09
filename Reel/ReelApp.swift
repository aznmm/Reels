import SwiftUI
import ReelCore

@main
struct ReelApp: App {
    @State private var env = AppEnvironment()

    init() {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        AppLog.shared.info("Reel started \(version) (\(build))")
    }

    var body: some Scene {
        WindowGroup {
            @Bindable var env = env
            // Kodi carry-over L1: side menu. Home / Movies / TV Shows arrive in stage 3.
            TabView(selection: $env.selectedTab) {
                Tab("Search", systemImage: "magnifyingglass", value: AppTab.search) { SearchScreen() }
                Tab("Settings", systemImage: "gearshape", value: AppTab.settings) { SettingsScreen() }
                Tab("Engine Test", systemImage: "play.rectangle", value: AppTab.engineTest) { EngineTestScreen() }
            }
            .tabViewStyle(.sidebarAdaptable)
            .overlay(alignment: .top) {
                if let toast = env.toast {
                    Text(toast).font(.headline).padding(.horizontal, 40).padding(.vertical, 20)
                        .background(.ultraThinMaterial, in: Capsule()).padding(.top, 40)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.easeInOut, value: env.toast)
            .environment(env)
            .task { await env.launch() }
        }
    }
}
