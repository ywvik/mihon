import AppKit
import Observation
import UniformTypeIdentifiers

enum Shelf: Hashable, Codable {
    case library, current, favorites, history, bookmarks, updates, browse, extensions, more, category(String)

    static let collections: [Shelf] = [.current, .favorites, .bookmarks, .history]

    func contains(_ item: Chapter) -> Bool {
        switch self {
        case .favorites: item.favorite
        case .current: item.opened != nil && !item.completed
        case .history: item.opened != nil
        case .bookmarks: !item.bookmarks.isEmpty
        case .category(let name): item.categories.contains(name)
        case .library: item.origin?.scheme != "mihon-source"
        case .updates, .browse, .extensions, .more: false
        }
    }

    var title: String {
        switch self {
        case .library: "Library"
        case .current: "Continue Reading"
        case .favorites: "Favorites"
        case .history: "History"
        case .bookmarks: "Bookmarks"
        case .updates: "Updates"
        case .browse: "Catalogs"
        case .extensions: "Browse"
        case .more: "More"
        case .category(let name): name
        }
    }

    var icon: String {
        switch self {
        case .library: "books.vertical"
        case .current: "book"
        case .favorites: "heart"
        case .history: "clock"
        case .bookmarks: "bookmark"
        case .updates: "sparkles"
        case .browse: "globe"
        case .extensions: "safari"
        case .more: "ellipsis"
        case .category: "folder"
        }
    }
}

enum Ordering: String, CaseIterable, Identifiable {
    case title = "Title", newest = "Recently Added", recent = "Recently Read"
    var id: Self { self }
}

struct OpeningChapter: Equatable {
    let title: String
    let series: String
    let canCancelExtension: Bool
}

@MainActor @Observable
final class LibraryModel {
    nonisolated static let home = URL.applicationSupportDirectory.appendingPathComponent("MihonMac", isDirectory: true)
    let privacy = LibraryLock()
    let extensions: ExtensionCenter
    let seriesCovers: SeriesCovers
    let home: URL
    private let storage: URL
    let backups: URL

    private final class LookupCache {
        var chapterIndexByID: [URL: Int]
        var chaptersByOrigin: [URL: Chapter]
        var firstChapterBySeriesKey: [String: Chapter]
        var existingChapterFiles: Set<URL>?

        init(chapters: [Chapter]) {
            var byID = [URL: Int](minimumCapacity: chapters.count)
            var byOrigin = [URL: Chapter]()
            var bySeries = [String: Chapter]()
            for (index, item) in chapters.enumerated() {
                byID[item.id] = index
                if let origin = item.origin, byOrigin[origin] == nil {
                    byOrigin[origin] = item
                }
                if let key = item.sourceSeriesKey, bySeries[key] == nil {
                    bySeries[key] = item
                }
            }
            chapterIndexByID = byID
            chaptersByOrigin = byOrigin
            firstChapterBySeriesKey = bySeries
        }
    }

    @ObservationIgnored private var lookupCache: LookupCache?

    var library = Library() {
        didSet {
            lookupCache = nil
            saveTask?.cancel()
            let snapshot = library
            let destination = storage
            saveTask = Task {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                let failure: String? = await Task.detached(priority: .utility) {
                    do {
                        try snapshot.backup().write(to: destination, options: .atomic)
                        return nil
                    } catch {
                        return error.localizedDescription
                    }
                }.value
                if let failure, !Task.isCancelled { self.error = failure }
            }
        }
    }
    var seriesDetail: FollowedSeries?
    var downloadTask: Task<Void, Never>?
    var activeDownloadID: URL?
    var downloadProgress = ""
    var showDownloads = false
    var showStorage = false
    var showQuickSwitcher = false
    var coverRevision = 0
    @ObservationIgnored private var pendingAutoDelete = Set<URL>()
    var shelf = Shelf.library
    var query = ""
    var pendingGlobalSearch: String?
    var selectedSeries: URL?
    var selectedFollowedKey: String?
    var activeCategory: String?
    var randomSeed: UInt64 = 1
    var showCategories = false
    var order = Ordering.title
    var error: String?
    var status: String?
    var document: Document?
    var openingChapter: OpeningChapter?
    var stream: ChapterStream?
    var active: URL?
    @ObservationIgnored weak var readerViewport: ReaderScrollView?
    var readerSession = UUID()
    var prevAdjacent: AdjacentChapter?
    var nextAdjacent: AdjacentChapter?
    var viewerTransition: TransitionKind?
    var lastTurnDirection = 1
    var sourceRestoreTask: Task<Void, Never>?
    var readerSource: (manga: OnlineManga, chapters: [OnlineChapter])?
    var secondHalf = false
    var waitingForChapter: ChapterRequest?
    var queuedStream: ChapterStream?
    var zoom = 1.0
    var immersive = false
    var incognito = false {
        didSet { privatePage = nil }
    }
    var privatePage: Int?
    var showStatistics = false
    var downloadedOnly = false
    var autoplay = false
    var showChapters = false
    var showHelp = false
    var showPages = false
    var jump = false
    var importing = false
    var loading = false
    var reloadTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?

