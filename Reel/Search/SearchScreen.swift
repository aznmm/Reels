import SwiftUI
import ReelCore

struct SearchScreen: View {
    @Environment(AppEnvironment.self) private var env
    @State private var query = ""
    @State private var results: [CatalogItem] = []
    @State private var message: String?
    @State private var path = NavigationPath()

    #if os(iOS)
    static let columns = [GridItem(.adaptive(minimum: PosterCard.width), spacing: 10, alignment: .top)]
    static let gap: CGFloat = 20, margin: CGFloat = 16
    #else
    static let columns = Array(repeating: GridItem(.fixed(250), spacing: 48), count: 6)
    static let gap: CGFloat = 60, margin: CGFloat = 60
    #endif

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                if env.missingKeys.contains("TMDb") {
                    Text("Add your TMDb key to Config/Secrets.xcconfig and rebuild.").foregroundStyle(.secondary).padding(Self.margin)
                } else if let message {
                    Text(message).foregroundStyle(.secondary).padding(Self.margin)
                }
                LazyVGrid(columns: Self.columns, spacing: Self.gap) {
                    ForEach(results) { item in
                        VStack(alignment: .leading, spacing: Self.gap / 5) {
                            PosterCard(item: item, open: { path.append($0) }, play: { env.playing = $0 })
                            Text(item.title).font(.caption).lineLimit(1)
                            Text(item.year.map(String.init) ?? " ").font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(width: PosterCard.width)
                    }
                }
                .padding(.horizontal, Self.margin)
            }
            .searchable(text: $query, prompt: "Movies and shows")
            .titleDestinations($path, play: { env.playing = $0 })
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
    }
}
