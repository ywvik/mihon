import AppKit

struct ChapterRequest {
    let origin: URL
    let previous: Bool

    func startPage(for chapter: Chapter) -> Int {
        previous ? chapter.count - 1 : 0
    }
}

private enum ReleaseKey: Hashable {
    case number(Double)
    case title(String)
}

enum ChapterDestination: Identifiable {
    case saved(Chapter, previous: Bool)
    case online(DownloadJob, previous: Bool = false)

    var id: URL {
        switch self {
        case .saved(let chapter, _): chapter.id
        case .online(let job, _): job.id
        }
    }

    var origin: URL? {
        switch self {
        case .saved(let chapter, _): chapter.origin
        case .online(let job, _): job.id
        }
    }

    var targetKey: URL { origin ?? id }

    func isRead(in library: Library) -> Bool {
        switch self {
        case .saved(let chapter, _): chapter.completed
        case .online(let job, _): library.onlineRead?.contains(job.id) == true
        }
    }

    var title: String {
        switch self {
        case .saved(let chapter, _): chapter.title
        case .online(let job, _): job.chapter.name
        }
    }
}

enum AdjacentState: Equatable {
    case wait
    case loading
    case loaded(Chapter, Document)
    case error(String)

    var loadState: TransitionLoadState {
        switch self {
        case .wait: .wait
        case .loading: .loading
        case .loaded: .loaded
        case .error(let message): .error(message)
        }
    }

    var chapter: Chapter? {
        if case .loaded(let chapter, _) = self { return chapter }
        return nil
    }

    var document: Document? {
        if case .loaded(_, let book) = self { return book }
        return nil
    }

    var isLoaded: Bool {
        if case .loaded = self { return true }
        return false
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.wait, .wait), (.loading, .loading): true
        case (.loaded(let lc, let ld), .loaded(let rc, let rd)):
            lc.id == rc.id && ld.revision == rd.revision
        case (.error(let l), .error(let r)): l == r
        default: false
        }
    }
}

struct AdjacentChapter {
    var destination: ChapterDestination
    var state: AdjacentState = .wait
    var task: Task<Void, Never>?

    var targetKey: URL { destination.targetKey }
}

enum PagerSlide: Equatable {
    case spread(chapterID: URL, pages: [Int], secondHalf: Bool)
    case transition(TransitionKind, fromID: URL, toID: URL?)
}

extension LibraryModel {
    func chapterRequest(for chapter: Chapter) -> ChapterRequest? {
        guard let waitingForChapter, waitingForChapter.origin == chapter.origin else { return nil }
        return waitingForChapter
    }

    func adjacentSlot(_ kind: TransitionKind) -> AdjacentChapter? {
        kind == .prev ? prevAdjacent : nextAdjacent
    }

    func setAdjacentSlot(_ kind: TransitionKind, _ slot: AdjacentChapter?) {
        if kind == .prev { prevAdjacent = slot } else { nextAdjacent = slot }
    }

    func sourceChapters(for key: String) -> (OnlineManga, [OnlineChapter])? {
        if let manga = extensions.title, manga.seriesKey == key, !extensions.chapters.isEmpty {
            return (manga, extensions.chapters)
        }
        if let entry = library.subscriptions?[key] { return (entry.manga, entry.chapters) }
        if let readerSource, readerSource.manga.seriesKey == key { return readerSource }
        return nil
    }

    private func onlineMetadata(for chapter: Chapter) -> OnlineChapter? {
        guard let key = chapter.onlineSeries, let link = chapter.chapterLink,
              let (_, chapters) = sourceChapters(for: key) else { return nil }
        return chapters.first { $0.url == link }
    }

    func chapterInfo(for chapter: Chapter) -> ChapterInfo {
        let online = onlineMetadata(for: chapter)
        let streaming = stream?.chapter.id == chapter.id || queuedStream?.chapter.id == chapter.id
        let downloaded = chapter.missingPages == nil && !streaming
        return ChapterInfo(
            id: chapter.id,
            name: chapter.title,
            scanlator: online?.scanlator,
            number: online?.number,
            downloaded: downloaded
        )
    }

