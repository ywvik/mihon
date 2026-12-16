import SwiftUI
import UniformTypeIdentifiers

struct FollowedSeries: Codable, Identifiable {
    var manga: OnlineManga
    let source: String
    var chapters: [OnlineChapter]
    var pending = Set<String>()
    var pendingDates: [String: Date]?
    var notes = ""
    var categories = Set<String>()
    var autoDownload = false
    var id: String { manga.seriesKey }

    mutating func refresh(_ items: [OnlineChapter], foundAt date: Date = Date()) -> [OnlineChapter] {
        let previous = Set(chapters.map(\.url))
        let added = items.filter { !previous.contains($0.url) }
        pending.formIntersection(items.map(\.url))
        pending.formUnion(added.map(\.url))
        var dates = (pendingDates ?? [:]).filter { pending.contains($0.key) }
        for chapter in added { dates[chapter.url] = date }
        pendingDates = dates.isEmpty ? nil : dates
        chapters = items
        return added
    }

    mutating func dismissPending(_ chapterURL: String) {
        pending.remove(chapterURL)
        pendingDates?[chapterURL] = nil
        if pendingDates?.isEmpty == true { pendingDates = nil }
    }
}

struct LibraryUpdateItem: Identifiable {
    let entry: FollowedSeries
    let chapter: OnlineChapter
    let discovered: Date
    var id: String { "\(entry.id)::\(chapter.url)" }
    var origin: URL { entry.manga.origin(for: chapter) }
}

extension Library {
    var following: [FollowedSeries] {
        (subscriptions ?? [:]).values.sorted { $0.manga.title.localizedStandardCompare($1.manga.title) == .orderedAscending }
    }

