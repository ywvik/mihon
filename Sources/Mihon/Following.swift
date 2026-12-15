import SwiftUI

struct FollowedSeries: Codable, Identifiable {
    var manga: OnlineManga
    let source: String
    var chapters: [OnlineChapter]
    var pending = Set<String>()
    var notes = ""
    var categories = Set<String>()
    var autoDownload = false
    var id: String { manga.seriesKey }

    mutating func refresh(_ items: [OnlineChapter]) -> [OnlineChapter] {
        let previous = Set(chapters.map(\.url))
        let added = items.filter { !previous.contains($0.url) }
        pending.formIntersection(items.map(\.url))
        pending.formUnion(added.map(\.url))
        chapters = items
        return added
    }
}

extension Library {
    var following: [FollowedSeries] {
        (subscriptions ?? [:]).values.sorted { $0.manga.title.localizedStandardCompare($1.manga.title) == .orderedAscending }
    }

    var updateCount: Int { subscriptions?.values.reduce(0) { $0 + $1.pending.count } ?? 0 }

    mutating func follow(_ series: FollowedSeries) {
        if subscriptions == nil { subscriptions = [:] }
        subscriptions?[series.id] = series
    }

    mutating func toggleChapterBookmark(_ origin: URL) {
        var stars = starredChapters ?? []
        if !stars.insert(origin).inserted { stars.remove(origin) }
        starredChapters = stars
    }

    mutating func mark(_ origins: Set<URL>, read: Bool) {
        var completed = onlineRead ?? []
        if read { completed.formUnion(origins) } else { completed.subtract(origins) }
        onlineRead = completed
        for index in chapters.indices {
            guard let origin = chapters[index].origin, origins.contains(origin) else { continue }
            chapters[index].completed = read
            if !read { chapters[index].page = 0; chapters[index].opened = nil }
        }
    }
}

