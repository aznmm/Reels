import SwiftUI
import ReelCore

struct TitleScreen: View {
    @Environment(AppEnvironment.self) private var env
    let item: CatalogItem
    let play: (PlayRequest) -> Void
    let open: (CatalogItem) -> Void
    let openPerson: (Person) -> Void
    @State private var movie: MovieDetails?
    @State private var show: ShowDetails?
    @State private var primary: PlayRequest?
    @State private var loading = true
    /// Set once the first load is done: the rows below appear together with Play, so Play gets the focus, not a poster.
    @State private var ready = false
    @FocusState private var playFocused: Bool
    /// Scrolled past the top: the backdrop dims so the episodes and rows below stay easy to read.
    @State private var scrolled = false
    @State private var season = 1
    @State private var episodes: [Episode] = []
    @State private var watched: ShowWatchedProgress?
    @State private var episodeProgress: [Int: Double] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                header
                buttons
                if ready, let show { seasons(show); EpisodeList(episodes: episodes, watched: watched, progress: episodeProgress, play: playEpisode) }
                if ready, let extras {
                    if !extras.related.isEmpty { RelatedRow(items: extras.related, open: open, play: play).padding(.top, 30) }
                    if !people.isEmpty { PeopleRow(people: people, open: openPerson) }
                    if !extras.info.isEmpty { InfoSection(lines: extras.info).padding(.top, 20) }
                }
            }
            .padding(.horizontal, 80).padding(.top, 380).padding(.bottom, 80)
        }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 250 } action: { _, now in scrolled = now }
        .background(alignment: .top) {
            RemoteImage(path: item.backdropPath, size: .backdrop)
                .frame(height: 1080).clipped()
                .overlay(LinearGradient(colors: [.clear, .black.opacity(0.6), .black], startPoint: .top, endPoint: .bottom))
                .overlay(Color.black.opacity(scrolled ? 0.6 : 0))
                .animation(.easeInOut(duration: 0.3), value: scrolled)
                .ignoresSafeArea()
        }
        .background(Color.black.ignoresSafeArea())
        .task(id: env.progressVersion) { await load() }
        .task(id: season) { await loadSeason() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let logo = extras?.logoPath {
                LogoImage(path: logo, title: item.title)
            } else {
                TitleText(title: item.title).opacity(loading && extras == nil ? 0 : 1)
            }
            HStack(spacing: 16) {
                Text(meta).foregroundStyle(.secondary)
                if let rated = extras?.certification { RatingBadge(text: rated) }
            }
            Text(item.overview).lineLimit(4).frame(maxWidth: 1300, alignment: .leading)
        }
    }

    private var extras: TitleExtras? { movie?.extras ?? show?.extras }

    /// Cast first, then directors / creators who aren't already in the cast.
    private var people: [Person] {
        guard let extras else { return [] }
        let castIDs = Set(extras.cast.map(\.id))
        return extras.cast + extras.crew.filter { !castIDs.contains($0.id) }
    }

    private var meta: String {
        var parts: [String] = []
        if let y = item.year { parts.append(String(y)) }
        let rating = movie?.rating ?? show?.rating ?? 0
        if rating > 0 { parts.append(String(format: "★ %.1f", rating)) }
        if let r = movie?.runtimeMinutes { parts.append("\(r / 60)h \(r % 60)m") }
        if let s = show { let n = s.seasons.filter { $0.number > 0 }.count; parts.append(n == 1 ? "1 season" : "\(n) seasons") }
        parts += (movie?.genres ?? show?.genres ?? []).prefix(3)
        return parts.joined(separator: " · ")
    }

    private var buttons: some View {
        HStack(spacing: 30) {
            if let primary {
                Button { play(primary) } label: { Label(primary.buttonTitle, systemImage: "play.fill") }
                    .focused($playFocused)
                if primary.showsPlayFromStart {
                    Button { Task { if let r = await env.playRequest(for: item, fromStart: true) { play(r) } } } label: {
                        Label("Play from start", systemImage: "backward.end.fill")
                    }
                }
                if env.rdSignedIn || env.testStreamActive {
                    Button { env.choosingSource = primary } label: { Label("Choose Source", systemImage: "list.bullet") }
                }
            } else if loading {
                ProgressView()
            } else {
                Text("Not available").foregroundStyle(.secondary)
            }
            if env.traktSignedIn {
                Button { Task { await env.toggleMyList(item) } } label: {
                    Label("My List", systemImage: env.isOnMyList(item) ? "checkmark" : "plus")
                }
                if let m = movie, let imdb = m.imdbID {
                    Button { Task { await env.markWatched(.movie(tmdb: item.id, imdb: imdb), title: item.title) } } label: {
                        Label("Mark Watched", systemImage: "eye")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tvFocusSection()   // Up from any poster or cast photo lands on Play, even when it's far to the right
    }

    private func seasons(_ show: ShowDetails) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 20) {
                ForEach(show.seasons, id: \.number) { s in
                    Button(s.number == 0 ? "Specials" : "Season \(s.number)") { season = s.number }
                        .buttonStyle(.bordered)
                        .tint(s.number == season ? .white : nil)
                }
            }
            .padding(.vertical, 20)
        }
        .scrollClipDisabled()
    }

    private func load() async {
        loading = true
        defer { loading = false }
        switch item.kind {
        case .movie: movie = try? await env.tmdb.movie(item.id)
        case .show:
            show = try? await env.tmdb.show(item.id)
            if let imdb = show?.imdbID, env.traktSignedIn {
                watched = try? await env.trakt.showProgress(imdbID: imdb)
                if let next = watched?.next, season == 1 { season = next.season }
            }
            await loadSeason()
        }
        primary = await env.playRequest(for: item)
        if !ready {
            ready = true
            try? await Task.sleep(for: .milliseconds(50))
            if primary != nil { playFocused = true }
        }
    }

    private func loadSeason() async {
        guard let show else { return }
        episodes = (try? await env.tmdb.season(show: item.id, number: season)) ?? []
        guard env.traktSignedIn, let imdb = show.imdbID else { return }
        var map: [Int: Double] = [:]
        for e in episodes {
            if let p = try? await env.trakt.progress(for: .episode(showTmdb: item.id, showImdb: imdb, season: e.season, episode: e.number)) { map[e.number] = p }
        }
        episodeProgress = map
    }

    private func playEpisode(_ e: Episode) {
        guard let show, let imdb = show.imdbID else { env.showToast("Not available"); return }
        let model = PlayButtonModel.make(progress: episodeProgress[e.number], runtimeMinutes: e.runtimeMinutes ?? show.episodeRuntimeMinutes,
                                         episode: EpisodeKey(season: e.season, episode: e.number))
        play(PlayRequest(media: .episode(showTmdb: item.id, showImdb: imdb, season: e.season, episode: e.number),
                         resumeProgress: model.resumeProgress, runtimeMinutes: e.runtimeMinutes ?? show.episodeRuntimeMinutes,
                         title: "\(item.title) S\(e.season) E\(e.number)", backdropPath: item.backdropPath))
    }
}

struct EpisodeList: View {
    let episodes: [Episode]
    let watched: ShowWatchedProgress?
    let progress: [Int: Double]
    let play: (Episode) -> Void

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 24) {
            ForEach(episodes) { e in
                Button { play(e) } label: {
                    HStack(alignment: .top, spacing: 30) {
                        RemoteImage(path: e.stillPath, size: .medium)
                            .frame(width: 320, height: 180).clipShape(.rect(cornerRadius: 12))
                            .overlay(alignment: .bottom) {
                                if let p = progress[e.number], (2..<80).contains(p) {
                                    GeometryReader { g in
                                        Capsule().fill(.white.opacity(0.3)).overlay(alignment: .leading) {
                                            Capsule().fill(.white).frame(width: g.size.width * p / 100)
                                        }
                                    }
                                    .frame(height: 6).padding(10)
                                }
                            }
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("E\(e.number) · \(e.title)").font(.headline)
                                if watched?.completed.contains(EpisodeKey(season: e.season, episode: e.number)) == true {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                }
                            }
                            Text(e.overview).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(16)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
