import SwiftUI
import ReelCore
import ReelPlayerKit

/// What the Play button needs to start a title.
struct PlayRequest: Identifiable, Equatable {
    let media: MediaRef
    let resumeProgress: Double?
    let runtimeMinutes: Int?
    let title: String
    let backdropPath: String?
    var buttonTitle = "Play"
    var showsPlayFromStart = false
    /// Episode name, shown on the Play Next card.
    var subtitle: String?
    /// Set by Choose Source: play exactly this file.
    var chosen: RankedCandidate?
    var id: String { media.key + "-\(resumeProgress ?? -1)" + (chosen.map { "-" + $0.id } ?? "") }
}

/// Builds every service once; injected with .environment.
@Observable @MainActor
final class AppEnvironment {
    let log = AppLog.shared
    @ObservationIgnored let http: HTTPClient
    @ObservationIgnored let tokens: TokenStore = KeychainTokenStore()
    @ObservationIgnored let rdAuth: RealDebridAuth
    @ObservationIgnored let debrid: RealDebridClient
    @ObservationIgnored let resolver: PlayResolver
    @ObservationIgnored let tmdb: TMDbClient
    @ObservationIgnored let tmdbCache: ResponseCache
    @ObservationIgnored let traktAuth: TraktAuth
    @ObservationIgnored let trakt: TraktClient
    @ObservationIgnored let reporter: ScrobbleReporter
    @ObservationIgnored let segments: SegmentClient
    @ObservationIgnored private let rulesBox = RulesBox()

    /// Set when a service asked us to wait more than 10 s (HTTP 429).
    var slowDownUntil: Date?
    var missingKeys: [String] = []
    var rdAccount: RDAccount?
    var rdSignedIn = false
    var traktUser: String?
    var traktSignedIn = false
    /// True once the first account check has finished (so "Sign in" hints don't flash at launch).
    var accountsChecked = false
    /// Catalog keys ("movie-155") on My List (the Trakt watchlist).
    var myList: Set<String> = []
    /// Bumped after Trakt confirms a My List change.
    var myListVersion = 0
    var toast: String?
    /// What's playing. One full-screen player for the whole app, presented from the root so it opens from any screen.
    var playing: PlayRequest?
    /// L4b: Trakt's next episode per show, keyed by show + last watched + aired count (see newEpisodes).
    @ObservationIgnored var newEpisodeChecks: [String: EpisodeKey?] = [:]
    /// The Choose Source list, shown full screen from the root like the player.
    var choosingSource: PlayRequest?
    /// One root full-screen cover for both, so switching from the list to the player is a clean swap.
    var fullScreen: FullScreen? {
        get { playing.map(FullScreen.play) ?? choosingSource.map(FullScreen.chooseSource) }
        set { if newValue == nil { playing = nil; choosingSource = nil } }
    }
    var selectedTab: AppTab = AppTab(rawValue: UserDefaults.standard.string(forKey: "ReelStartTab") ?? "") ?? .home   // launch arg for the click test
    /// Bumped after playback so title pages re-read Trakt progress.
    var progressVersion = 0
    var qualityRules: QualityRules {
        didSet { rulesBox.value = qualityRules; Self.save(qualityRules) }
    }

