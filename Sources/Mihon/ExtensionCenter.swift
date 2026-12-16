import CryptoKit
import Foundation
import Observation

@MainActor @Observable
final class ExtensionCenter {
    let runtime: ExtensionRuntime
    let downloads: URL
    private(set) var api: ExtensionAPI?
    private(set) var stores = [ExtensionStore]()
    private(set) var packages = [SourceExtension]()
    private(set) var sources = [MangaSource]()
    private(set) var work: String?
    private var task: Task<Void, Never>?
    @ObservationIgnored private var attemptedCoverStartup = false
    var error: String?
    var storeAddress = ""
    var addingStore = false

    func manageStores(address: String = "") {
        section = .stores
        storeAddress = address
        addingStore = !address.isEmpty
        status = nil
    }

    func refreshStores() {
        guard let api else { return }
        run("Refreshing extension stores…") {
            try await self.reload(api, refresh: true)
            self.status = "\(self.packages.count) extensions · \(self.packages.filter(\.hasUpdate).count) updates"
        }
    }

    func duplicateStore(_ address: String) -> Bool {
        guard let index = try? ExtensionStore.address(address) else { return false }
        return stores.contains { $0.indexUrl == index }
    }

    var section = Section.sources {
        didSet {
            if section != .extensions { selectedStore = nil }
            if section != .stores { addingStore = false }
        }
    }
    private(set) var selectedStore: ExtensionStore?
    var catalog: [SourceExtension] {
        guard let selectedStore else { return packages }
        return packages.filter { $0.storeIndexUrl == selectedStore.indexUrl }
    }

    func showExtensions(from store: ExtensionStore? = nil) {
        selectedStore = store
        section = .extensions
        status = nil
    }

    var source: MangaSource?
    var title: OnlineManga?
    var results = [OnlineManga]()
    var sourceFailure: String?
    var chapters = [OnlineChapter]()
    var search = ""
    var latest = false
    var nextPage: Int?
    private var submittedSearch = ""
    var preferences: [SourcePreference]?
    var status: String?
    var busy: Bool { work != nil }

    enum Section: String {
        case sources = "Sources", extensions = "Extensions", stores = "Extension stores", migrate = "Migrate"

        static let tabs: [Section] = [.sources, .extensions, .migrate]
    }

    init(home: URL) {
        runtime = ExtensionRuntime(home: home.appendingPathComponent("Extensions", isDirectory: true))
        downloads = home.appendingPathComponent("Downloads/Sources", isDirectory: true)
    }

    func startCoverLookup() {
        guard !attemptedCoverStartup, runtime.installed else { return }
        attemptedCoverStartup = true
        start()
    }

    func start(install: Bool = false) {
        guard !busy, api == nil || !runtime.running else { return }
        run(install ? "Downloading and verifying the helper…" : "Starting extensions…") {
            if install { try await self.runtime.install() }
            self.work = "Starting extensions…"
            _ = try await self.connect()
        }
    }

    func connect() async throws -> ExtensionAPI {
        if let api, runtime.running { return api }
        let connection = try await runtime.start()
        try await reload(connection)
        return connection
    }

    func readerClient() async throws -> ExtensionAPI {
        // The library may already be starting the helper to fetch a cover.
        if api == nil { await task?.value }
        try Task.checkCancellation()
        if let api { return api }
        return try await connect()
    }