    func chapterInfo(for destination: ChapterDestination) -> ChapterInfo {
        switch destination {
        case .saved(let chapter, _):
            return chapterInfo(for: chapter)
        case .online(let job, _):
            let saved = library.chapters.first {
                $0.origin == job.id && $0.missingPages == nil && FileManager.default.fileExists(atPath: $0.url.path)
            }
            return ChapterInfo(
                id: job.id,
                name: job.chapter.name,
                scanlator: job.chapter.scanlator,
                number: job.chapter.number,
                downloaded: saved != nil
            )
        }
    }

    func chapterTransition(for kind: TransitionKind) -> ChapterTransition? {
        guard let current else { return nil }
        let fromInfo = chapterInfo(for: current)
        let slot = adjacentSlot(kind)
        let toInfo = slot.map { chapterInfo(for: $0.destination) }
        let loadState: TransitionLoadState
        if let slot {
            loadState = slot.state.loadState
        } else if kind == .next && sourceRestoreTask != nil {
            loadState = .loading
        } else {
            loadState = .wait
        }
        let manualLoad: Bool
        if let slot, case .online = slot.destination, slot.state == .wait {
            manualLoad = !canAutoPreloadOnline(slot.destination)
        } else {
            manualLoad = false
        }
        return kind == .prev
            ? .prev(from: fromInfo, to: toInfo, state: loadState, manualLoad: manualLoad)
            : .next(from: fromInfo, to: toInfo, state: loadState, manualLoad: manualLoad)
    }

    func canAutoPreloadOnline(_ destination: ChapterDestination) -> Bool {
        guard case .online(let job, _) = destination else { return true }
        return !incognito && !downloadedOnly && library.preferences.downloadAhead != 0
            && canPrefetch(job.manga) && (extensions.api != nil || extensions.runtime.installed)
    }

    func restoreReaderSource(for item: Chapter, refresh: Bool = false) async throws {
        guard active == item.id, let key = item.sourceSeriesKey, let origin = item.origin else { return }
        func match(_ manga: OnlineManga, _ chapters: [OnlineChapter]) -> OnlineChapter? {
            chapters.first { chapter in
                (item.chapterLink == nil || item.chapterLink == chapter.url) && manga.origin(for: chapter) == origin
            }
        }

        let selected: OnlineChapter
        if !refresh, let (manga, chapters) = sourceChapters(for: key), let saved = match(manga, chapters) {
            selected = saved
        } else {
            guard !incognito, !downloadedOnly,
                  extensions.api != nil || extensions.runtime.installed else { return }
            let api = try await extensions.readerClient()
            guard let manga = try await api.storedManga(title: item.series, key: key) else {
                throw ReadingError("Open this series in Browse to reconnect its source.")
            }
            let chapters: [OnlineChapter]
            let cached = refresh ? [] : try await api.chapters(manga.id, onlineFetch: false)
            if let saved = match(manga, cached), cached.first?.url != saved.url {
                chapters = cached
                selected = saved
            } else {
                // The last cached release may have a successor on the source now.
                chapters = try await api.chapters(manga.id)
                guard let remote = match(manga, chapters) else {
                    throw ReadingError("This chapter is no longer listed by the source.")
                }
                selected = remote
            }
            try Task.checkCancellation()
            guard current?.sourceSeriesKey == key else { return }
            if library.subscriptions?[key] != nil {
                updateSeries(manga, chapters: chapters)
            } else {
                if extensions.title?.seriesKey == key { extensions.chapters = chapters }
                readerSource = (manga, chapters)
            }
        }

        if item.onlineSeries == nil || item.chapterLink == nil {
            edit(item.id) { chapter in
                chapter.onlineSeries = key
                chapter.chapterLink = selected.url
            }
        }
        if refresh, case .online(let job, _) = destination(1) {
            library.queue?.removeAll { $0.id == job.id && $0.failure != nil }
        }
        syncAdjacentChapters()
        preloadNextAfterLoad()
        preloadNextIfNearEnd()
    }