    init() {
        let box = WeakBox()
        let info = Bundle.main.infoDictionary ?? [:]
        func key(_ k: String) -> String {
            let v = (info[k] as? String ?? "").trimmingCharacters(in: .whitespaces)
            return v.hasPrefix("$(") ? "" : v
        }
        let tmdbToken = key("ReelTMDBToken"), traktID = key("ReelTraktClientID"), traktSecret = key("ReelTraktClientSecret")
        var missing: [String] = []
        if tmdbToken.isEmpty { missing.append("TMDb") }
        if traktID.isEmpty { missing.append("Trakt") }   // new Trakt apps have no secret
        missingKeys = missing

        let rules = Self.loadRules()
        qualityRules = rules
        rulesBox.value = rules
        http = RateLimitedClient(base: URLSessionHTTPClient(), onLongWait: { seconds in
            Task { @MainActor in box.env?.slowDownUntil = Date() + seconds }
        })
        rdAuth = RealDebridAuth(http: http, store: tokens)
        debrid = RealDebridClient(http: http, auth: rdAuth, log: log)
        let rb = rulesBox
        resolver = PlayResolver(sources: [TorrentioProvider(http: http, log: log)], debrid: debrid, rules: { rb.value }, log: log)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        tmdbCache = ResponseCache(directory: caches.appending(path: "tmdb"))
        tmdb = TMDbClient(http: http, token: tmdbToken, cache: tmdbCache, log: log)
        // Trakt often answers 429 with Retry-After ~150 s right after a sync (R6): wait up to 5 min for it.
        let traktHTTP = RateLimitedClient(base: URLSessionHTTPClient(), maxWait: 300, onLongWait: { seconds in
            Task { @MainActor in box.env?.slowDownUntil = Date() + seconds }
        })
        traktAuth = TraktAuth(http: traktHTTP, store: tokens, clientID: traktID, clientSecret: traktSecret)
        trakt = TraktClient(http: traktHTTP, auth: traktAuth, clientID: traktID, log: log)
        reporter = ScrobbleReporter(trakt: trakt, queueURL: caches.appending(path: "scrobble-queue.json"), log: log)
        segments = SegmentClient(http: http, log: log)
        box.env = self
        URLCache.shared = URLCache(memoryCapacity: 50_000_000, diskCapacity: 300_000_000)
        if !missing.isEmpty { log.error("missing keys: \(missing.joined(separator: ", ")) — add them to Config/Secrets.xcconfig") }
    }

    func makeEngine() -> any PlayerEngine { makeDefaultEngine(log: log) }

    /// Launch: send scrobbles left over from a killed session, then read both accounts.
    func launch() async {
        NowPlayingMarker.set(false)            // a kill mid-play leaves it behind and blocks every reinstall
        await reporter.flushQueue()
        await refreshAccounts()
    }

    func refreshAccounts() async {
        rdSignedIn = await rdAuth.isSignedIn
        rdAccount = rdSignedIn ? try? await debrid.account() : nil
        if let a = rdAccount { log.info("Real-Debrid signed in as \(a.username), premium=\(a.isPremium)") }
        if await traktAuth.isSignedIn {
            do {
                let user = try await trakt.username()         // R5: prove the token works
                // My List first, then flip signed-in: Recommended loads on that flip and must leave My List out.
                myList = await loadMyList()
                traktUser = user
                traktSignedIn = true
                log.info("Trakt signed in as \(user)")
            } catch AuthError.signedOut {
                traktSignedIn = false; traktUser = nil; myList = []
            } catch {
                log.error("Trakt check failed: \(error)")
                traktSignedIn = true                          // keep the token; probably offline
            }
        } else {
            traktSignedIn = false; traktUser = nil; myList = []
        }
        accountsChecked = true
    }

    func refreshMyList() async {
        guard traktSignedIn else { return }
        myList = await loadMyList()
    }

    private func loadMyList() async -> Set<String> {
        async let movies = try? trakt.watchlistIDs(.movie)
        async let shows = try? trakt.watchlistIDs(.show)
        let (m, s) = await (movies ?? [], shows ?? [])
        return Set(m.map { "movie-\($0)" } + s.map { "show-\($0)" })
    }

    func isOnMyList(_ item: CatalogItem) -> Bool { myList.contains(item.key) }

    /// M2/M3: toggle with a toast, label flips at once.
    func toggleMyList(_ item: CatalogItem) async {
        guard traktSignedIn else { showToast("Sign in to Trakt in Settings to use My List"); return }
        let adding = !isOnMyList(item)
        if adding { myList.insert(item.key) } else { myList.remove(item.key) }
        do {
            try await trakt.setWatchlist(item.kind, tmdb: item.id, on: adding)
            showToast(adding ? "Added to My List" : "Removed from My List")
            myListVersion += 1                                   // the My List row reloads once Trakt has it
        } catch {
            if adding { myList.remove(item.key) } else { myList.insert(item.key) }
            showToast("Couldn't update My List")
        }
    }

    func markWatched(_ media: MediaRef, title: String) async {
        guard traktSignedIn else { showToast("Sign in to Trakt in Settings to mark titles watched"); return }
        do { try await trakt.markWatched(media); showToast("Marked \(title) as watched"); progressVersion += 1 }
        catch { showToast("Couldn't mark as watched") }
    }

