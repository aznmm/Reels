#if os(tvOS)
import SwiftUI
import ReelCore

/// Home, Movies and TV Shows: a featured banner (L8) above rows of posters (L2, L6, L7). Empty rows are hidden.
struct RowsScreen: View {
    @Environment(AppEnvironment.self) private var env
    let banner: RowSpec
    let rows: [RowSpec]
    @State private var featured: [CatalogItem] = []
    @State private var content: [String: RowContent] = [:]
    @State private var path = NavigationPath()
    @State private var rowFocus = RowFocusTracker()

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 56) {
                    if env.missingKeys.contains("TMDb") {
                        Text("Add your TMDb key to Config/Secrets.xcconfig and rebuild.").foregroundStyle(.secondary).padding(80)
                    }
                    FeaturedRow(items: featured, open: open, play: { env.playing = $0 })
                    if env.accountsChecked && !env.traktSignedIn && rows.contains(where: \.isPersonal) {
                        Button { env.selectedTab = .settings } label: {
                            Label("Sign in to Trakt to see Continue Watching, Recommended and My List", systemImage: "person.crop.circle.badge.plus")
                                .padding(.horizontal, 20)
                        }
                        .padding(.horizontal, 80)
                    }
                    // Row 0 is the banner; Down into any row lands on its first card.
                    ForEach(Array(rows.filter(isVisible).enumerated()), id: \.element.id) { i, spec in
                        RowView(spec: spec, row: i + 1, content: content[spec.id], open: open, play: { env.playing = $0 })
                    }
                }
                .padding(.bottom, 80)
                .environment(rowFocus)
            }
            .scrollClipDisabled()
            .titleDestinations($path, play: { env.playing = $0 })
        }
        .task { await loadAll() }
        .onChange(of: env.traktSignedIn) { Task { await load(rows.filter(\.isPersonal)) } }
        .onChange(of: env.progressVersion) { Task { await load(rows.filter(\.isPersonal)) } }
        .onChange(of: env.myListVersion) { Task { await load(rows.filter { $0.source == .myList }) } }
    }

    private func open(_ item: CatalogItem) { path.append(item) }

    /// Loading rows show placeholders; loaded empty rows and personal rows while signed out are hidden.
    private func isVisible(_ spec: RowSpec) -> Bool {
        if spec.isPersonal && !env.traktSignedIn { return false }
        guard let c = content[spec.id] else { return true }
        return !c.isEmpty
    }

    private func loadAll() async {
        async let banner: Void = loadBanner()
        async let all: Void = load(rows)
        _ = await (banner, all)
    }

    private func loadBanner() async {
        if case let .posters(items) = await env.loadRow(banner) {
            featured = Array(items.filter { $0.backdropPath != nil }.prefix(10))
        }
    }

    private func load(_ specs: [RowSpec]) async {
        let env = env
        await withTaskGroup(of: (String, RowContent).self) { group in
            for spec in specs { group.addTask { (spec.id, await env.loadRow(spec)) } }
            for await (id, c) in group { content[id] = c }
        }
    }
}

/// L8: wide backdrop cards with the title and overview.
private struct FeaturedRow: View {
    let items: [CatalogItem]
    let open: (CatalogItem) -> Void
    let play: (PlayRequest) -> Void
    @FocusState private var focused: AnyHashable?

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 48) {
                if items.isEmpty {
                    ForEach(0..<2, id: \.self) { _ in Placeholder(width: 1280, height: 560) }
                }
                ForEach(items) { item in
                    Button { open(item) } label: {
                        RemoteImage(path: item.backdropPath, size: .backdrop)
                            .frame(width: 1280, height: 560)
                            .overlay(alignment: .bottomLeading) {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(item.title).font(.title2.bold()).lineLimit(1)
                                    Text([item.year.map(String.init), item.kind == .movie ? "Movie" : "TV Show"].compactMap { $0 }.joined(separator: " · "))
                                        .font(.callout).foregroundStyle(.secondary)
                                    Text(item.overview).font(.callout).lineLimit(2).frame(maxWidth: 900, alignment: .leading)
                                }
                                .padding(40)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                            }
                    }
                    .buttonStyle(.card)
                    .accessibilityLabel(item.title)
                    .catalogMenu(item, open: open, play: play)
                    .focused($focused, equals: AnyHashable(item.id))
                }
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 40)
        }
        .scrollClipDisabled()
        .tvFocusSection()
        .startsAtFirstCard(items.first.map { AnyHashable($0.id) }, focus: $focused, row: 0)
    }
}

private struct RowView: View {
    let spec: RowSpec
    let row: Int
    let content: RowContent?
    let open: (CatalogItem) -> Void
    let play: (PlayRequest) -> Void
    @Environment(AppEnvironment.self) private var env
    @FocusState private var focused: AnyHashable?
    private var isRecommended: Bool { if case .recommended = spec.source { true } else { false } }
    // L5: Recommended drops a title the moment it's added to My List.
    private func shown(_ items: [CatalogItem]) -> [CatalogItem] { isRecommended ? items.filter { !env.isOnMyList($0) } : items }
    private var firstID: AnyHashable? {
        switch content {
        case nil: nil
        case let .posters(items): shown(items).first.map { AnyHashable($0.id) }
        case let .continuing(cards): cards.first.map { AnyHashable($0.id) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(spec.title).font(.title3.bold()).padding(.horizontal, 80)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 40) {
                    switch content {
                    case nil:
                        let continuing = spec.source == .continueTV || spec.source == .continueMovies
                        ForEach(0..<7, id: \.self) { _ in
                            continuing ? Placeholder(width: 480, height: 270) : Placeholder(width: 250, height: 375)
                        }
                    case let .posters(items):
                        ForEach(shown(items)) { PosterCard(item: $0, open: open, play: play).focused($focused, equals: AnyHashable($0.id)) }
                    case let .continuing(cards):
                        ForEach(cards) { card in ContinueCardView(card: card, open: open, play: play).focused($focused, equals: AnyHashable(card.id)) }
                    }
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 30)
            }
            .scrollClipDisabled()
        }
        .tvFocusSection()
        .startsAtFirstCard(firstID, focus: $focused, row: row)
    }
}

/// Continue Watching: a backdrop card with a progress bar; select plays straight away (resume or next episode).
private struct ContinueCardView: View {
    @Environment(AppEnvironment.self) private var env
    let card: ContinueCard
    let open: (CatalogItem) -> Void
    let play: (PlayRequest) -> Void

    var body: some View {
        Button { play(env.playRequest(for: card)) } label: {
            RemoteImage(path: card.item.backdropPath ?? card.item.posterPath, size: .medium)
                .frame(width: 480, height: 270)
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(card.item.title).font(.headline).lineLimit(1)
                        Text(card.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        if let p = card.entry.progress {
                            ProgressView(value: min(max(p, 0), 100), total: 100).tint(.white)
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                }
        }
        .buttonStyle(.card)
        .accessibilityLabel("\(card.item.title), \(card.subtitle)")
        .catalogMenu(card.item, media: card.entry.media, open: open, play: play, playRequest: { env.playRequest(for: card) })
    }
}

private struct Placeholder: View {
    let width: CGFloat, height: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.06)).frame(width: width, height: height)
    }
}
#endif
