import Foundation
import ReelCore

/// One Continue Watching card: the entry plus the show or movie it belongs to.
struct ContinueCard: Identifiable, Sendable {
    let entry: ContinueEntry
    let item: CatalogItem
    let runtimeMinutes: Int?
    var id: String { entry.id }

    var episode: EpisodeKey? {
        if case let .episode(_, _, s, e) = entry.media { EpisodeKey(season: s, episode: e) } else { nil }
    }
    var subtitle: String {
        let ep = episode.map { "S\($0.season) E\($0.episode)" }
        if entry.isNew, let e = episode { return [e.episode == 1 ? "New Season" : "New Episode", ep].compactMap { $0 }.joined(separator: " · ") }
        guard let p = entry.progress else { return [ep, "Next episode"].compactMap { $0 }.joined(separator: " · ") }
        let left = runtimeMinutes.map { max(1, Int((Double($0) * (100 - p) / 100).rounded())) }
        return [ep, left.map { "\($0) min left" }].compactMap { $0 }.joined(separator: " · ")
    }
}

enum RowContent: Sendable {
    case posters([CatalogItem])
    case continuing([ContinueCard])
    var isEmpty: Bool {
        switch self { case let .posters(p): p.isEmpty; case let .continuing(c): c.isEmpty }
    }
}

extension RowSpec {
    /// Rows that need a Trakt sign-in.
    var isPersonal: Bool {
        switch source {
        case .tmdb, .streaming: false
        default: true
        }
    }
}

extension AppEnvironment {
    func loadRow(_ spec: RowSpec) async -> RowContent {
        switch spec.source {
        case let .tmdb(path, params, kind):
            return .posters((try? await tmdb.list(path, params, kind: kind)) ?? [])
        case let .streaming(providers, kind):
            let q = Streaming.queries(kind, providers: providers)
            let path = kind == .movie ? "/discover/movie" : "/discover/tv"
            async let popular = try? tmdb.list(path, q.popular, kind: kind)
            async let new = try? tmdb.list(path, q.new, kind: kind)
            let (p, n) = await (popular ?? [], new ?? [])
            return .posters(Streaming.mix(popular: p, new: n))
        case .continueTV:
            guard traktSignedIn else { return .continuing([]) }
            async let partway = try? trakt.partwayEpisodes()
            async let next = try? trakt.nextEpisodes()
            let (p, n) = await (partway ?? [], next ?? [])
            let new = await newEpisodes(skipping: Set((p + n).map(\.showOrMovieTmdb)))
            return .continuing(await cards(ContinueWatching.mergeTV(partway: p, next: n + new)))
        case .continueMovies:
            guard traktSignedIn else { return .continuing([]) }
            return .continuing(await cards((try? await trakt.continueMovies()) ?? []))
        case .myList:
            guard traktSignedIn else { return .posters([]) }
            async let m = try? trakt.watchlistIDs(.movie)
            async let s = try? trakt.watchlistIDs(.show)
            let (mi, si) = await (m ?? [], s ?? [])
            async let movies = items(mi, .movie)
            async let shows = items(si, .show)
            return .posters(ContinueWatching.interleave(await movies, await shows, excluding: [], cap: 500))
        case let .recommended(kind):
            return .posters(await recommended(kind))
        }
    }

