#if os(iOS)
import SwiftUI
import ReelCore

/// iPhone tabs, in the TV app's order (Kodi carry-over L1): Home, Movies, TV Shows, Search, Settings.
struct PhoneRoot: View {
    @Environment(AppEnvironment.self) private var env
    var body: some View {
        @Bindable var env = env
        TabView(selection: $env.selectedTab) {
            Tab("Home", systemImage: "house", value: AppTab.home) { PhoneRowsScreen(title: "Home", banner: Rows.homeBanner, rows: Rows.home) }
            Tab("Movies", systemImage: "film", value: AppTab.movies) { PhoneRowsScreen(title: "Movies", banner: Rows.moviesBanner, rows: Rows.movies) }
            Tab("TV Shows", systemImage: "tv", value: AppTab.tv) { PhoneRowsScreen(title: "TV Shows", banner: Rows.tvBanner, rows: Rows.tv) }
            Tab("Search", systemImage: "magnifyingglass", value: AppTab.search, role: .search) { SearchScreen() }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) { SettingsScreen() }
        }
        .tint(.white)
    }
}

/// Home / Movies / TV Shows on iPhone, like the Apple TV app: a swipeable banner, then rows that scroll sideways.
struct PhoneRowsScreen: View {
    @Environment(AppEnvironment.self) private var env
    let title: String
    let banner: RowSpec
    let rows: [RowSpec]
    @State private var featured: [CatalogItem] = []
    @State private var content: [String: RowContent] = [:]
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 26) {
                    if env.missingKeys.contains("TMDb") {
                        Text("Add your TMDb key to Config/Secrets.xcconfig and rebuild.").foregroundStyle(.secondary).padding(.horizontal, 16)
                    }
                    PhoneFeatured(items: featured, open: open)
                    if env.accountsChecked && !env.traktSignedIn && rows.contains(where: \.isPersonal) {
                        Button { env.selectedTab = .settings } label: {
                            Label("Sign in to Trakt for Continue Watching, Recommended and My List", systemImage: "person.crop.circle.badge.plus")
                                .font(.subheadline)
                        }
                        .buttonStyle(.bordered)
                        .padding(.horizontal, 16)
                    }
                    ForEach(rows.filter(isVisible)) { spec in
                        PhoneRowView(spec: spec, content: content[spec.id], open: open, play: { env.playing = $0 })
                    }
                }
                .padding(.bottom, 24)
            }
            .navigationTitle(title)
            .toolbarTitleDisplayMode(.inlineLarge)
            .refreshable { await loadAll() }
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
        async let b: Void = loadBanner()
        async let all: Void = load(rows)
        _ = await (b, all)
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

/// The banner: one wide backdrop per page with the title; tap opens the title page.
private struct PhoneFeatured: View {
    let items: [CatalogItem]
    let open: (CatalogItem) -> Void
    @State private var width: CGFloat = 402
    var body: some View {
        if items.isEmpty {
            RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.06)).aspectRatio(16 / 9, contentMode: .fit).padding(.horizontal, 16)
        } else {
            TabView {
                ForEach(items) { item in
                    Button { open(item) } label: {
                        // A 16:9 box the backdrop fills (and is cropped to), so it never spills past the card.
                        Color.clear.aspectRatio(16 / 9, contentMode: .fit)
                            .overlay { RemoteImage(path: item.backdropPath, size: .medium).scaledToFill() }
                            .overlay(alignment: .bottomLeading) {
                                Text(item.title).font(.title2.bold()).lineLimit(2)
                                    .padding(.horizontal, 16).padding(.top, 40).padding(.bottom, 14)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
                            }
                            .clipShape(.rect(cornerRadius: 14))
                            .padding(.horizontal, 16)
                            .frame(maxHeight: .infinity, alignment: .top)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                }
            }
            // Dots sit under the card, not over the title.
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .never))
            .frame(height: (width - 32) * 9 / 16 + 34)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        }
    }
}

private struct PhoneRowView: View {
    let spec: RowSpec
    let content: RowContent?
    let open: (CatalogItem) -> Void
    let play: (PlayRequest) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(spec.title).font(.title3.bold()).padding(.horizontal, 16)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 10) {
                    switch content {
                    case let .posters(items)?:
                        ForEach(items) { PosterCard(item: $0, open: open, play: play) }
                    case let .continuing(cards)?:
                        ForEach(cards) { PhoneContinueCard(card: $0, open: open, play: play) }
                    case nil:
                        ForEach(0..<4, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.06)).frame(width: PosterCard.width, height: PosterCard.width * 1.5)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
        }
    }
}

/// Continue Watching: a 16:9 still, then the title, the episode line and how far in you are. Tap plays straight away.
private struct PhoneContinueCard: View {
    @Environment(AppEnvironment.self) private var env
    let card: ContinueCard
    let open: (CatalogItem) -> Void
    let play: (PlayRequest) -> Void

    var body: some View {
        Button { play(env.playRequest(for: card)) } label: {
            VStack(alignment: .leading, spacing: 6) {
                RemoteImage(path: card.item.backdropPath ?? card.item.posterPath, size: .medium)
                    .frame(width: 250, height: 140.6)
                    .overlay(alignment: .bottom) {
                        if let p = card.entry.progress {
                            ProgressView(value: min(max(p, 0), 100), total: 100).tint(.white).padding(10)
                        }
                    }
                    .overlay { Image(systemName: "play.fill").font(.title2).shadow(radius: 6) }
                    .clipShape(.rect(cornerRadius: 10))
                Text(card.item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(card.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 250, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(card.item.title), \(card.subtitle)")
        .catalogMenu(card.item, media: card.entry.media, open: open, play: play, playRequest: { env.playRequest(for: card) })
    }
}
#endif
