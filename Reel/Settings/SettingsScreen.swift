import SwiftUI
import ReelCore

struct SettingsScreen: View {
    @Environment(AppEnvironment.self) private var env
    @State private var signIn: Service?
    enum Service: String, Identifiable { case rd = "Real-Debrid", trakt = "Trakt"; var id: String { rawValue } }

    var body: some View {
        @Bindable var env = env
        NavigationStack {
            List {
                Section("Real-Debrid") {
                    if let a = env.rdAccount {
                        Text(a.isPremium ? "Signed in as \(a.username) · premium until \(a.premiumUntil?.formatted(date: .abbreviated, time: .omitted) ?? "?")"
                                         : "Signed in as \(a.username) · premium expired")
                    } else if env.rdSignedIn {
                        Text("Signed in")
                    }
                    if env.rdSignedIn {
                        Button("Sign Out of Real-Debrid") { Task { await env.rdAuth.signOut(); await env.refreshAccounts() } }
                    } else {
                        Button("Sign In to Real-Debrid") { signIn = .rd }
                    }
                }
                Section("Trakt") {
                    if env.missingKeys.contains("Trakt") {
                        Text("Add your Trakt keys to Config/Secrets.xcconfig and rebuild.").foregroundStyle(.secondary)
                    } else if env.traktSignedIn {
                        Text("Signed in as \(env.traktUser ?? "…")")
                        Button("Sign Out of Trakt") { Task { await env.traktAuth.signOut(); await env.refreshAccounts() } }
                    } else {
                        Button("Sign In to Trakt") { signIn = .trakt }
                    }
                }
                Section("Quality") {
                    Button("Start with: \(env.qualityRules.topResolution == .r2160 ? "4K" : "1080p")") {
                        env.qualityRules.topResolution = env.qualityRules.topResolution == .r2160 ? .r1080 : .r2160
                    }
                    Button("720p as a last resort: \(env.qualityRules.allow720Fallback ? "On" : "Off")") { env.qualityRules.allow720Fallback.toggle() }
                    Button("Prefer HDR10 over Dolby Vision: \(env.qualityRules.preferNonDolbyVision ? "On" : "Off")") { env.qualityRules.preferNonDolbyVision.toggle() }
                }
                Section("Storage") {
                    Button("Clear cache") {
                        env.tmdbCache.clear(); URLCache.shared.removeAllCachedResponses(); env.showToast("Cache cleared")
                    }
                }
                Section("About") {
                    Text("Reel \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") · \(env.makeEngineName())")
                    Text("Log: Library/Caches/reel.log").foregroundStyle(.secondary)
                    Text("Subtitles start off; press down in the player to turn them on.").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
        }
        .fullScreenCover(item: $signIn) { service in
            switch service {
            case .rd:
                DeviceSignInSheet(service: "Real-Debrid", start: { try await env.rdAuth.startSignIn() }, wait: { try await env.rdAuth.waitForApproval() }) { _ in
                    signIn = nil; Task { await env.refreshAccounts() }
                }
            case .trakt:
                DeviceSignInSheet(service: "Trakt", start: { try await env.traktAuth.startSignIn() }, wait: { try await env.traktAuth.waitForApproval() }) { _ in
                    signIn = nil; Task { await env.refreshAccounts() }
                }
            }
        }
    }
}
