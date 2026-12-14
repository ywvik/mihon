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
            if listStyle || model.shelf == .updates {
                LazyVStack(spacing: 0) {
                    ForEach(entries) { entry in
                        Button { model.seriesDetail = entry } label: {
                            HStack(spacing: 12) {
                                OnlineCover(model: model, manga: entry.manga).frame(width: 48)
                                details(entry)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }.padding(.vertical, 8).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Divider()
                    }
                }
            } else {
                MangaGrid {
                    ForEach(entries) { entry in
                        Button { model.seriesDetail = entry } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                OnlineCover(model: model, manga: entry.manga)
                                    .overlay(alignment: .topTrailing) {
                                        if !entry.pending.isEmpty {
                                            Text("\(entry.pending.count) new").font(.caption.bold())
                                                .foregroundStyle(.white).padding(7)
                                                .background(Color.accentColor, in: Capsule()).padding(7)
                                        }
                                    }
                                details(entry)
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
    }

    private func details(_ entry: FollowedSeries) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.manga.title).font(.headline).lineLimit(2)
            if entry.source != entry.manga.title {
                Text(entry.source).foregroundStyle(.secondary).lineLimit(1)
            } else if let author = entry.manga.author, !author.isEmpty, author != entry.manga.title {
                Text(author).foregroundStyle(.secondary).lineLimit(1)
            }
            if !entry.pending.isEmpty && (listStyle || model.shelf == .updates) {
                Text("\(entry.pending.count) new").font(.caption.weight(.semibold)).foregroundStyle(.tint)
            } else {
                Text(entry.chapters.count == 1 ? "1 chapter" : "\(entry.chapters.count) chapters")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct SeriesDetail: View {
    @Bindable var model: LibraryModel
    let entry: FollowedSeries
    @State private var category = ""
    @State private var tracking = false
    @State private var searching = false
    @AppStorage(ContentFilter.key) private var contentFilter = ContentFilter.initial
    @State private var confirming = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let current = model.library.subscriptions?[entry.id] ?? entry
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(entry.manga.title).font(.title2.bold()).lineLimit(1)
                if entry.source != entry.manga.title { Text(entry.source).foregroundStyle(.secondary) }
                Spacer()
                if model.extensions.busy { ProgressView().controlSize(.small) }
                if current.manga.id >= 0 {
                    Button("Tracking…") {
                        model.extensions.run("Starting tracking…") {
                            _ = try await model.extensions.connect()
                            tracking = true
                        }
                    }.disabled(model.extensions.busy)
                }
                Button { model.checkUpdates(only: entry.id) } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(model.extensions.busy).help("Refresh chapters")
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            DisclosureGroup("Notes and options") {
                VStack(alignment: .leading) {
                    TextField("Personal notes", text: Binding(get: { current.notes }, set: {
                        model.library.subscriptions?[entry.id]?.notes = $0
                    }), axis: .vertical).lineLimit(2...5)
                    HStack {
                        TextField("Category", text: $category)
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
                    HStack {
                        Toggle("Download new chapters automatically", isOn: Binding(get: { current.autoDownload }, set: {
                            model.library.subscriptions?[entry.id]?.autoDownload = $0
                        }))
                        Spacer()
                        Button("Change Source…") {
                            model.extensions.run("Starting extensions…") {
                                _ = try await model.extensions.connect()
                                searching = true
                            }
                        }.disabled(model.extensions.busy)
                        Button("Stop Following…", role: .destructive) { confirming = true }
                    }
                }.textFieldStyle(.roundedBorder)
            }
            if current.manga.id < 0 {
                Text("Refresh to reconnect this Android series, or choose Change Source under Notes and options.")
                    .foregroundStyle(.secondary)
            }
            ChapterList(model: model, manga: current.manga, chapters: current.chapters)
        }.padding(20).frame(width: 640, height: 510)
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
                Task { await model.seriesCovers.remove(entry.manga) }
                dismiss()
            }
        } message: { Text("This removes notes and update alerts. Downloaded chapters stay in your library.") }
        .alert("Series", isPresented: Binding(get: { model.extensions.error != nil }, set: { _ in
            model.extensions.error = nil
        })) { Button("OK", role: .cancel) {} } message: { Text(model.extensions.error ?? "") }
        .onDisappear { model.library.subscriptions?[entry.id]?.pending.removeAll() }
    }
}
