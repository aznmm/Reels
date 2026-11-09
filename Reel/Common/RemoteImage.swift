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

/// Poster card with the long-press menu (Kodi carry-over M2): Play, My List, Mark as Watched, Information.
struct PosterCard: View {
    @Environment(AppEnvironment.self) private var env
    let item: CatalogItem
    let open: (CatalogItem) -> Void
    let play: (PlayRequest) -> Void

    var body: some View {
        Button { open(item) } label: {
            RemoteImage(path: item.posterPath, size: .poster)
                .frame(width: 250, height: 375)
                .overlay(alignment: .bottomLeading) {
                    if item.posterPath == nil {
                        Text(item.title).font(.callout).padding(12)
                    }
                }
        }
        .buttonStyle(.card)
        .contextMenu {
            Button("Play", systemImage: "play.fill") {
                Task { if let r = await env.playRequest(for: item) { play(r) } }
            }
            Button(env.isOnMyList(item) ? "Remove from My List" : "Add to My List",
                   systemImage: env.isOnMyList(item) ? "minus" : "plus") {
                Task { await env.toggleMyList(item) }
            }
            if item.kind == .movie {
                Button("Mark as Watched", systemImage: "checkmark") {
                    Task {
                        if let m = try? await env.tmdb.movie(item.id), let imdb = m.imdbID {
                            await env.markWatched(.movie(tmdb: item.id, imdb: imdb), title: item.title)
                        }
                    }
                }
            }
            Button("Information", systemImage: "info.circle") { open(item) }
        }
    }
}