    init(home: URL = LibraryModel.home) {
        self.home = home
        extensions = ExtensionCenter(home: home)
        seriesCovers = SeriesCovers(home: home)
        storage = home.appendingPathComponent("Library.json")
        backups = home.appendingPathComponent("Daily Backups", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: storage.path) {
                library = try Library.read(Data(contentsOf: storage))
                if library.preferences.singlePageDefaultApplied == nil {
                    if library.preferences.layout == .double { library.preferences.layout = .single }
                    library.preferences.singlePageDefaultApplied = true
                }
            }
        } catch {
            self.error = "Could not load the library. \(error.localizedDescription)"
            if FileManager.default.fileExists(atPath: storage.path) {
                try? FileManager.default.copyItem(at: storage, to: home.appendingPathComponent("Library-\(UUID()).json"))
            }
        }
    }

    func save() {
        do { try library.backup().write(to: storage, options: .atomic) }
        catch { self.error = error.localizedDescription }
    }

    var categories: [String] { library.orderedCategories }

    func openExtensions() {
        extensions.showExtensions()
        shelf = .extensions
    }

    func inSidebar(_ destination: Shelf) -> Bool {
        if library.preferences.hiddenShelves?.contains(destination) == true { return false }
        switch destination {
        case .library, .updates, .extensions, .more: return true
        case .browse: return !library.catalogs.isEmpty
        default: return library.chapters.contains(where: destination.contains)
        }
    }

    func setSidebar(_ destination: Shelf, enabled: Bool) {
        var hidden = library.preferences.hiddenShelves ?? []
        if enabled {
            hidden.remove(destination)
        } else {
            hidden.insert(destination)
            if shelf == destination { shelf = .library }
        }
        library.preferences.hiddenShelves = hidden
    }

    var selectionHasContent: Bool {
        if shelf == .browse || shelf == .extensions || shelf == .more || shelf == .updates { return true }
        if shelf == .library && selectedSeries == nil { return true }
        if case .category(let name) = shelf, categories.contains(name) { return true }
        return library.chapters.contains { item in
            guard shelf.contains(item) else { return false }
            guard let folder = selectedSeries else { return true }
            return item.url.deletingLastPathComponent() == folder
                && (shelf != .library || !library.preferences.hideRead || !item.completed)
        }
    }

    func badge(for shelf: Shelf) -> Int {
        switch shelf {
        case .favorites: library.chapters.filter(\.favorite).count
        case .bookmarks: library.chapters.reduce(0) { $0 + $1.bookmarks.count }
        case .updates: library.updateCount
        case .extensions: extensions.packages.filter(\.hasUpdate).count
        default: 0
        }
    }

    var recentSeries: [Chapter] {
        var seen = Set<String>()
        let recent = library.chapters.filter { $0.opened != nil && !$0.completed }
            .sorted { ($0.opened ?? .distantPast) > ($1.opened ?? .distantPast) }
        var items = [Chapter]()
        for item in recent {
            if seen.insert(item.seriesIdentifier).inserted { items.append(item) }
            if items.count == 8 { break }
        }
        return items
    }

    var filtered: [Chapter] {
        let ordering: Ordering
        switch shelf {
        case .history, .current: ordering = .recent
        case .updates: ordering = .newest
        default: ordering = order
        }
        return library.chapters.filter { item in
            if !query.isEmpty && ![item.title, item.series, item.author].contains(where: {
                $0.localizedCaseInsensitiveContains(query)
            }) { return false }
            if shelf == .library && library.preferences.hideRead && item.completed { return false }
            return shelf.contains(item)
        }.sorted { first, second in
            switch ordering {
            case .recent: return (first.opened ?? .distantPast) > (second.opened ?? .distantPast)
            case .newest: return first.added > second.added
            case .title: return Self.compare(first, second)
            }
        }
    }

    static func compare(_ first: Chapter, _ second: Chapter) -> Bool {
        if first.series != second.series {
            return first.series.localizedStandardCompare(second.series) == .orderedAscending
        }
        return first.title.localizedStandardCompare(second.title) == .orderedAscending
    }

    private func indexCache() -> LookupCache {
        // Read library.chapters so SwiftUI Observation tracks mutations to the chapter list.
        let chapters = library.chapters
        if let lookupCache { return lookupCache }
        let built = LookupCache(chapters: chapters)
        lookupCache = built
        return built
    }

    var chaptersByOrigin: [URL: Chapter] { indexCache().chaptersByOrigin }

    func firstChapter(forSeriesKey key: String) -> Chapter? {
        indexCache().firstChapterBySeriesKey[key]
    }

    var existingChapterFiles: Set<URL> {
        let cache = indexCache()
        if let existing = cache.existingChapterFiles { return existing }
        let files = FileManager.default
        var onDisk = Set<URL>()
        for chapter in library.chapters where chapter.origin != nil {
            if files.fileExists(atPath: chapter.url.path) { onDisk.insert(chapter.id) }
        }
        cache.existingChapterFiles = onDisk
        return onDisk
    }

    func invalidateFileCache() {
        lookupCache?.existingChapterFiles = nil
    }

    func edit(_ id: URL, change: (inout Chapter) -> Void) {
        guard let index = indexCache().chapterIndexByID[id] else { return }
        change(&library.chapters[index])
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add to Library"
        panel.message = "Choose manga archives, PDFs, images or folders of chapters."
        panel.allowedContentTypes = [.folder, .image, .pdf] + Documents.archives.compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func add(_ urls: [URL], refresh: Bool = false, origin: URL? = nil) {
        guard !urls.isEmpty, !importing else { return }
        importing = true
        Task {
            defer { importing = false }
            let (items, failures) = await Task.detached(priority: .userInitiated) {
                var result = [Chapter]()
                var messages = [String]()
                for url in urls {
                    do {
                        let discovered = try Documents.discover(url)
                        result.append(contentsOf: discovered)
                    } catch { messages.append("\(url.lastPathComponent) — \(error.localizedDescription)") }
                }
                return (result, messages)
            }.value
            let before = library.chapters.count
            library.add(items)
            if let origin, let first = items.first { edit(first.id) { $0.origin = origin } }
            for folder in urls where folder.hasDirectoryPath && !library.folders.contains(folder) {
                library.folders.append(folder)
            }
            if refresh || library.lastCheck == nil { library.lastCheck = Date() }
            if !failures.isEmpty { error = failures.joined(separator: "\n") }
            if !refresh {
                guard !items.isEmpty else {
                    if failures.isEmpty { error = "No supported manga found in this location." }
                    return
                }
                shelf = .library
                selectedSeries = nil
                query = ""
                if items.count == 1 {
                    let image = urls.first.flatMap { Documents.images.contains($0.pathExtension.lowercased()) ? $0 : nil }
                    open(items[0].id, image: image)
                } else {
                    close()
                }
            }
            let count = library.chapters.count - before
            status = count == 0 ? "Library up to date" : "Added \(count) " + (count == 1 ? "chapter" : "chapters")
        }
    }

    func refreshIfDue() {
        backupIfDue()
        let hours = library.preferences.checkHours
        if hours > 0, Date().timeIntervalSince(library.lastCheck ?? .distantPast) >= Double(hours) * 3600 {
            checkUpdates(automatic: true)
        }
    }

    var current: Chapter? {
        guard let active, let index = indexCache().chapterIndexByID[active] else { return nil }
        var chapter = library.chapters[index]
        if let privatePage { chapter.page = privatePage }
        return chapter
    }

    func recordReadingTime(_ seconds: Int) {
        guard let active, !incognito, !loading else { return }
        edit(active) { $0.readingSeconds = ($0.readingSeconds ?? 0) + seconds }
    }

    var series: [Chapter] {
        guard let current else { return [] }
        if let key = current.onlineSeries, let (_, chapters) = sourceChapters(for: key) {
            let order = Dictionary(chapters.enumerated().map { ($0.element.url, $0.offset) },
                                   uniquingKeysWith: min)
            return library.chapters.filter { $0.onlineSeries == key }.sorted { first, second in
                let left = order[first.chapterLink ?? ""] ?? -1
                let right = order[second.chapterLink ?? ""] ?? -1
                return left == right ? Self.compare(first, second) : left > right
            }
        }
        return library.chapters.filter { item in
            guard item.onlineSeries == current.onlineSeries else { return false }
            return item.url.deletingLastPathComponent() == current.url.deletingLastPathComponent()
                || (!current.series.isEmpty && item.series == current.series)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private var layoutKey: String? { current?.seriesIdentifier }

    var readerLayout: SeriesLayout {
        get {
            if let layoutKey, let custom = library.seriesLayouts?[layoutKey] { return custom }
            return SeriesLayout(library.preferences)
        }
        set {
            guard let layoutKey else { return }
            if library.seriesLayouts == nil { library.seriesLayouts = [:] }
            library.seriesLayouts?[layoutKey] = newValue
        }
    }

    var spreads: Spreads {
        guard let document else { return Spreads(wide: [], double: false, soloCover: false) }
        if readerLayout.layout != .double { return document.single }
        return readerLayout.soloCover ? document.coverFirst : document.pairs
    }
    var page: Int { current?.page ?? 0 }
    var visible: [Int] { spreads.displayed(at: page, rtl: readerLayout.reversed) }

    func open(_ id: URL, at position: Int? = nil, image: URL? = nil, continuing: Bool = false) {
        let previousActive = active
        guard let index = indexCache().chapterIndexByID[id] else { return }
        let item = library.chapters[index]
        let preloaded: Document? = [nextAdjacent, prevAdjacent].compactMap { slot -> Document? in
            guard let slot, case .loaded(let chapter, let book) = slot.state, chapter.id == id else { return nil }
            return book
        }.first
        prevAdjacent?.task?.cancel()
        nextAdjacent?.task?.cancel()
        prevAdjacent = nil
        nextAdjacent = nil
        sourceRestoreTask?.cancel()
        sourceRestoreTask = nil
        viewerTransition = nil
        waitingForChapter = nil
        reloadTask?.cancel()
        reloadTask = nil
        loadTask?.cancel()
        loading = true
        if !continuing { autoplay = false }
        func present(_ book: Document) {
            if active != id { readerViewport = nil }
            if readerSource?.manga.seriesKey != item.onlineSeries { readerSource = nil }
            readerSession = UUID()
            viewerTransition = nil
            openingChapter = nil
            document = book
            active = id
            if previousActive != id { flushAutoDelete() }
            secondHalf = false
            zoom = 1
            let requested = image.flatMap { file in book.pages.firstIndex { $0.file.standardizedFileURL == file.standardizedFileURL } }
            let start = min(max(0, requested ?? position ?? item.page), book.pages.count - 1)
            privatePage = incognito ? start : nil
            edit(id) { chapter in
                let fields = book.metadata
                if let title = fields["Title"] {
                    chapter.title = fields["Number"].map { "\($0) · \(title)" } ?? title
                }
                chapter.author = fields["Writer"] ?? chapter.author
                chapter.series = fields["Series"] ?? chapter.series
                chapter.bookmarks = chapter.bookmarks.filter { $0 < book.pages.count }
                chapter.count = book.pages.count
                chapter.page = min(chapter.page, chapter.count - 1)
                if !incognito { chapter.record(page: start, count: chapter.count) }
            }
            markLastSpread()
            syncAdjacentChapters()
            startSourceRestoreIfNeeded(for: item)
            downloadAhead(after: item)
            preloadNextAfterLoad()
            preloadNextIfNearEnd()
        }
        if let live = [stream, queuedStream].compactMap({ $0 }).first(where: { $0.chapter.id == id && $0.presented }) {
            present(live.book)
            loading = false
            return
        }
        if let preloaded {
            present(preloaded)
            loading = false
            return
        }
        if document == nil {
            openingChapter = OpeningChapter(title: item.title, series: item.series, canCancelExtension: false)
        }
        loadTask = Task {
            let work = Task.detached(priority: .userInitiated) { try item.loadDocument() }
            do {
                let book = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                guard !Task.isCancelled else {
                    openingChapter = nil
                    loading = false
                    return
                }
                present(book)
            } catch {
                openingChapter = nil
                guard !Task.isCancelled else {
                    loading = false
                    return
                }
                autoplay = false
                self.error = "\(item.title) — \(error.localizedDescription)"
            }
            loading = false
        }
    }

    func replacePages(_ book: Document, for id: URL) {
        let count = book.pages.count
        if let privatePage { self.privatePage = min(privatePage, count - 1) }
        edit(id) { chapter in
            chapter.count = count
            chapter.page = min(chapter.page, count - 1)
            chapter.bookmarks = chapter.bookmarks.filter { $0 < count }
            if chapter.onlineSeries != nil {
                let missing = book.pages.filter(\.isMissing).count
                chapter.missingPages = missing > 0 ? missing : nil
            }
        }
        document = book
        if !splits(page) { secondHalf = false }
    }

    func cancelOpening() {
        let cancelExt = openingChapter?.canCancelExtension == true
        openingChapter = nil
        loadTask?.cancel()
        loading = false
        if cancelExt { extensions.cancel() }
    }

    func close() {
        if openingChapter?.canCancelExtension == true { extensions.cancel() }
        openingChapter = nil
        prevAdjacent?.task?.cancel()
        nextAdjacent?.task?.cancel()
        prevAdjacent = nil
        nextAdjacent = nil
        sourceRestoreTask?.cancel()
        sourceRestoreTask = nil
        viewerTransition = nil
        waitingForChapter = nil
        reloadTask?.cancel()
        reloadTask = nil
        loadTask?.cancel()
        loading = false
        privatePage = nil
        active = nil
        flushAutoDelete()
        readerSource = nil
        readerViewport = nil
        document = nil
        immersive = false
        autoplay = false
        showChapters = false
        showPages = false
    }

    func go(_ index: Int, second: Bool = false) {
        guard let document, document.pages.indices.contains(index) else { return }
        viewerTransition = nil
        secondHalf = second
        readerViewport?.jump(to: index)
        recordPage(index)
    }

    func recordPage(_ index: Int) {
        guard let active, let document, document.pages.indices.contains(index) else { return }
        if incognito {
            privatePage = index
            preloadNextIfNearEnd()
            return
        }
        edit(active) { $0.record(page: index, count: document.pages.count) }
        markLastSpread()
        preloadNextIfNearEnd()
    }

    func markLastSpread() {
        guard !incognito, let active, let count = document?.pages.count, visible.contains(count - 1) else { return }
        guard let item = current, item.missingPages == nil else { return }
        let newlyCompleted = !item.completed
        if newlyCompleted { edit(active) { $0.completed = true } }
        if let origin = item.origin {
            if library.preferences.removeAfterRead == true && isManagedDownload(item) {
                pendingAutoDelete.insert(origin)
            }
            if newlyCompleted && readerSettings.markDuplicateRead {
                markDuplicateChaptersRead(for: item)
            }
        }
    }

    func flushAutoDelete() {
        guard !pendingAutoDelete.isEmpty else { return }
        let ready = pendingAutoDelete.filter { origin in
            current?.origin != origin && stream?.chapter.origin != origin
        }
        guard !ready.isEmpty else { return }
        pendingAutoDelete.subtract(ready)
        _ = deleteDownloads(for: ready)
    }

    func markDuplicateChaptersRead(for item: Chapter) {
        guard let key = item.onlineSeries, let link = item.chapterLink,
              let (manga, chapters) = sourceChapters(for: key),
              let finished = chapters.first(where: { $0.url == link }),
              let number = finished.number else { return }
        let duplicates = Set(chapters.compactMap { chapter -> URL? in
            guard chapter.url != link, chapter.number == number else { return nil }
            return manga.origin(for: chapter)
        })
        if !duplicates.isEmpty { library.mark(duplicates, read: true) }
    }

    func arrow(right: Bool, skipChapter: Bool) {
        let delta = right == readerLayout.reversed ? -1 : 1
        if skipChapter { chapter(delta) } else { advance(delta) }
    }

    var readerSettings: ReaderSettings {
        get { library.preferences.reader }
        set { library.preferences.reader = newValue }
    }

    func advance(_ delta: Int) {
        guard !loading else { return }
        if readerLayout.layout.isStrip {
            if readerViewport?.pan(delta) != true && delta > 0 && nextAdjacent == nil {
                autoplay = false
            }
            return
        }
        if viewerTransition == nil && readerViewport?.pan(delta) == true { return }
        turn(delta)
    }

    func splits(_ index: Int) -> Bool {
        guard !readerLayout.layout.isStrip, readerSettings.paged.wide == .split,
              let document, document.pages.indices.contains(index) else { return false }
        let size = document.pages[index].size
        return size.width > size.height
    }

    func turn(_ delta: Int) {
        guard !loading, let document else { return }
        lastTurnDirection = delta > 0 ? 1 : -1
        if let transition = viewerTransition {
            switch (transition, delta > 0) {
            case (.next, false):
                viewerTransition = nil
                let last = document.pages.count - 1
                secondHalf = splits(last)
                if page != last { recordPage(last) }
            case (.next, true):
                if nextAdjacent?.state.isLoaded == true {
                    activateAdjacent(.next, keepZoom: false)
                } else if nextAdjacent != nil {
                    preloadAdjacent(.next, force: true)
                } else {
                    autoplay = false
                }
            case (.prev, true):
                viewerTransition = nil
                secondHalf = false
                if page != 0 { recordPage(0) }
            case (.prev, false):
                if prevAdjacent?.state.isLoaded == true {
                    activateAdjacent(.prev, keepZoom: false)
                } else if prevAdjacent != nil {
                    preloadAdjacent(.prev, force: true)
                }
            }
            return
        }

        if splits(page), secondHalf == (delta < 0) {
            secondHalf.toggle()
        } else if let next = spreads.turn(from: page, by: delta) {
            go(next, second: delta < 0 && splits(next))
        } else {
            let kind: TransitionKind = delta > 0 ? .next : .prev
            syncAdjacentChapters()
            let loaded = adjacentSlot(kind)?.state.isLoaded == true
            let gap = chapterTransition(for: kind)?.gap ?? 0
            let showTransition = readerSettings.alwaysShowTransition || gap > 0 || !loaded
            if showTransition {
                viewerTransition = kind
                onTransitionViewed(kind)
                if kind == .next && adjacentSlot(.next) == nil { autoplay = false }
            } else {
                activateAdjacent(kind, keepZoom: false)
            }
        }
    }

    func bookmark(_ index: Int) {
        guard let active else { return }
        edit(active) { item in
            if !item.bookmarks.insert(index).inserted { item.bookmarks.remove(index) }
        }
    }

    var minimumZoom: Double { readerLayout.layout.isStrip && readerSettings.disableZoomOut ? 1 : 0.25 }
    func magnify(_ factor: Double) { zoom = min(5, max(minimumZoom, zoom * factor)) }

    func backupIfDue(now: Date = Date()) {
        guard library.preferences.dailyBackups == true, !incognito, !importing,
              !library.chapters.isEmpty || library.subscriptions?.isEmpty == false else { return }
        let date = now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let destination = backups.appendingPathComponent("Mihon-\(date).json")
        let files = FileManager.default
        guard !files.fileExists(atPath: destination.path) else { return }
        do {
            try files.createDirectory(at: backups, withIntermediateDirectories: true)
            try library.backup().write(to: destination, options: .atomic)
            let previous = try Documents.contents(backups).filter { file in
                !file.hasDirectoryPath && file.lastPathComponent.wholeMatch(of: #/Mihon-[0-9]{4}-[0-9]{2}-[0-9]{2}\.json/#) != nil
            }
            for expired in previous.dropLast(7) { try files.removeItem(at: expired) }
        } catch {
            self.error = "Daily backup failed. \(error.localizedDescription)"
        }
    }

    func backup() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Mihon Library.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try library.backup().write(to: url, options: .atomic) }
        catch { self.error = error.localizedDescription }
    }

    func restore() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let restored = try Library.read(Data(contentsOf: url))
            let alert = NSAlert()
            alert.messageText = "Replace library with \(restored.chapters.count) chapters?"
            alert.informativeText = "This replaces progress, bookmarks, folders and settings. Your manga files stay in place."
            alert.addButton(withTitle: "Restore")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            close()
            pauseDownloads()
            library = restored
            shelf = .library
            selectedSeries = nil
            query = ""
        } catch { self.error = error.localizedDescription }
    }
}