    func startSourceRestoreIfNeeded(for item: Chapter) {
        sourceRestoreTask?.cancel()
        sourceRestoreTask = nil
        guard let key = item.sourceSeriesKey, !incognito, !downloadedOnly,
              extensions.api != nil || extensions.runtime.installed else { return }
        let needsRestore = item.onlineSeries == nil || item.chapterLink == nil || sourceChapters(for: key) == nil
        guard needsRestore else { return }
        sourceRestoreTask = Task { [weak self] in
            defer { self?.sourceRestoreTask = nil }
            try? await self?.restoreReaderSource(for: item)
        }
    }

    func readerChapters(for item: Chapter) -> [ChapterDestination] {
        let skipRead = library.preferences.skipCompleted == true
        let skipDuplicates = readerSettings.skipDuplicates
        guard let key = item.onlineSeries, let link = item.chapterLink,
              let (manga, chapters) = sourceChapters(for: key),
              let selected = chapters.first(where: { $0.url == link }) else {
            return series.compactMap { chapter in
                if chapter.id != item.id {
                    if skipRead && chapter.completed { return nil }
                    if skipDuplicates && chapter.title == item.title { return nil }
                }
                return .saved(chapter, previous: false)
            }
        }

        let options = library.readerOptions(for: key)
        let local = library.chaptersByOrigin
        let filtered = options.filtered(chapters, query: "", manga: manga, local: local,
                                        completed: library.onlineRead ?? [], stars: library.starredChapters ?? [],
                                        keeping: link, skipRead: skipRead)
        var links = Set<String>()
        var destinations = [ChapterDestination]()
        var releases = [ReleaseKey: (index: Int, chapter: OnlineChapter)]()
        for chapter in options.readingOrder(filtered) where links.insert(chapter.url).inserted {
            let job = DownloadJob(manga: manga, chapter: chapter)
            let target: ChapterDestination
            if chapter.url == link {
                target = .saved(item, previous: false)
            } else if let saved = local[job.id], FileManager.default.fileExists(atPath: saved.url.path) {
                target = .saved(saved, previous: false)
            } else if !downloadedOnly && manga.id >= 0 {
                target = .online(job)
            } else {
                continue
            }
            if skipDuplicates {
                let release = chapter.number.map(ReleaseKey.number) ?? .title(chapter.name)
                if let existing = releases[release] {
                    let sameGroup = chapter.scanlator == selected.scanlator
                    let switchGroup = existing.chapter.scanlator != selected.scanlator && sameGroup
                    if chapter.url == link || (existing.chapter.url != link && switchGroup) {
                        releases[release] = (existing.index, chapter)
                        destinations[existing.index] = target
                    }
                    continue
                }
                releases[release] = (destinations.count, chapter)
            }
            destinations.append(target)
        }
        return destinations
    }

    func destination(_ delta: Int) -> ChapterDestination? {
        guard let current else { return nil }
        let candidates = readerChapters(for: current)
        guard let index = candidates.firstIndex(where: { $0.id == current.id }),
              candidates.indices.contains(index + delta) else { return nil }
        switch candidates[index + delta] {
        case .saved(let chapter, _): return .saved(chapter, previous: delta < 0)
        case .online(let job, _): return .online(job, previous: delta < 0)
        }
    }

    func canPrefetch(_ manga: OnlineManga) -> Bool {
        // A background download would remove the very chapter we plan to open.
        library.readerOptions(for: manga.seriesKey).downloaded != .no
    }

    func syncAdjacentChapters() {
        syncAdjacent(.prev)
        syncAdjacent(.next)
    }