    var updateCount: Int {
        let local = chaptersByOrigin
        let completed = onlineRead ?? []
        return subscriptions?.values.reduce(0) { total, entry in
            guard !entry.pending.isEmpty else { return total }
            let unread = entry.chapters.filter { chapter in
                guard entry.pending.contains(chapter.url) else { return false }
                let origin = entry.manga.origin(for: chapter)
                return local[origin]?.completed != true && !completed.contains(origin)
            }.count
            return total + unread
        } ?? 0
    }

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
        if read, var subs = subscriptions {
            for key in subs.keys {
                guard var entry = subs[key], !entry.pending.isEmpty else { continue }
                for chapter in entry.chapters where entry.pending.contains(chapter.url) {
                    if origins.contains(entry.manga.origin(for: chapter)) {
                        entry.dismissPending(chapter.url)
                    }
                }
                subs[key] = entry
            }
            subscriptions = subs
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

    func shouldSkipGlobalUpdate(_ entry: FollowedSeries) -> Bool {
        let prefs = library.preferences
        if prefs.skipUpdateCompleted == true && entry.manga.status?.uppercased() == "COMPLETED" {
            return true
        }
        guard prefs.skipUpdateWithUnread == true || prefs.skipUpdateNotStarted == true else { return false }
        let local = chaptersByOrigin
        let completed = library.onlineRead ?? []
        var hasUnread = false
        var hasStarted = false
        for chapter in entry.chapters {
            let origin = entry.manga.origin(for: chapter)
            let saved = local[origin]
            let isRead = saved?.completed ?? completed.contains(origin)
            if isRead || saved?.opened != nil { hasStarted = true }
            if !isRead { hasUnread = true }
        }
        if prefs.skipUpdateWithUnread == true && hasUnread { return true }
        if prefs.skipUpdateNotStarted == true && !hasStarted { return true }
        return false
    }

    func followSeries(_ manga: OnlineManga, source: String, chapters: [OnlineChapter]) {
        var entry = FollowedSeries(manga: manga, source: source, chapters: chapters)
        if let defaultCat = library.preferences.defaultCategory, !defaultCat.isEmpty,
           categories.contains(defaultCat) {
            entry.categories.insert(defaultCat)
        }
        library.follow(entry)
    }

    func markChapters(_ origins: Set<URL>, read: Bool) {
        library.mark(origins, read: read)
        if read && library.preferences.removeAfterMarkedRead == true {
            _ = deleteDownloads(for: origins)
        }
    }

    func checkUpdates(only seriesID: String? = nil, automatic: Bool = false) {
        if seriesID == nil { add(library.folders, refresh: true) }
        let allEntries = library.following.filter { seriesID == nil || $0.id == seriesID }
        let entries = seriesID == nil ? allEntries.filter { !shouldSkipGlobalUpdate($0) } : allEntries
        guard !allEntries.isEmpty, !extensions.busy else { return }
        if seriesID == nil { library.lastCheck = Date() }
        if entries.isEmpty {
            if !automatic { status = "All library entries skipped by Smart Update" }
            return
        }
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

    func isInLibrary(_ chapter: Chapter) -> Bool {
        guard let key = chapter.sourceSeriesKey else { return true }
        return library.subscriptions?[key] != nil
    }

    func addToLibrary(from chapter: Chapter) {
        guard let key = chapter.sourceSeriesKey, library.subscriptions?[key] == nil else { return }
        if let (manga, chapters) = sourceChapters(for: key) {
            let sourceName = extensions.sources.first { $0.id == manga.sourceId }?.name ?? ""
            followSeries(manga, source: sourceName, chapters: chapters)
            status = "Added “\(manga.title)” to Library"
            return
        }
        guard !extensions.busy else { return }
        let title = chapter.series.isEmpty ? chapter.title : chapter.series
        extensions.run("Adding “\(title)” to Library…") {
            let api = try await self.extensions.connect()
            guard let stored = try await api.storedManga(title: title, key: key) else {
                throw ReadingError("Find “\(title)” in Browse to add it to your library.")
            }
            async let detailFetch = try? api.mangaDetail(stored.id)
            let chapters = try await api.chapters(stored.id)
            let manga = await detailFetch ?? stored
            let resolved = manga.seriesKey == key ? manga : stored
            let sourceName = self.extensions.sources.first { $0.id == resolved.sourceId }?.name ?? ""
            self.followSeries(resolved, source: sourceName, chapters: chapters)
            self.status = "Added “\(resolved.title)” to Library"
        }
    }

    var pendingUpdates: [LibraryUpdateItem] {
        let local = chaptersByOrigin
        let completed = library.onlineRead ?? []
        var items = [LibraryUpdateItem]()
        for entry in library.following where !entry.pending.isEmpty {
            for chapter in entry.chapters where entry.pending.contains(chapter.url) {
                let origin = entry.manga.origin(for: chapter)
                if local[origin]?.completed == true || completed.contains(origin) { continue }
                if !query.isEmpty && ![entry.manga.title, chapter.name, entry.source, chapter.scanlator ?? ""]
                    .contains(where: { $0.localizedCaseInsensitiveContains(query) }) { continue }
                let discovered = entry.pendingDates?[chapter.url]
                    ?? chapter.uploaded
                    ?? library.lastCheck
                    ?? Date.distantPast
                items.append(LibraryUpdateItem(entry: entry, chapter: chapter, discovered: discovered))
            }
        }
        return items.sorted { first, second in
            if first.discovered != second.discovered { return first.discovered > second.discovered }
            if first.entry.manga.title != second.entry.manga.title {
                return first.entry.manga.title.localizedStandardCompare(second.entry.manga.title) == .orderedAscending
            }
            return first.chapter.index > second.chapter.index
        }
    }

    func dismissUpdate(_ item: LibraryUpdateItem) {
        library.subscriptions?[item.entry.id]?.dismissPending(item.chapter.url)
    }

    func updateSeries(_ manga: OnlineManga, chapters: [OnlineChapter]) {
        guard var entry = library.subscriptions?[manga.seriesKey] else { return }
        entry.manga = manga
        let additions = entry.refresh(chapters)
        // Chapters already saved or read locally are not new updates.
        let local = library.chaptersByOrigin
        let completed = library.onlineRead ?? []
        for added in additions {
            let origin = manga.origin(for: added)
            if local[origin] != nil || completed.contains(origin) {
                entry.dismissPending(added.url)
            }
        }
        library.follow(entry)
        if extensions.title?.seriesKey == entry.id { extensions.chapters = chapters }
        if entry.autoDownload { enqueue(manga, chapters: additions.reversed()) }
    }
}

struct SeriesDetail: View {
    @Bindable var model: LibraryModel
    let entry: FollowedSeries
    var inline = false
    var showBack = true
    var onBack: (() -> Void)? = nil
    @State private var category = ""
    @State private var tracking = false
    @State private var searching = false
    @State private var showingWebsite = false
    @State private var showOptions = false
    @AppStorage(ContentFilter.key) private var contentFilter = ContentFilter.initial
    @State private var confirming = false
    @Environment(\.dismiss) private var dismiss

    private func closeDetail() {
        if let onBack { onBack() } else { dismiss() }
    }

    var body: some View {
        let current = model.library.subscriptions?[entry.id] ?? entry
        VStack(spacing: 0) {
            if current.manga.id < 0 {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                    Text("Refresh to reconnect this Android series, or choose Change Source in Library Options.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.vertical, 8).background(.quaternary.opacity(0.4))
                Divider()
            }
            ChapterList(
                model: model,
                manga: current.manga,
                chapters: current.chapters,
                sourceName: entry.source == entry.manga.title ? "" : entry.source,
                backLabel: inline && showBack ? "Library" : nil,
                onBack: inline && showBack ? closeDetail : nil,
                onDone: inline ? nil : closeDetail,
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
        .frame(width: inline ? nil : 700, height: inline ? nil : 580)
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
                closeDetail()
            }
        } message: { Text("This removes notes and update alerts. Downloaded chapters stay in your library.") }
        .alert("Series", isPresented: Binding(get: { model.extensions.error != nil }, set: { _ in
            model.extensions.error = nil
        })) { Button("OK", role: .cancel) {} } message: { Text(model.extensions.error ?? "") }
        .onDisappear {
            model.library.subscriptions?[entry.id]?.pending.removeAll()
            model.library.subscriptions?[entry.id]?.pendingDates = nil
        }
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
            HStack {
                Button("Custom Cover…") { chooseCover(for: current.manga) }
                Button("Reset Cover") {
                    Task {
                        await model.seriesCovers.remove(current.manga)
                        model.coverRevision &+= 1
                    }
                }
            }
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

    private func chooseCover(for manga: OnlineManga) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "Use Cover"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            if await model.seriesCovers.setCustomCover(from: url, for: manga) {
                model.coverRevision &+= 1
            } else {
                model.error = "Could not load that image as a cover."
            }
        }
    }
}
