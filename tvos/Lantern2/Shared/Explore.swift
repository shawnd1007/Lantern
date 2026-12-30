import SwiftUI

extension Color {
    static let ember = Color(red: 1, green: 0.48, blue: 0.21)
    static let charcoal = Color(red: 0.048, green: 0.048, blue: 0.063)
}

#if os(tvOS)
private let posterWidth: CGFloat = 230
private let spacing: CGFloat = 38
private let cardHeight: CGFloat = 125
private let cardWidth: CGFloat = 358
#else
private let posterWidth: CGFloat = 129
private let spacing: CGFloat = 14
private let cardHeight: CGFloat = 82
private let cardWidth: CGFloat = 145
#endif

extension Title: Identifiable {
    var key: String { type + "/" + id }
}

struct Artwork: View {
    let url: String?
    var body: some View {
        GeometryReader { frame in
            AsyncImage(url: url.flatMap(URL.init(string:))) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                LinearGradient(colors: [Color(white: 0.18), Color(white: 0.08)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay { Image(systemName: "film").foregroundStyle(.secondary) }
            }
            .frame(width: frame.size.width, height: frame.size.height).clipped()
        }
    }
}

struct Poster: View {
    let item: Title
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Artwork(url: item.poster)
                .aspectRatio(2/3, contentMode: .fit)
                .overlay(alignment: .bottomLeading) {
                    if item.position > 0, item.duration > 0 {
                        ProgressView(value: min(item.position / item.duration, 1))
                            .tint(.ember).padding(8).background(.black.opacity(0.55))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Text(item.name).font(.subheadline.weight(.medium)).lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
            Text(item.episodeCode ?? item.info).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .contentShape(Rectangle())
    }
}

struct Shelf: View {
    let name: String
    let items: [Title]
    let open: (Title) -> Void
    var more: (() -> Void)? = nil
    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: spacing) {
                HStack {
                    Text(name).font(.title2.bold())
                    Spacer()
                    if let more { Button("See all", action: more).foregroundStyle(Color.ember) }
                }
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: spacing) {
                        ForEach(items, id: \.key) { item in
                            Button { open(item) } label: { Poster(item: item).frame(width: posterWidth) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }
    }
}

struct PosterGrid: View {
    let items: [Title]
    let open: (Title) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: posterWidth * 0.79), spacing: spacing)],
                  alignment: .leading, spacing: spacing * 1.5) {
            ForEach(items, id: \.key) { item in
                Button { open(item) } label: { Poster(item: item) }.buttonStyle(.plain)
            }
        }
    }
}

enum DirectoryKind: String {
    case genres = "Genres"
    case services = "Streaming Services"
}