    private func syncAdjacent(_ kind: TransitionKind) {
        let target = destination(kind == .prev ? -1 : 1)
        let existing = adjacentSlot(kind)
        guard let target else {
            existing?.task?.cancel()
            setAdjacentSlot(kind, nil)
            return
        }
        if var slot = existing, slot.targetKey == target.targetKey {
            let wasOnline: Bool
            if case .online = slot.destination { wasOnline = true } else { wasOnline = false }
            slot.destination = target
            if case .saved(let saved, _) = target {
                if case .loaded(_, let book) = slot.state {
                    slot.state = .loaded(saved, book)
                } else if wasOnline && slot.state == .loading {
                    setAdjacentSlot(kind, slot)
                    loadSavedAdjacent(saved, kind: kind)
                    return
                }
            }
            setAdjacentSlot(kind, slot)
            return
        }

        existing?.task?.cancel()
        var slot = AdjacentChapter(destination: target)
        if case .online(let job, _) = target {
            if let live = [queuedStream, stream].compactMap({ $0 }).first(where: { $0.chapter.origin == job.id }) {
                let entry = kind == .prev ? live.chapter.count - 1 : 0
                if live.book.pages.indices.contains(entry), !live.book.pages[entry].pending, live.hasReadyPage {
                    slot.state = .loaded(live.chapter, live.book)
                } else {
                    slot.state = .loading
                }
            } else if let queued = library.queue?.first(where: { $0.id == job.id }) {
                if let failure = queued.failure {
                    slot.state = .error(failure)
                } else if downloadTask != nil {
                    slot.state = .loading
                }
            }
        }
        setAdjacentSlot(kind, slot)
    }

    func preloadNextAfterLoad() {
        guard let slot = nextAdjacent, case .saved = slot.destination else { return }
        preloadAdjacent(.next)
    }

    func preloadNextIfNearEnd() {
        guard let document, let last = visible.max() ?? (document.pages.indices.contains(page) ? page : nil),
              document.pages.count - (last + 1) < 5 else { return }
        syncAdjacent(.next)
        guard let slot = nextAdjacent else { return }
        if case .online = slot.destination {
            guard canAutoPreloadOnline(slot.destination) else { return }
            if let lastPage = document.pages.last, lastPage.pending { return }
        }
        preloadAdjacent(.next)
    }

    func preloadAdjacent(_ kind: TransitionKind, force: Bool = false) {
        syncAdjacent(kind)
        guard var slot = adjacentSlot(kind) else { return }
        switch slot.state {
        case .loaded, .loading:
            return
        case .error:
            guard force else { return }
        case .wait:
            break
        }

        switch slot.destination {
        case .saved(let chapter, _):
            loadSavedAdjacent(chapter, kind: kind)
        case .online(let job, _):
            if let saved = library.chapters.first(where: {
                $0.origin == job.id && FileManager.default.fileExists(atPath: $0.url.path)
            }) {
                slot.destination = .saved(saved, previous: kind == .prev)
                setAdjacentSlot(kind, slot)
                loadSavedAdjacent(saved, kind: kind)
                return
            }
            if !force && !canAutoPreloadOnline(slot.destination) { return }
            guard extensions.api != nil || extensions.runtime.installed else {
                if force {
                    slot.state = .error("Start the extension helper to load online chapters.")
                    setAdjacentSlot(kind, slot)
                }
                return
            }
            let paused = downloadTask == nil && library.queue?.contains(where: { $0.failure == nil }) == true
            if paused && !force {
                slot.state = .error("Downloads are paused.")
                setAdjacentSlot(kind, slot)
                return
            }
            if force {
                library.queue?.removeAll { $0.id == job.id && $0.failure != nil }
            } else if let failure = library.queue?.first(where: { $0.id == job.id })?.failure {
                slot.state = .error(failure)
                setAdjacentSlot(kind, slot)
                return
            }
            slot.state = .loading
            setAdjacentSlot(kind, slot)
            if let live = [queuedStream, stream].compactMap({ $0 }).first(where: { $0.chapter.origin == job.id }) {
                streamDidUpdate(live)
                return
            }
            enqueue(job.manga, chapters: [job.chapter])
            if force && downloadTask == nil { resumeDownloads() }
        }
    }