extension LibraryModel {
    var matchingSeries: [FollowedSeries] {
        guard selectedSeries == nil, !downloadedOnly || shelf == .updates else { return [] }
        return library.following.filter { item in
            switch shelf {
            case .library: break
            case .updates: guard !item.pending.isEmpty else { return false }
            case .category(let name): guard item.categories.contains(name) else { return false }
            default: return false
            }
            return query.isEmpty || [item.manga.title, item.manga.author ?? "", item.source, item.notes]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    var canCheck: Bool {
        !importing && !extensions.busy && (!library.folders.isEmpty || library.subscriptions?.isEmpty == false)
    }

    func checkUpdates(only seriesID: String? = nil, automatic: Bool = false) {
        if seriesID == nil { add(library.folders, refresh: true) }
        let entries = library.following.filter { seriesID == nil || $0.id == seriesID }
        guard !entries.isEmpty, !extensions.busy else { return }
        if seriesID == nil { library.lastCheck = Date() }
        extensions.run("Checking for new chapters…") {
            defer { self.status = nil }
            do {
                let client = try await self.extensions.connect()
                var failures = [String]()
                for entry in entries {
                    try Task.checkCancellation()
                    self.status = "Checking \(entry.manga.title)…"
                    do {
                        var manga = entry.manga
                        if manga.id < 0 {
                            guard let source = self.extensions.sources.first(where: { $0.id == manga.sourceId }) else {
                                throw ReadingError("Install the matching source, or use Change Source.")
                            }
                            manga = try await client.resolve(manga, in: source)
                        }
                        let chapters = try await client.refresh(manga)
                        try Task.checkCancellation()
                        self.updateSeries(manga, chapters: chapters)
                    } catch {
                        try Task.checkCancellation()
                        failures.append("\(entry.manga.title) (\(entry.source)) — \(error.localizedDescription)")
                    }
                }
                if !failures.isEmpty { throw ReadingError(failures.joined(separator: "\n")) }
            } catch {
                guard !Task.isCancelled && !automatic else { return }
                if seriesID != nil { self.extensions.error = error.localizedDescription }
                else { self.error = error.localizedDescription }
            }
        }
    }

    func updateSeries(_ manga: OnlineManga, chapters: [OnlineChapter]) {
        guard var entry = library.subscriptions?[manga.seriesKey] else { return }
        entry.manga = manga
        let additions = entry.refresh(chapters)
        library.follow(entry)
        if extensions.title?.seriesKey == entry.id { extensions.chapters = chapters }
        if entry.autoDownload { enqueue(manga, chapters: additions.reversed()) }
    }
}

struct FollowingView: View {
    @Bindable var model: LibraryModel
    let entries: [FollowedSeries]

    @AppStorage("listStyle") private var listStyle = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(model.shelf == .updates ? "New Chapters" : "Following").font(.title2.bold())
            MangaGrid(list: listStyle) {
                ForEach(entries) { entry in
                    let subtitle = entry.source == entry.manga.title ? entry.manga.author ?? "" : entry.source
                    let count = entry.chapters.count
                    MangaEntry(list: listStyle, cover: MangaCover(model: model, manga: entry.manga),
                               title: entry.manga.title, subtitle: subtitle,
                               caption: count == 1 ? "1 chapter" : "\(count) chapters",
                               open: { model.seriesDetail = entry }) {
                        if !entry.pending.isEmpty {
                            Text("\(entry.pending.count) new").font(.caption.bold())
                                .foregroundStyle(.white).padding(7)
                                .background(Color.accentColor, in: Capsule())
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
    }
}

struct SeriesDetail: View {
    @Bindable var model: LibraryModel
    let entry: FollowedSeries
    @State private var category = ""
    @State private var tracking = false
    @State private var searching = false
    @State private var showingWebsite = false
    @State private var showOptions = false
    @AppStorage(ContentFilter.key) private var contentFilter = ContentFilter.initial
    @State private var confirming = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let current = model.library.subscriptions?[entry.id] ?? entry
        VStack(spacing: 0) {
            if current.manga.id < 0 {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                    Text("Refresh to reconnect this Android series, or choose Change Source in Library Options.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.quaternary.opacity(0.4))
                Divider()
            }
            ChapterList(
                model: model,
                manga: current.manga,
                chapters: current.chapters,
                sourceName: entry.source == entry.manga.title ? "" : entry.source,
                onDone: { dismiss() },
                onRefresh: { model.checkUpdates(only: entry.id) },
                onOpenWeb: current.manga.webURL != nil ? { showingWebsite = true } : nil,
                onFollow: { showOptions = true },
                onTracking: current.manga.id >= 0 ? {
                    model.extensions.run("Starting tracking…") {
                        _ = try await model.extensions.connect()
                        tracking = true
                    }
                } : nil
            )
        }
        .frame(width: 700, height: 580)
        .sheet(isPresented: $showOptions) { libraryOptions(current) }
        .sheet(isPresented: $showingWebsite) {
            if let url = current.manga.webURL { SourceWebsite(url: url) }
        }
        .sheet(isPresented: $tracking) {
            if let api = model.extensions.api { TrackingView(api: api, manga: current.manga) }
        }
        .sheet(isPresented: $searching) {
            if let api = model.extensions.api {
                let sources = model.extensions.sources.filter { contentFilter.allows($0.contentWarning, installed: true) }
                SourceSearch(model: model, api: api, sources: sources, replacing: current)
            }
        }
        .confirmationDialog("Stop following this series?", isPresented: $confirming) {
            Button("Stop Following", role: .destructive) {
                model.library.subscriptions?.removeValue(forKey: entry.id)
                if !model.library.chapters.contains(where: { $0.sourceSeriesKey == entry.id }) {
                    Task { await model.seriesCovers.remove(entry.manga) }
                }
                dismiss()
            }
        } message: { Text("This removes notes and update alerts. Downloaded chapters stay in your library.") }
        .alert("Series", isPresented: Binding(get: { model.extensions.error != nil }, set: { _ in
            model.extensions.error = nil
        })) { Button("OK", role: .cancel) {} } message: { Text(model.extensions.error ?? "") }
        .onDisappear { model.library.subscriptions?[entry.id]?.pending.removeAll() }
    }

    private func libraryOptions(_ current: FollowedSeries) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Library Options").font(.headline)
                Spacer()
                Button("Done") { showOptions = false }.keyboardShortcut(.defaultAction)
            }
            TextField("Personal notes", text: Binding(get: { current.notes }, set: {
                model.library.subscriptions?[entry.id]?.notes = $0
            }), axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.roundedBorder)
            HStack {
                TextField("New category", text: $category).textFieldStyle(.roundedBorder)
                Button("Add") {
                    model.library.subscriptions?[entry.id]?.categories.insert(category.trimmingCharacters(in: .whitespaces))
                    category = ""
                }.disabled(category.trimmingCharacters(in: .whitespaces).isEmpty)
                Menu("Categories (\(current.categories.count))") {
                    ForEach(model.categories, id: \.self) { name in
                        Toggle(name, isOn: Binding(get: { current.categories.contains(name) }, set: { enabled in
                            if enabled { model.library.subscriptions?[entry.id]?.categories.insert(name) }
                            else { model.library.subscriptions?[entry.id]?.categories.remove(name) }
                        }))
                    }
                }.fixedSize().disabled(model.categories.isEmpty)
            }
            Toggle("Download new chapters automatically", isOn: Binding(get: { current.autoDownload }, set: {
                model.library.subscriptions?[entry.id]?.autoDownload = $0
            }))
            Divider()
            HStack {
                Button("Change Source…") {
                    showOptions = false
                    model.extensions.run("Starting extensions…") {
                        _ = try await model.extensions.connect()
                        searching = true
                    }
                }.disabled(model.extensions.busy)
                Spacer()
                Button("Stop Following…", role: .destructive) {
                    showOptions = false
                    confirming = true
                }
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
