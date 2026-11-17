import SwiftUI
import ReelCore

struct SettingsScreen: View {
    @Environment(AppEnvironment.self) private var env
    @State private var signIn: Service?
    enum Service: String, Identifiable { case rd = "Real-Debrid", trakt = "Trakt"; var id: String { rawValue } }

    var body: some View {
        #if os(iOS)
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "play.tv").font(.largeTitle).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Reel \(version)").font(.headline)
                            Text("Player: \(env.makeEngineName())").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                } footer: { Text("Subtitles start off. In the player, tap Subtitles for Subtitles and Audio.") }
                sections
            }
            .navigationTitle("Settings")
        }
        .fullScreenCover(item: $signIn) { signInSheet($0) }
        #else
        HStack(alignment: .top, spacing: 80) {
            // Left: what Reel is and how it's set up (always visible; plain text in a tvOS list can't be scrolled to).
            VStack(spacing: 24) {
                Image(systemName: "play.tv").font(.system(size: 220)).foregroundStyle(.secondary).padding(.top, 120)
                Text("Reel \(version)").font(.title3.bold())
                Text("Player: \(env.makeEngineName())").foregroundStyle(.secondary)
                Text("Subtitles start off. In the player, press down for Subtitles and Audio.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(width: 640)
            List { sections }
        }
        .padding(.horizontal, 80)
        .fullScreenCover(item: $signIn) { signInSheet($0) }
        #endif
    }

    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    @ViewBuilder private var sections: some View {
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
    }

    @ViewBuilder private func signInSheet(_ service: Service) -> some View {
        switch service {
        case .rd:
            DeviceSignInSheet(service: "Real-Debrid", start: { try await env.rdAuth.startSignIn() }, wait: { try await env.rdAuth.waitForApproval() }) { ok in
                signIn = nil
                Task { await env.refreshAccounts(); if ok { env.showToast("Signed in to Real-Debrid") } }
            }
        case .trakt:
            DeviceSignInSheet(service: "Trakt", start: { try await env.traktAuth.startSignIn() }, wait: { try await env.traktAuth.waitForApproval() }) { ok in
                signIn = nil
                Task { await env.refreshAccounts(); if ok { env.showToast("Signed in to Trakt as \(env.traktUser ?? "you")") } }
            }
        }
    }
}