struct EmberDirectory: View {
    let kind: DirectoryKind
    let profile: String
    let open: (Title) -> Void
    @State private var filter = ""
    @State private var saved = Set<String>()
    @State private var favoritesOnly = false
    @State private var editing = false
    private var storageKey: String { "ember.providers." + profile }
    private var providers: [Service] {
        Service.all.filter { provider in
            provider.builtin && (editing || !favoritesOnly || saved.contains(provider.id)) &&
            (filter.isEmpty || ([provider.name] + provider.aliases).contains { $0.localizedCaseInsensitiveContains(filter) })
        }
    }
    private var genres: [Category] {
        Category.all.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                #if os(tvOS)
                Text(kind.rawValue).font(.largeTitle.bold())
                TextField(kind == .services ? "Find a service" : "Find a genre", text: $filter)
                #endif
                if kind == .services {
                    HStack {
                        if !editing {
                            Button(favoritesOnly ? "All services" : "My Services") { favoritesOnly.toggle() }
                        }
                        Spacer()
                        Button(editing ? "Done" : "Choose my services") { editing.toggle() }
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: cardWidth), spacing: spacing)], spacing: spacing) {
                    if kind == .services {
                        ForEach(providers, id: \.id) { provider in
                            if editing {
                                Button {
                                    if saved.contains(provider.id) { saved.remove(provider.id) }
                                    else { saved.insert(provider.id) }
                                    UserDefaults.standard.set(Array(saved), forKey: storageKey)
                                } label: { serviceTile(provider) }.buttonStyle(.plain)
                            } else {
                                NavigationLink {
                                    CatalogBrowser(provider: provider, genre: nil, open: open)
                                } label: { serviceTile(provider) }.buttonStyle(.plain)
                            }
                        }
                    } else {
                        ForEach(genres, id: \.name) { genre in
                            NavigationLink {
                                CatalogBrowser(provider: nil, genre: genre, open: open)
                            } label: { genreTile(genre) }.buttonStyle(.plain)
                        }
                    }
                }
                if kind == .services ? providers.isEmpty : genres.isEmpty {
                    Text(favoritesOnly && filter.isEmpty ? "Choose your favorite services above." : "No matches")
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .onAppear { saved = Set(UserDefaults.standard.stringArray(forKey: storageKey) ?? []) }
        #if os(iOS)
        .navigationTitle(kind.rawValue)
        .searchable(text: $filter, prompt: kind == .services ? "Find a service" : "Find a genre")
        #endif
    }

    private func serviceTile(_ service: Service) -> some View {
        HStack(spacing: 10) {
            #if os(iOS)
            let side: CGFloat = 39
            #else
            let side: CGFloat = 73
            #endif
            Artwork(url: service.icon > 0 ? "https://images.justwatch.com/icon/\(service.icon)/s100/img" : nil)
                .frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: 10))
            Text(service.name).font(.subheadline.bold()).minimumScaleFactor(0.74).lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, spacing * 0.85).frame(height: cardHeight)
        .background(Color(white: 0.125), in: RoundedRectangle(cornerRadius: 16))
        .overlay(alignment: .topTrailing) {
            if editing || saved.contains(service.id) {
                Image(systemName: saved.contains(service.id) ? "checkmark.circle.fill" : "circle")
                    .font(.caption).foregroundStyle(Color.ember).padding(5)
            }
        }
    }

    private func genreTile(_ genre: Category) -> some View {
        let icons = ["bolt.fill", "mountain.2.fill", "scribble", "person.text.rectangle", "theatermasks.fill",
                     "fingerprint", "video.fill", "theatermask.and.paintbrush.fill", "house.fill", "wand.and.stars",
                     "trophy.fill", "building.columns.fill", "moon.fill", "magnifyingglass", "tv.fill", "heart.fill",
                     "sparkles", "sportscourt.fill", "mic.fill", "eye.fill", "shield.fill", "sunset.fill"]
        let index = Category.all.firstIndex { $0.key == genre.key } ?? 0
        let color = Color(hue: (Double(index) * 0.618 + 0.045).truncatingRemainder(dividingBy: 1),
                          saturation: 0.70, brightness: 0.79)
        return ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [color.opacity(0.9), color.opacity(0.23)], startPoint: .topTrailing, endPoint: .bottomLeading)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: icons.indices.contains(index) ? icons[index] : "film")
                        .font(.system(size: cardHeight * 0.78, weight: .bold))
                        .rotationEffect(.degrees(-15)).opacity(0.21).offset(x: 4, y: -8)
                }
            Text(genre.name).font(.headline).lineLimit(1).minimumScaleFactor(0.78).padding(spacing * 0.9)
        }
        .frame(height: cardHeight)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

private struct CatalogBrowser: View {
    let provider: Service?
    let genre: Category?
    let open: (Title) -> Void
    @State private var term = ""
    @State private var newest = false
    @State private var decade = 0
    @State private var expanded = ""
    @State private var retry = 0
    @State private var movies: EmberPage?
    @State private var series: EmberPage?
    @State private var busy = true
    @State private var loadingPage = false
    @State private var pageFailed = false

