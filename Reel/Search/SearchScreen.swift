import SwiftUI
import ReelCore

struct SearchScreen: View {
    @Environment(AppEnvironment.self) private var env
    @State private var query = ""
    @State private var results: [CatalogItem] = []
    @State private var message: String?
    @State private var path = NavigationPath()
    @State private var playing: PlayRequest?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                if env.missingKeys.contains("TMDb") {
                    Text("Add your TMDb key to Config/Secrets.xcconfig and rebuild.").foregroundStyle(.secondary).padding(60)
                } else if let message {
                    Text(message).foregroundStyle(.secondary).padding(60)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(250), spacing: 48), count: 6), spacing: 60) {
                    ForEach(results) { item in
                        VStack(alignment: .leading, spacing: 12) {
                            PosterCard(item: item, open: { path.append($0) }, play: { playing = $0 })
                            Text(item.title).font(.caption).lineLimit(1)
                            Text(item.year.map(String.init) ?? " ").font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(width: 250)
                    }
                }
                .padding(.horizontal, 60)
            }
            .searchable(text: $query, prompt: "Movies and shows")
            .navigationDestination(for: CatalogItem.self) { TitleScreen(item: $0, play: { playing = $0 }) }
        }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2 else { results = []; message = nil; return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            do {
                results = try await env.tmdb.search(q)
                message = results.isEmpty ? "Nothing found for “\(q)”." : nil
            } catch {
                if !Task.isCancelled { message = "Search isn't working right now." }
            }
        }
        .fullScreenCover(item: $playing, onDismiss: { env.progressVersion += 1 }) { PlayFlowView(request: $0) }
    }
}