    private func loadSavedAdjacent(_ chapter: Chapter, kind: TransitionKind) {
        guard var slot = adjacentSlot(kind) else { return }
        let key = slot.targetKey
        slot.task?.cancel()
        slot.state = .loading
        let work = Task { [weak self] in
            do {
                let book = try await Task.detached(priority: .utility) {
                    let loaded = try chapter.loadDocument()
                    try Task.checkCancellation()
                    let previewIndex = kind == .prev ? loaded.pages.count - 1 : 0
                    if loaded.pages.indices.contains(previewIndex) {
                        _ = await PageCache.shared.image(for: loaded.pages[previewIndex], limit: 2560)
                    }
                    return loaded
                }.value
                guard !Task.isCancelled, let self, var currentSlot = self.adjacentSlot(kind),
                      currentSlot.targetKey == key else { return }
                currentSlot.task = nil
                currentSlot.state = .loaded(chapter, book)
                self.setAdjacentSlot(kind, currentSlot)
            } catch {
                guard !Task.isCancelled, let self, var currentSlot = self.adjacentSlot(kind),
                      currentSlot.targetKey == key else { return }
                currentSlot.task = nil
                currentSlot.state = .error(error.localizedDescription)
                self.setAdjacentSlot(kind, currentSlot)
            }
        }
        slot.task = work
        setAdjacentSlot(kind, slot)
    }

    func onTransitionViewed(_ kind: TransitionKind) {
        syncAdjacent(kind)
        if let slot = adjacentSlot(kind) {
            preloadAdjacent(kind)
            _ = slot
        } else if kind == .next {
            if immersive { immersive = false }
            if let current, current.sourceSeriesKey != nil, sourceRestoreTask == nil, !incognito, !downloadedOnly,
               extensions.api != nil || extensions.runtime.installed,
               sourceChapters(for: current.sourceSeriesKey!) == nil {
                startSourceRestoreIfNeeded(for: current)
            }
        }
    }

    func retryAdjacent(_ kind: TransitionKind) {
        preloadAdjacent(kind, force: true)
    }

    func streamDidUpdate(_ live: ChapterStream) {
        guard let origin = live.chapter.origin else { return }
        for kind in [TransitionKind.next, .prev] {
            guard var slot = adjacentSlot(kind), slot.targetKey == origin else { continue }
            let entry = kind == .prev ? live.chapter.count - 1 : 0
            guard live.book.pages.indices.contains(entry), !live.book.pages[entry].pending, live.hasReadyPage else {
                continue
            }
            let wasLoaded = slot.state.isLoaded
            slot.state = .loaded(live.chapter, live.book)
            setAdjacentSlot(kind, slot)
            if !wasLoaded {
                let firstPage = live.book.pages[entry]
                Task.detached(priority: .utility) {
                    _ = await PageCache.shared.image(for: firstPage, limit: 2560)
                }
            }
        }
    }

    func adjacentDownloadFinished(_ saved: Chapter) {
        guard let origin = saved.origin else { return }
        for kind in [TransitionKind.next, .prev] {
            guard var slot = adjacentSlot(kind), slot.targetKey == origin else { continue }
            slot.destination = .saved(saved, previous: kind == .prev)
            if case .loaded(_, let book) = slot.state, !book.pages.contains(where: \.pending) {
                slot.state = .loaded(saved, book)
                setAdjacentSlot(kind, slot)
            } else {
                setAdjacentSlot(kind, slot)
                loadSavedAdjacent(saved, kind: kind)
            }
        }
    }

    func adjacentDownloadFailed(_ origin: URL, message: String) {
        for kind in [TransitionKind.next, .prev] {
            guard var slot = adjacentSlot(kind), slot.targetKey == origin else { continue }
            slot.state = .error(message)
            setAdjacentSlot(kind, slot)
        }
    }

    func adjacentDownloadCancelled(_ origin: URL) {
        for kind in [TransitionKind.next, .prev] {
            guard var slot = adjacentSlot(kind), slot.targetKey == origin, slot.state == .loading else { continue }
            slot.state = .wait
            setAdjacentSlot(kind, slot)
        }
    }

    func adjacentPreloadOrigin() -> URL? {
        if let next = nextAdjacent, next.state == .loading { return next.targetKey }
        if let prev = prevAdjacent, prev.state == .loading { return prev.targetKey }
        return nil
    }