    private var title: String { provider?.name ?? genre?.name ?? "" }
    private var showsMovies: Bool { genre?.seriesOnly != true && provider?.only != "series" }
    private var showsTV: Bool { provider?.only != "movie" }
    private var queryKey: String { "\(term)|\(newest)|\(decade)|\(retry)" }
    private var decades: [Int] {
        let year = Calendar.current.component(.year, from: Date())
        return Array(stride(from: year / 10 * 10, through: 1900, by: -10))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing * 1.45) {
                #if os(tvOS)
                Text(title).font(.largeTitle.bold())
                TextField("Search titles in \(title)", text: $term)
                #endif
                HStack {
                    Menu(newest ? "Newest" : "Popular") {
                        Button("Popular") { newest = false }
                        Button("Newest") { newest = true }
                    }
                    Menu(decade == 0 ? "Any decade" : "\(String(decade))s") {
                        Button("Any decade") { decade = 0 }
                        ForEach(decades, id: \.self) { year in
                            Button("\(String(year))s") { decade = year }
                        }
                    }
                    if !expanded.isEmpty { Button("Both") { expanded = "" } }
                }
                #if os(iOS)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                #endif
                if busy {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    if (showsMovies && movies == nil) || (showsTV && series == nil) {
                        Button("Catalog unavailable · Retry") { retry += 1 }
                    }
                    if expanded.isEmpty {
                        row("Movies", page: movies, type: "movie")
                        row("TV Shows", page: series, type: "series")
                        if (!showsMovies || movies?.items.isEmpty == true) && (!showsTV || series?.items.isEmpty == true) {
                            Text("No titles for these filters in your region.").foregroundStyle(.secondary)
                        }
                    } else {
                        let page = expanded == "movie" ? movies : series
                        Text(expanded == "movie" ? "Movies" : "TV Shows").font(.title2.bold())
                        PosterGrid(items: page?.items ?? [], open: open)
                        if let next = page?.next {
                            Button(loadingPage ? "Loading…" : pageFailed ? "Retry" : "Load more") {
                                loadMore(next, type: expanded)
                            }.disabled(loadingPage)
                        }
                    }
                }
            }.padding()
        }
        #if os(iOS)
        .navigationTitle(title)
        .searchable(text: $term, prompt: "Search titles in \(title)")
        #endif
        .task(id: queryKey) {
            busy = true
            pageFailed = false
            if !term.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
            guard !Task.isCancelled else { return }
            async let film = fetch("movie", offset: 0)
            async let tv = fetch("series", offset: 0)
            let pages = await (film, tv)
            guard !Task.isCancelled else { return }
            (movies, series) = pages
            busy = false
        }
    }

    private func row(_ label: String, page: EmberPage?, type: String) -> some View {
        let prefix = term.isEmpty ? (newest ? "Newest " : "Popular ") : ""
        return Shelf(name: prefix + label, items: page?.items ?? [], open: open, more: { expanded = type })
    }

    private func fetch(_ type: String, offset: Int) async -> EmberPage? {
        guard type == "movie" ? showsMovies : showsTV else { return nil }
        let selection = Selection(type: type, services: provider.map { [$0.id] } ?? [],
                                  category: genre, newest: newest, decade: decade, term: term)
        return await selection.fetch(offset, refs: [])
    }

    private func loadMore(_ offset: Int, type: String) {
        loadingPage = true
        let key = queryKey
        Task {
            defer { loadingPage = false }
            let result = await fetch(type, offset: offset)
            guard queryKey == key else { return }
            pageFailed = result == nil
            guard let result else { return }
            let old = (type == "movie" ? movies : series)?.items ?? []
            var seen = Set(old.map(\.key))
            let page = EmberPage(old + result.items.filter { seen.insert($0.key).inserted }, result.next)
            if type == "movie" { movies = page } else { series = page }
        }
    }
}