    /// L5: Trakt recommendations plus TMDb "recommendations" for 2 seeds each from history, in-progress titles and My List.
    /// Anything on My List, watched or started is left out. Movies and shows alternate. Cap 40.
    func recommended(_ only: MediaKind?) async -> [CatalogItem] {
        guard traktSignedIn else { return [] }
        var exclude = myList
        var perKind: [MediaKind: [CatalogItem]] = [:]
        for kind in only.map({ [$0] }) ?? [.movie, .show] {
            async let recIDs = try? trakt.recommendations(kind)
            async let history = try? trakt.historyIDs(kind, limit: 20)
            async let watched = try? trakt.watchedIDs(kind)
            async let started = kind == .movie ? try? trakt.continueMovies() : try? trakt.partwayEpisodes()
            let startedIDs = (await started ?? []).map(\.showOrMovieTmdb)
            let listed = myList.compactMap { k -> Int? in k.hasPrefix("\(kind.rawValue)-") ? Int(k.dropFirst(kind.rawValue.count + 1)) : nil }
            var seeds: [Int] = []
            for id in Array((await history ?? []).uniqued().prefix(2)) + Array(startedIDs.uniqued().prefix(2)) + listed.prefix(2) where !seeds.contains(id) { seeds.append(id) }
            for id in (await watched ?? []) + startedIDs { exclude.insert("\(kind.rawValue)-\(id)") }
            let path = kind == .movie ? "movie" : "tv"
            let rec = await recIDs ?? []
            async let fromTrakt = items(rec, kind)
            let fromSeeds = await withTaskGroup(of: (Int, [CatalogItem]).self) { group in
                for (i, id) in seeds.enumerated() {
                    group.addTask { (i, (try? await self.tmdb.list("/\(path)/\(id)/recommendations", [:], kind: kind)) ?? []) }
                }
                var out = [[CatalogItem]](repeating: [], count: seeds.count)
                for await (i, list) in group { out[i] = list }
                return out
            }
            perKind[kind] = ContinueWatching.roundRobin([await fromTrakt] + fromSeeds)
        }
        return ContinueWatching.interleave(perKind[.movie] ?? [], perKind[.show] ?? [], excluding: exclude, cap: 40)
    }

    /// L4b: a new season (or new episodes) of a show you'd caught up on, once it airs. Trakt's next episode for each
    /// show with unseen episodes, kept when it aired after you last watched the show (see ContinueWatching.isNew).
    /// Answers are cached per show until you watch it again or more episodes air, so only the first load asks Trakt.
    func newEpisodes(skipping: Set<Int>) async -> [ContinueEntry] {
        let shows: [WatchedShow]
        do { shows = try await trakt.watchedShows() } catch { log.error("new episodes: Trakt watched shows failed: \(error)"); return [] }
        let hidden = (try? await trakt.hiddenShows()) ?? []
        let candidates = ContinueWatching.newEpisodeCandidates(shows, hidden: hidden, skipping: skipping)
        var found: [ContinueEntry] = []
        for start in stride(from: 0, to: candidates.count, by: 6) {
            let batch = candidates[start..<min(start + 6, candidates.count)]
            await withTaskGroup(of: ContinueEntry?.self) { group in
                for show in batch { group.addTask { await self.newEpisode(show) } }
                for await entry in group { if let entry { found.append(entry) } }
            }
        }
        log.info("new episodes for Continue Watching: \(found.count) found; \(shows.count) watched shows, \(candidates.count) with unseen episodes")
        return found
    }

    private func newEpisode(_ show: WatchedShow) async -> ContinueEntry? {
        let key = "\(show.tmdb)-\(show.lastWatched.timeIntervalSince1970)-\(show.airedEpisodes)"
        let next: EpisodeKey?
        if let cached = newEpisodeChecks[key] { next = cached } else {
            guard let progress = try? await trakt.showProgress(imdbID: show.imdb) else { return nil }
            next = progress.next
            newEpisodeChecks[key] = .some(next)
        }
        guard let next, let episodes = try? await tmdb.season(show: show.tmdb, number: next.season) else { return nil }
        let airDate = episodes.first { $0.number == next.episode }?.airDate
        guard ContinueWatching.isNew(airDate: airDate, lastWatched: show.lastWatched), let airDate else { return nil }
        return ContinueEntry(showOrMovieTmdb: show.tmdb, kind: .show,
                             media: .episode(showTmdb: show.tmdb, showImdb: show.imdb, season: next.season, episode: next.episode),
                             progress: nil, pausedAt: airDate, isNew: true)
    }