    func run(_ message: String, operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        work = message
        status = nil
        error = nil
        task = Task {
            defer { work = nil; task = nil }
            do { try await operation() }
            catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func cancel() { task?.cancel() }

    func stop() {
        attemptedCoverStartup = true
        cancel()
        runtime.stop()
        api = nil
        backToSources()
    }

    func reload(_ client: ExtensionAPI, refresh: Bool = false) async throws {
        let inventory = try await client.inventory(refresh: refresh)
        try Task.checkCancellation()
        api = client
        stores = inventory.extensionStores.nodes
        if let selectedStore, !stores.contains(where: { $0.id == selectedStore.id }) {
            self.selectedStore = nil
        }
        packages = inventory.extensions.nodes.sorted {
            if $0.isInstalled != $1.isInstalled { return $0.isInstalled }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        sources = inventory.sources.nodes.filter { $0.id != "0" }.sorted {
            if $0.name == $1.name { return $0.lang < $1.lang }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        if let source, !sources.contains(where: { $0.id == source.id }) { backToSources() }
    }

    func changeStore(add: Bool, address: String) {
        guard let api else { return }
        run(add ? "Loading repository…" : "Removing repository…") {
            let url = try ExtensionStore.address(address)
            if add && self.duplicateStore(url) { throw ReadingError("This extension store is already listed.") }
            try await api.changeStore(url, add: add)
            try await self.reload(api, refresh: true)
            self.storeAddress = ""
            self.addingStore = false
            let count = self.stores.count
            let repositories = count == 1 ? "1 repository" : "\(count) repositories"
            self.status = "\(self.packages.count) extensions · \(repositories)"
        }
    }

    func change(_ item: SourceExtension, action: ExtensionAPI.Action) {
        guard let api else { return }
        run("Updating \(item.name)…") {
            try await api.changeExtension(item, action: action)
            try await self.reload(api)
            let installed = self.packages.first { $0.id == item.id }?.isInstalled == true
            guard installed == (action != .uninstall) else {
                throw ReadingError("The helper could not change this extension. Check its compatibility and try again.")
            }
            if action == .uninstall {
                self.status = "Removed \(item.name)"
            } else {
                guard !self.sources(for: item).isEmpty else {
                    throw ReadingError("\(item.name) installed but provided no usable sources. Check for an update or reinstall the extension.")
                }
                self.backToSources()
                self.section = .sources
                self.status = "Select a \(item.name) source to start browsing."
            }
        }
    }

    func sources(for item: SourceExtension) -> [MangaSource] {
        sources.filter { $0.package.pkgName == item.pkgName }
    }

    func backToSources() {
        title = nil
        source = nil
        search = ""
        latest = false
        results = []
        sourceFailure = nil
        chapters = []
        nextPage = nil
        preferences = nil
    }

    func browse(_ selected: MangaSource, latest: Bool = false) {
        backToSources()
        section = .sources
        source = selected
        self.latest = latest && selected.supportsLatest
        fetch()
    }

    func fetch(more: Bool = false) {
        guard let api, let source else { return }
        run("Searching \(source.name)…") {
            try await self.loadTitles(api, source: source, more: more)
        }
    }

    func loadTitles(_ api: ExtensionAPI, source: MangaSource, more: Bool = false) async throws {
        let page = more ? nextPage ?? 1 : 1
        if !more { submittedSearch = search.trimmingCharacters(in: .whitespacesAndNewlines) }
        let query = submittedSearch
        let showLatest = latest
        sourceFailure = nil
        if !more { results = []; nextPage = nil }
        let batch: MangaResults
        do {
            batch = try await api.manga(source: source, query: query, latest: showLatest, page: page)
        } catch {
            try Task.checkCancellation()
            if more { throw error }
            sourceFailure = source.browseFailure(error)
            return
        }
        try Task.checkCancellation()
        var ids = Set(results.map(\.id))
        results.append(contentsOf: batch.mangaList.filter { ids.insert($0.id).inserted })
        nextPage = batch.hasNextPage ? page + 1 : nil
    }

    func select(_ manga: OnlineManga, in model: LibraryModel? = nil) {
        guard let api else { return }
        title = manga
        chapters = []
        run("Loading chapters…") {
            async let detailFetch = try? api.mangaDetail(manga.id)
            let items = try await api.chapters(manga.id)
            let updated = await detailFetch ?? manga
            try Task.checkCancellation()
            let resolved = updated.seriesKey == manga.seriesKey ? updated : manga
            self.title = resolved
            self.chapters = items
            model?.updateSeries(resolved, chapters: items)
        }
    }

    func download(_ item: OnlineChapter, in model: LibraryModel, open: Bool) {
        guard let title else { return }
        read(item, manga: title, in: model, open: open)
    }

    func read(_ item: OnlineChapter, manga: OnlineManga, in model: LibraryModel, open: Bool = true) {
        guard !busy else { return }
        if open && model.document == nil {
            model.seriesDetail = nil
            model.openingChapter = OpeningChapter(title: item.name, series: manga.title, canCancelExtension: true)
        }
        run("Preparing chapter…") {
            defer {
                if open && model.active == nil { model.openingChapter = nil }
            }
            do {
                let client = try await self.connect()
                let saved = try await self.save(item, title: manga, api: client, in: model, open: open) { self.work = $0 }
                if let missing = saved.missingPages {
                    self.status = "\(missing) pages unavailable. Use Retry to fetch them again."
                } else { self.status = "Saved to Library" }
            } catch {
                if open && !Task.isCancelled && model.shelf != .extensions && model.seriesDetail == nil {
                    model.error = error.localizedDescription
                }
                throw error
            }
        }
    }

    func save(_ item: OnlineChapter, title: OnlineManga, api: ExtensionAPI, in model: LibraryModel,
              open: Bool = false, progress: @escaping @MainActor @Sendable (String) -> Void) async throws -> Chapter {
        let chapter = try await api.chapter(title.id, index: item.index)
        guard chapter.id == item.id, chapter.url == item.url, (1...10000).contains(chapter.pageCount) else {
            throw ReadingError("No pages found or the chapter list changed. Refresh the series and try again.")
        }
        let folder = title.folder(in: self.downloads, chapter: item)
        var saved = Chapter(url: folder, series: title.title)
        saved.title = item.name
        saved.author = title.author ?? ""
        saved.origin = title.origin(for: item)
        saved.count = chapter.pageCount
        if let origin = saved.origin, let position = model.library.importedPages?[origin] {
            saved.page = min(max(0, position), chapter.pageCount - 1)
        }
        saved.completed = model.library.onlineRead?.contains(title.origin(for: item)) == true
        saved.onlineSeries = title.seriesKey
        saved.chapterLink = item.url
        if let previous = model.library.chapters.first(where: { $0.id == saved.id }) {
            saved.page = min(previous.page, chapter.pageCount - 1)
        }
        if !model.incognito {
            Task(priority: .utility) { [seriesCovers = model.seriesCovers] in
                _ = await seriesCovers.image(for: title, api: api, keep: true)
            }
        }
        let stream = ChapterStream(saved)
        if open { model.stream = stream }
        else { model.queuedStream = stream }
        defer {
            stream.finish(in: model)
            if open { model.stream = nil }
            else { model.queuedStream = nil }
            model.invalidateFileCache()
        }
        let request = model.chapterRequest(for: saved)
        let prevPreload = saved.origin != nil && model.prevAdjacent?.targetKey == saved.origin
        let start = request?.startPage(for: saved) ?? (prevPreload ? saved.count - 1 : saved.page)
        let missing = try await api.download(chapter, manga: title.id, folder: folder, start: start,
                                             pageReady: { index, page in
            stream.receive(page, at: index, in: model)
            if let waiting = model.chapterRequest(for: stream.chapter) {
                return waiting.startPage(for: stream.chapter)
            }
            guard model.active == stream.chapter.id else { return nil }
            let current = model.page
            return (current...current + 2).first { position in
                stream.book.pages.indices.contains(position) && stream.book.pages[position].pending
            }
        }) { done in
            progress("Downloading \(done) of \(chapter.pageCount) pages…")
        }
        try Task.checkCancellation()
        if let origin = saved.origin { model.library.importedPages?.removeValue(forKey: origin) }
        if !open { model.library.add([saved]) }
        model.edit(saved.id) { itemOnDisk in
            itemOnDisk.missingPages = missing == 0 ? nil : missing
            itemOnDisk.onlineSeries = title.seriesKey
            itemOnDisk.chapterLink = item.url
        }
        return model.library.chapters.first { $0.id == saved.id } ?? saved
    }
}

extension OnlineManga {
    private func key(_ text: String) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var hex = [UInt8]()
        hex.reserveCapacity(64)
        for byte in SHA256.hash(data: Data(text.utf8)) {
            hex.append(digits[Int(byte >> 4)])
            hex.append(digits[Int(byte & 15)])
        }
        return String(decoding: hex, as: UTF8.self)
    }

    var seriesKey: String { key("\(sourceId)\n\(url)") }

    func origin(for chapter: OnlineChapter) -> URL {
        URL(string: "mihon-source://chapter/" + key("\(sourceId)\n\(url)\n\(chapter.url)"))!
    }

    func folder(in root: URL, chapter: OnlineChapter) -> URL {
        let name = String(title.prefix(50)).replacingOccurrences(of: "/", with: "-")
        let safeName = name.isEmpty || name.hasPrefix(".") || name.utf8.count > 220 ? "Manga" : name
        return root.appendingPathComponent(key("\(sourceId)\n\(url)"), isDirectory: true)
            .appendingPathComponent(safeName, isDirectory: true)
            .appendingPathComponent(key(chapter.url), isDirectory: true)
    }
}
