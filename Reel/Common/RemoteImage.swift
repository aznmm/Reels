import SwiftUI
import ReelCore

/// TMDb image through the shared URLCache (50 MB memory / 300 MB disk).
struct RemoteImage: View {
    let path: String?
    let size: ImageSize
    var body: some View {
        if let path {
            AsyncImage(url: TMDbClient.imageURL(path, size: size)) { phase in
                if let image = phase.image { image.resizable().scaledToFill() } else { Color.white.opacity(0.06) }
            }
        } else {
            Color.white.opacity(0.06)
        }
    }
}

/// Poster card with the long-press menu (Kodi carry-over M2).
struct PosterCard: View {
    let item: CatalogItem
    let open: (CatalogItem) -> Void
    let play: (PlayRequest) -> Void
    #if os(tvOS)
    static let width: CGFloat = 250, corner: CGFloat = 0
    #else
    static let width: CGFloat = 116, corner: CGFloat = 8
    #endif

    var body: some View {
        Button { open(item) } label: {
            RemoteImage(path: item.posterPath, size: .poster)
                .frame(width: Self.width, height: Self.width * 1.5)
                .clipShape(.rect(cornerRadius: Self.corner))
                .overlay(alignment: .bottomLeading) {
                    if item.posterPath == nil {
                        Text(item.title).font(.callout).padding(12)
                    }
                }
        }
        .tvCardStyle()
        .accessibilityLabel(item.title)
        .catalogMenu(item, open: open, play: play)
    }
}

extension View {
    /// M2: the long-press menu on any title: Play, Add/Remove My List, Mark as Watched, Information. Nothing else.
    func catalogMenu(_ item: CatalogItem, media: MediaRef? = nil, open: @escaping (CatalogItem) -> Void, play: @escaping (PlayRequest) -> Void,
                     playRequest: (() -> PlayRequest)? = nil) -> some View {
        modifier(CatalogMenu(item: item, media: media, open: open, play: play, playRequest: playRequest))
    }
}

private struct CatalogMenu: ViewModifier {
    @Environment(AppEnvironment.self) private var env
    let item: CatalogItem
    /// Set for a Continue Watching card: the exact episode or movie to mark.
    let media: MediaRef?
    let open: (CatalogItem) -> Void
    let play: (PlayRequest) -> Void
    let playRequest: (() -> PlayRequest)?

    func body(content: Content) -> some View {
        content.contextMenu {
            Button("Play", systemImage: "play.fill") {
                if let playRequest { play(playRequest()); return }
                Task { if let r = await env.playRequest(for: item) { play(r) } }
            }
            Button(env.isOnMyList(item) ? "Remove from My List" : "Add to My List",
                   systemImage: env.isOnMyList(item) ? "minus" : "plus") {
                Task { await env.toggleMyList(item) }
            }
            if media != nil || item.kind == .movie {
                Button("Mark as Watched", systemImage: "checkmark") {
                    Task {
                        if let media { await env.markWatched(media, title: item.title) }
                        else if let m = try? await env.tmdb.movie(item.id), let imdb = m.imdbID {
                            await env.markWatched(.movie(tmdb: item.id, imdb: imdb), title: item.title)
                        }
                    }
                }
            }
            Button("Information", systemImage: "info.circle") { open(item) }
        }
    }
}

/// A row's title, with the streaming service's logo in front when it has one.
struct RowTitle: View {
    let spec: RowSpec
    var body: some View {
        HStack(spacing: isPhoneUI ? 8 : 14) {
            if let icon = spec.icon {
                RemoteImage(path: icon, size: .profile)
                    .frame(width: isPhoneUI ? 24 : 40, height: isPhoneUI ? 24 : 40)
                    .clipShape(.rect(cornerRadius: isPhoneUI ? 6 : 9))
            }
            Text(spec.title).font(.title3.bold())
        }
    }
}
