import SwiftUI
import ReelCore
import ReelPlayerKit

/// Builds every service once; injected with .environment.
@Observable @MainActor
final class AppEnvironment {
    let log = AppLog.shared
    @ObservationIgnored let http: HTTPClient
    @ObservationIgnored let tokens: TokenStore = KeychainTokenStore()
    @ObservationIgnored let rdAuth: RealDebridAuth
    @ObservationIgnored let debrid: RealDebridClient
    @ObservationIgnored let resolver: PlayResolver
    /// Set when a service asked us to wait more than 10 s (HTTP 429).
    var slowDownUntil: Date?
    var qualityRules = QualityRules.default

    init() {
        let box = WeakBox()
        http = RateLimitedClient(base: URLSessionHTTPClient(), onLongWait: { seconds in
            Task { @MainActor in box.env?.slowDownUntil = Date() + seconds }
        })
        rdAuth = RealDebridAuth(http: http, store: tokens)
        debrid = RealDebridClient(http: http, auth: rdAuth, log: log)
        let rulesBox = RulesBox()
        resolver = PlayResolver(sources: [TorrentioProvider(http: http, log: log)], debrid: debrid,
                                rules: { rulesBox.value }, log: log)
        box.env = self
    }

    func makeEngine() -> any PlayerEngine { makeDefaultEngine(log: log) }
}

private final class WeakBox: @unchecked Sendable { weak var env: AppEnvironment? }
private final class RulesBox: @unchecked Sendable { var value = QualityRules.default }
