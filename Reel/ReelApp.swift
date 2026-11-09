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
            Text("Reel").font(.largeTitle)
                .environment(env)
        }
    }
}