    /// An episode and every one before it (earlier seasons whole), from the hold menu on an episode.
    func markWatched(throughEpisodeOf show: Int, season: Int, episode: Int, title: String) async {
        guard traktSignedIn else { showToast("Sign in to Trakt in Settings to mark titles watched"); return }
        do {
            try await trakt.markWatched(show: show, throughSeason: season, episode: episode)
            showToast("Marked \(title) and earlier episodes as watched")
            progressVersion += 1
        } catch { showToast("Couldn't mark as watched") }
    }

    func markUnwatched(_ media: MediaRef, title: String) async {
        guard traktSignedIn else { showToast("Sign in to Trakt in Settings to change what's watched"); return }
        do { try await trakt.markUnwatched(media); showToast("Marked \(title) as unwatched"); progressVersion += 1 }
        catch { showToast("Couldn't mark as unwatched") }
    }

    /// After the player closes: give the last scrobble a moment to reach Trakt, then refresh progress everywhere.
    func playbackEnded() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            await trakt.invalidatePlayback()
            progressVersion += 1
        }
    }

    func showToast(_ text: String) {
        toast = text
        Task { try? await Task.sleep(for: .seconds(2.5)); if toast == text { toast = nil } }
    }

    /// Everything Play needs for a catalog item: movie, or the show's next episode (S1E1 if none).
    func playRequest(for item: CatalogItem, fromStart: Bool = false) async -> PlayRequest? {
        do {
            switch item.kind {
            case .movie:
                let m = try await tmdb.movie(item.id)
                guard let imdb = m.imdbID else { showToast("Not available"); return nil }
                let media = MediaRef.movie(tmdb: item.id, imdb: imdb)
                let progress = fromStart ? nil : try? await trakt.progress(for: media)
                let model = PlayButtonModel.make(progress: progress, runtimeMinutes: m.runtimeMinutes, episode: nil)
                return PlayRequest(media: media, resumeProgress: model.resumeProgress, runtimeMinutes: m.runtimeMinutes, title: item.title, backdropPath: item.backdropPath,
                                   buttonTitle: model.primaryTitle, showsPlayFromStart: model.showsPlayFromStart)
            case .show:
                let s = try await tmdb.show(item.id)
                guard let imdb = s.imdbID else { showToast("Not available"); return nil }
                let next = traktSignedIn ? (try? await trakt.showProgress(imdbID: imdb))?.next : nil
                let key = next ?? EpisodeKey(season: 1, episode: 1)
                let media = MediaRef.episode(showTmdb: item.id, showImdb: imdb, season: key.season, episode: key.episode)
                let progress = fromStart ? nil : try? await trakt.progress(for: media)
                let model = PlayButtonModel.make(progress: progress, runtimeMinutes: s.episodeRuntimeMinutes, episode: key)
                return PlayRequest(media: media, resumeProgress: model.resumeProgress, runtimeMinutes: s.episodeRuntimeMinutes,
                                   title: "\(item.title) S\(key.season) E\(key.episode)", backdropPath: item.backdropPath,
                                   buttonTitle: model.primaryTitle, showsPlayFromStart: model.showsPlayFromStart)
            }
        } catch {
            showToast(missingKeys.contains("TMDb") ? "Add your TMDb key to Config/Secrets.xcconfig and rebuild." : "Couldn't load details")
            return nil
        }
    }

    // MARK: settings persistence
    private static func loadRules() -> QualityRules {
        UserDefaults.standard.data(forKey: "qualityRules").flatMap { try? JSONDecoder().decode(QualityRules.self, from: $0) } ?? .default
    }
    private static func save(_ r: QualityRules) {
        UserDefaults.standard.set(try? JSONEncoder().encode(r), forKey: "qualityRules")
    }
}

enum FullScreen: Identifiable {
    case play(PlayRequest), chooseSource(PlayRequest)
    var id: String {
        switch self { case let .play(r): "play-" + r.id; case let .chooseSource(r): "source-" + r.id }
    }
}

enum AppTab: String, Hashable { case home, movies, tv, search, settings, engineTest }

private final class WeakBox: @unchecked Sendable { weak var env: AppEnvironment? }
private final class RulesBox: @unchecked Sendable { var value = QualityRules.default }
