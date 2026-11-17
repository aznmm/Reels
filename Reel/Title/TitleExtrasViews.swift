import SwiftUI
import ReelCore

extension View {
    /// Title pages and person pages, in any NavigationStack: related titles and cast open further pages.
    func titleDestinations(_ path: Binding<NavigationPath>, play: @escaping (PlayRequest) -> Void) -> some View {
        navigationDestination(for: CatalogItem.self) { item in
            TitleScreen(item: item, play: play, open: { path.wrappedValue.append($0) }, openPerson: { path.wrappedValue.append($0) })
        }
        .navigationDestination(for: Person.self) { person in
            PersonScreen(person: person, play: play, open: { path.wrappedValue.append($0) })
        }
    }
}

/// The title's logo art (Apple TV style); the plain title when there is none or it fails.
struct LogoImage: View {
    let path: String
    let title: String
    var body: some View {
        AsyncImage(url: TMDbClient.imageURL(path, size: .logo)) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else if phase.error != nil {
                TitleText(title: title)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: isPhoneUI ? 280 : 640, maxHeight: isPhoneUI ? 100 : 200, alignment: .bottomLeading)
        .frame(height: isPhoneUI ? 100 : 200, alignment: .bottomLeading)
        .accessibilityLabel(title)
    }
}

struct TitleText: View {
    let title: String
    var body: some View { Text(title).font(.system(size: isPhoneUI ? 34 : 64, weight: .bold)).lineLimit(2) }
}

/// The small outlined rating badge (PG-13, TV-MA).
struct RatingBadge: View {
    let text: String
    var body: some View {
        Text(text).font(.caption.bold())
            .padding(.horizontal, 10).padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary, lineWidth: 2))
            .foregroundStyle(.secondary)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View { Text(text).font(.title3.bold()) }
}

/// "More Like This": posters, same card and long-press menu as everywhere else.
struct RelatedRow: View {
    let items: [CatalogItem]
    let open: (CatalogItem) -> Void
    let play: (PlayRequest) -> Void
    @FocusState private var focused: AnyHashable?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(text: "More Like This")
            ScrollView(.horizontal) {
                LazyHStack(spacing: isPhoneUI ? 10 : 40) {
                    ForEach(items) { PosterCard(item: $0, open: open, play: play).focused($focused, equals: AnyHashable($0.id)) }
                }
                .padding(.vertical, isPhoneUI ? 8 : 30)
            }
            .scrollClipDisabled()
        }
        .tvFocusSection()
        .startsAtFirstCard(items.first.map { AnyHashable($0.id) }, focus: $focused)
    }
}

/// "Cast & Crew": round photos with name and role; select opens the person's page.
struct PeopleRow: View {
    let people: [Person]
    let open: (Person) -> Void
    @FocusState private var focused: AnyHashable?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(text: "Cast & Crew")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: isPhoneUI ? 14 : 36) {
                    ForEach(people) { p in
                        Button { open(p) } label: { PersonCircle(person: p, size: isPhoneUI ? 84 : 180) }
                            .buttonStyle(LiftStyle())
                            .accessibilityLabel("\(p.name), \(p.role)")
                            .focused($focused, equals: AnyHashable(p.id))
                    }
                }
                .padding(.vertical, isPhoneUI ? 8 : 30)
            }
            .scrollClipDisabled()
        }
        .tvFocusSection()
        .startsAtFirstCard(people.first.map { AnyHashable($0.id) }, focus: $focused)
    }
}

struct PersonCircle: View {
    let person: Person
    let size: CGFloat
    var showsText = true
    var body: some View {
        VStack(spacing: isPhoneUI ? 8 : 14) {
            Group {
                if let path = person.profilePath {
                    RemoteImage(path: path, size: .profile)
                } else {
                    Text(initials).font(.system(size: size * 0.3, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.white.opacity(0.1))
                }
            }
            .frame(width: size, height: size).clipShape(Circle())
            if showsText {
                VStack(spacing: 4) {
                    Text(person.name).font(.caption).lineLimit(1)
                    Text(person.role).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(width: size + 20)
            }
        }
    }
    private var initials: String { person.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined() }
}

/// Grows a little and brightens when focused, like Apple's round cast buttons.
struct LiftStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Lift(configuration: configuration) }
    private struct Lift: View {
        @Environment(\.isFocused) private var focused
        let configuration: Configuration
        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 1.02 : focused ? 1.12 : 1)
                .shadow(color: .black.opacity(focused ? 0.5 : 0), radius: 18, y: 10)
                .brightness(focused ? 0.06 : 0)
                .animation(.easeOut(duration: 0.18), value: focused)
        }
    }
}

/// "Information": label / value pairs in columns. Focusable so the remote can scroll down to it.
struct InfoSection: View {
    let lines: [InfoLine]
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: isPhoneUI ? 14 : 24) {
            SectionTitle(text: "Information")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: isPhoneUI ? 16 : 40, alignment: .topLeading), count: isPhoneUI ? 2 : 4),
                      alignment: .leading, spacing: isPhoneUI ? 16 : 30) {
                ForEach(lines, id: \.label) { line in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(line.label).font(.caption.bold()).foregroundStyle(.secondary)
                        Text(line.value).font(.callout).lineLimit(3)
                    }
                }
            }
        }
        .padding(isPhoneUI ? 0 : 30)
        .background(RoundedRectangle(cornerRadius: 20).fill(.white.opacity(focused ? 0.08 : 0)))
        .padding(.horizontal, isPhoneUI ? 0 : -30)
        .focusable(!isPhoneUI)
        .focused($focused)
        .animation(.easeOut(duration: 0.18), value: focused)
        .accessibilityLabel("Information")
    }
}

/// A person's page: photo, name, and the movies and shows they're best known for.
struct PersonScreen: View {
    @Environment(AppEnvironment.self) private var env
    let person: Person
    let play: (PlayRequest) -> Void
    let open: (CatalogItem) -> Void
    @State private var items: [CatalogItem] = []
    @State private var loading = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: isPhoneUI ? 20 : 40) {
                HStack(spacing: isPhoneUI ? 16 : 40) {
                    PersonCircle(person: person, size: isPhoneUI ? 100 : 220, showsText: false)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(person.name).font(.system(size: isPhoneUI ? 28 : 56, weight: .bold))
                        Text("Known for").foregroundStyle(.secondary)
                    }
                }
                if loading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if items.isEmpty {
                    Text("Couldn't load their movies and shows.").foregroundStyle(.secondary)
                }
                LazyVGrid(columns: SearchScreen.columns, alignment: .leading, spacing: SearchScreen.gap) {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: SearchScreen.gap / 5) {
                            PosterCard(item: item, open: open, play: play)
                            Text(item.title).font(.caption).lineLimit(1)
                            Text(item.year.map(String.init) ?? " ").font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(width: PosterCard.width)
                    }
                }
            }
            .padding(.horizontal, isPhoneUI ? 16 : 80).padding(.vertical, isPhoneUI ? 16 : 60)
        }
        .background(Color.black.ignoresSafeArea())
        .task {
            items = (try? await env.tmdb.personCredits(person.id)) ?? []
            loading = false
        }
    }
}