    func activateAdjacent(_ kind: TransitionKind, atPage targetPage: Int? = nil, keepZoom: Bool) {
        guard let curr = current, let currBook = document,
              let slot = adjacentSlot(kind), case .loaded(let target, let targetBook) = slot.state else { return }

        if let live = [queuedStream, stream].compactMap({ $0 }).first(where: { $0.chapter.id == target.id }) {
            live.adoptIntoReader(in: self)
        } else if !library.chapters.contains(where: { $0.id == target.id }) {
            library.add([target])
        }

        let start = min(max(0, targetPage ?? (kind == .prev ? targetBook.pages.count - 1 : 0)),
                        max(0, targetBook.pages.count - 1))

        if kind == .next && !incognito && curr.missingPages == nil {
            edit(curr.id) { chapter in
                chapter.record(page: currBook.pages.count - 1, count: currBook.pages.count)
            }
        }
        let refreshedCurr = library.chapters.first(where: { $0.id == curr.id }) ?? curr

        if kind == .next {
            prevAdjacent?.task?.cancel()
            prevAdjacent = AdjacentChapter(destination: .saved(refreshedCurr, previous: true),
                                           state: .loaded(refreshedCurr, currBook))
            nextAdjacent = nil
        } else {
            nextAdjacent?.task?.cancel()
            nextAdjacent = AdjacentChapter(destination: .saved(refreshedCurr, previous: false),
                                           state: .loaded(refreshedCurr, currBook))
            prevAdjacent = nil
        }

        viewerTransition = nil
        lastTurnDirection = kind == .next ? 1 : -1
        reloadTask?.cancel()
        reloadTask = nil
        document = targetBook
        active = target.id
        secondHalf = kind == .prev && targetPage == nil && splits(start)
        if !keepZoom { zoom = 1 }
        if kind == .prev { autoplay = false }
        privatePage = incognito ? start : nil

        edit(target.id) { chapter in
            let fields = targetBook.metadata
            if let title = fields["Title"] {
                chapter.title = fields["Number"].map { "\($0) · \(title)" } ?? title
            }
            chapter.author = fields["Writer"] ?? chapter.author
            chapter.series = fields["Series"] ?? chapter.series
            chapter.bookmarks = chapter.bookmarks.filter { $0 < targetBook.pages.count }
            chapter.count = targetBook.pages.count
            chapter.page = min(chapter.page, chapter.count - 1)
            if !incognito { chapter.record(page: start, count: chapter.count) }
        }
        markLastSpread()
        syncAdjacentChapters()
        if let updated = library.chapters.first(where: { $0.id == target.id }) {
            if let key = updated.sourceSeriesKey, sourceChapters(for: key) == nil, sourceRestoreTask == nil {
                startSourceRestoreIfNeeded(for: updated)
            }
            downloadAhead(after: updated)
        }
        preloadNextAfterLoad()
        preloadNextIfNearEnd()
    }

    private func spreads(for book: Document) -> Spreads {
        if readerLayout.layout != .double { return book.single }
        return readerLayout.soloCover ? book.coverFirst : book.pairs
    }

    private func splits(_ index: Int, in book: Document) -> Bool {
        guard !readerLayout.layout.isStrip, readerSettings.paged.wide == .split,
              book.pages.indices.contains(index) else { return false }
        let size = book.pages[index].size
        return size.width > size.height
    }