    /// TMDb details for Trakt ids, in order, 8 at a time; failures are skipped.
    func items(_ ids: [Int], _ kind: MediaKind) async -> [CatalogItem] {
        let found = await details(ids.map { ($0, kind) })
        return found.compactMap { $0?.item }
    }

    func cards(_ entries: [ContinueEntry]) async -> [ContinueCard] {
        let found = await details(entries.map { ($0.showOrMovieTmdb, $0.kind) })
        return zip(entries, found).compactMap { e, d in d.map { ContinueCard(entry: e, item: $0.item, runtimeMinutes: $0.runtime) } }
    }

    private func details(_ keys: [(Int, MediaKind)]) async -> [(item: CatalogItem, runtime: Int?)?] {
        let tmdb = tmdb
        return await withTaskGroup(of: (Int, (item: CatalogItem, runtime: Int?)?).self) { group in
            var out = [(item: CatalogItem, runtime: Int?)?](repeating: nil, count: keys.count)
            var next = 0
            func add() {
                guard next < keys.count else { return }
                let (i, (id, kind)) = (next, keys[next]); next += 1
                group.addTask {
                    switch kind {
                    case .movie: (i, (try? await tmdb.movie(id)).map { ($0.item, $0.runtimeMinutes) })
                    case .show: (i, (try? await tmdb.show(id)).map { ($0.item, $0.episodeRuntimeMinutes) })
                    }
                }
            }
            for _ in 0..<8 { add() }
            for await (i, d) in group { out[i] = d; add() }
            return out
        }
    }

    /// Play a Continue Watching card straight away: no network needed.
    func playRequest(for card: ContinueCard) -> PlayRequest {
        let model = PlayButtonModel.make(progress: card.entry.progress, runtimeMinutes: card.runtimeMinutes, episode: card.episode)
        let title = card.episode.map { "\(card.item.title) S\($0.season) E\($0.episode)" } ?? card.item.title
        return PlayRequest(media: card.entry.media, resumeProgress: model.resumeProgress, runtimeMinutes: card.runtimeMinutes,
                           title: title, backdropPath: card.item.backdropPath, buttonTitle: model.primaryTitle, showsPlayFromStart: model.showsPlayFromStart)
    }
}

extension Array where Element: Hashable {
    func uniqued() -> [Element] { var seen = Set<Element>(); return filter { seen.insert($0).inserted } }
}

extension AppEnvironment {
    /// P5: the episode after this one, ready to play (resumes if it was started). Nil for movies and the last episode.
    func nextEpisodeRequest(after request: PlayRequest) async -> PlayRequest? {
        guard case let .episode(showID, imdb, s, e) = request.media, let show = try? await tmdb.show(showID),
              let next = NextEpisode.after(season: s, episode: e, seasons: show.seasons, lastAired: show.lastAired) else { return nil }
        let episodeTitle = (try? await tmdb.season(show: showID, number: next.season))?.first { $0.number == next.episode }?.title
        return await episodeRequest(show: show, imdb: imdb, key: next, episodeTitle: episodeTitle, backdropPath: request.backdropPath)
    }

    /// Any episode, resuming where Trakt says you stopped (Play Next, the player's Episodes row).
    func episodeRequest(show: ShowDetails, imdb: String, key: EpisodeKey, episodeTitle: String?, backdropPath: String?) async -> PlayRequest {
        let media = MediaRef.episode(showTmdb: show.item.id, showImdb: imdb, season: key.season, episode: key.episode)
        let progress = traktSignedIn ? (try? await trakt.progress(for: media)) ?? nil : nil
        let model = PlayButtonModel.make(progress: progress, runtimeMinutes: show.episodeRuntimeMinutes, episode: key)
        var r = PlayRequest(media: media, resumeProgress: model.resumeProgress, runtimeMinutes: show.episodeRuntimeMinutes,
                            title: "\(show.item.title) S\(key.season) E\(key.episode)", backdropPath: backdropPath ?? show.item.backdropPath)
        r.subtitle = episodeTitle
        return r
    }
}
