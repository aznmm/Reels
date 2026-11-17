import SwiftUI
import ReelCore

@main
struct ReelApp: App {
    @State private var env = AppEnvironment()
    #if os(iOS)
    @UIApplicationDelegateAdaptor(PhoneAppDelegate.self) private var appDelegate
    #endif

    init() {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        AppLog.shared.info("Reel started \(version) (\(build))")
    }

    /// tvOS: the side menu (Kodi carry-over L1: Home, Movies, TV Shows first). iPhone: a tab bar (Reel/Phone).
    @ViewBuilder private var root: some View {
        #if os(tvOS)
        @Bindable var env = env
        TabView(selection: $env.selectedTab) {
            Tab("Home", systemImage: "house", value: AppTab.home) { RowsScreen(banner: Rows.homeBanner, rows: Rows.home) }
            Tab("Movies", systemImage: "film", value: AppTab.movies) { RowsScreen(banner: Rows.moviesBanner, rows: Rows.movies) }
            Tab("TV Shows", systemImage: "tv", value: AppTab.tv) { RowsScreen(banner: Rows.tvBanner, rows: Rows.tv) }
            Tab("Search", systemImage: "magnifyingglass", value: AppTab.search) { SearchScreen() }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) { SettingsScreen() }
            Tab("Engine Test", systemImage: "play.rectangle", value: AppTab.engineTest) { EngineTestScreen() }
        }
        .tabViewStyle(.sidebarAdaptable)
        #else
        PhoneRoot().environment(env).preferredColorScheme(.dark)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            root
            .overlay(alignment: .top) {
                if let toast = env.toast {
                    Text(toast).font(.headline).padding(.horizontal, 40).padding(.vertical, 20)
                        .background(.ultraThinMaterial, in: Capsule()).padding(.top, 40)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.easeInOut, value: env.toast)
            .fullScreenCover(item: $env.fullScreen, onDismiss: { env.playbackEnded() }) { screen in
                switch screen {
                case let .play(r): PlayFlowView(request: r).id(r.id).environment(env)   // Play Next: a fresh player, not the old one's state
                case let .chooseSource(r): ChooseSourceView(request: r).environment(env)
                }
            }
            .environment(env)
            .task {
                #if DEBUG
                if let r = TestStream.autoPlay { env.playing = r }
                #endif
                await env.launch()
            }
        }
    }
}