    func pagerSlide(offset: Int) -> PagerSlide? {
        guard let current, let document, !readerLayout.layout.isStrip else { return nil }
        if offset == 0 {
            if let kind = viewerTransition {
                return .transition(kind, fromID: current.id, toID: adjacentSlot(kind)?.destination.id)
            }
            return .spread(chapterID: current.id, pages: visible, secondHalf: secondHalf)
        }
        let forward = offset > 0
        if let kind = viewerTransition {
            switch (kind, forward) {
            case (.next, false):
                let last = document.pages.count - 1
                return .spread(chapterID: current.id,
                               pages: spreads.displayed(at: last, rtl: readerLayout.reversed),
                               secondHalf: splits(last))
            case (.next, true):
                guard case .loaded(let nextChapter, let nextBook) = nextAdjacent?.state else { return nil }
                let pages = spreads(for: nextBook).displayed(at: 0, rtl: readerLayout.reversed)
                return .spread(chapterID: nextChapter.id, pages: pages, secondHalf: false)
            case (.prev, true):
                let pages = spreads.displayed(at: 0, rtl: readerLayout.reversed)
                return .spread(chapterID: current.id, pages: pages, secondHalf: false)
            case (.prev, false):
                guard case .loaded(let prevChapter, let prevBook) = prevAdjacent?.state else { return nil }
                let last = prevBook.pages.count - 1
                let pages = spreads(for: prevBook).displayed(at: last, rtl: readerLayout.reversed)
                return .spread(chapterID: prevChapter.id, pages: pages, secondHalf: splits(last, in: prevBook))
            }
        }

        if splits(page), secondHalf == !forward {
            return .spread(chapterID: current.id, pages: visible, secondHalf: !secondHalf)
        }
        if let targetPage = spreads.turn(from: page, by: forward ? 1 : -1) {
            let pages = spreads.displayed(at: targetPage, rtl: readerLayout.reversed)
            return .spread(chapterID: current.id, pages: pages, secondHalf: !forward && splits(targetPage))
        }

        let kind: TransitionKind = forward ? .next : .prev
        let slot = adjacentSlot(kind)
        let loaded = slot?.state.isLoaded == true
        let gap = chapterTransition(for: kind)?.gap ?? 0
        if readerSettings.alwaysShowTransition || gap > 0 || !loaded {
            return .transition(kind, fromID: current.id, toID: slot?.destination.id)
        }
        guard case .loaded(let adjChapter, let adjBook) = slot?.state else { return nil }
        let targetPage = forward ? 0 : adjBook.pages.count - 1
        let pages = spreads(for: adjBook).displayed(at: targetPage, rtl: readerLayout.reversed)
        return .spread(chapterID: adjChapter.id, pages: pages, secondHalf: !forward && splits(targetPage, in: adjBook))
    }

    func activateAdjacentFromStrip(chapterID: URL, page index: Int) {
        if let next = nextAdjacent, case .loaded(let chapter, _) = next.state, chapter.id == chapterID {
            activateAdjacent(.next, atPage: index, keepZoom: true)
        } else if let prev = prevAdjacent, case .loaded(let chapter, _) = prev.state, chapter.id == chapterID {
            activateAdjacent(.prev, atPage: index, keepZoom: true)
        }
    }

    func chapter(_ delta: Int) {
        guard !loading else { return }
        guard let next = destination(delta) else {
            autoplay = false
            NSSound.beep()
            return
        }
        let kind: TransitionKind = delta > 0 ? .next : .prev
        if let slot = adjacentSlot(kind), slot.targetKey == next.targetKey,
           case .loaded(let target, _) = slot.state {
            if let live = [queuedStream, stream].compactMap({ $0 }).first(where: { $0.chapter.id == target.id }) {
                live.adoptIntoReader(in: self)
            }
        }
        openChapter(next)
    }

    func openChapter(_ destination: ChapterDestination) {
        switch destination {
        case .saved(let chapter, _):
            open(chapter.id, at: 0, continuing: false)
        case .online(let job, _):
            if let saved = library.chapters.first(where: { $0.origin == job.id }),
               FileManager.default.fileExists(atPath: saved.url.path) {
                open(saved.id, at: 0, continuing: false)
                return
            }
            if downloadTask == nil && library.queue?.contains(where: { $0.failure == nil }) == true {
                autoplay = false
                error = "Downloads are paused. Resume them in Downloads to continue reading."
                return
            }
            library.queue?.removeAll { $0.id == job.id && $0.failure != nil }
            waitingForChapter = ChapterRequest(origin: job.id, previous: false)
            loading = true
            autoplay = false
            enqueue(job.manga, chapters: [job.chapter])
            if queuedStream?.chapter.origin == job.id { queuedStream?.presentIfReady(in: self) }
        }
    }

    func cancelChapterWait() {
        waitingForChapter = nil
        autoplay = false
        loading = false
    }
}

extension Chapter {
    func loadDocument() throws -> Document {
        let expected = onlineSeries != nil && missingPages != nil ? count : nil
        return try Documents.load(id, expectedPages: expected)
    }
}
