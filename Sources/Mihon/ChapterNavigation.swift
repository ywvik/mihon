import AppKit

enum ChapterEnd {
    case reading, ready, stay
}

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

extension LibraryModel {
    func chapterRequest(for chapter: Chapter) -> ChapterRequest? {
        guard let waitingForChapter, waitingForChapter.origin == chapter.origin else { return nil }
        return waitingForChapter
    }

    func sourceChapters(for key: String) -> (OnlineManga, [OnlineChapter])? {
        if let manga = extensions.title, manga.seriesKey == key, !extensions.chapters.isEmpty {
            return (manga, extensions.chapters)
        }
        if let entry = library.subscriptions?[key] { return (entry.manga, entry.chapters) }
        if let readerSource, readerSource.manga.seriesKey == key { return readerSource }
        return nil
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
            guard !incognito, !downloadedOnly, library.preferences.downloadAhead != 0,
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
            guard active == item.id else { return }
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
        prepareNextChapter()
    }

    var canStartCountdown: Bool {
        chapterEnd == .ready && readerSettings.autoNext && !autoplay && !loading &&
            reloadTask == nil && proposedChapter == nil && error == nil && current?.missingPages == nil
    }

    var automaticNextChapter: ChapterDestination? {
        guard canStartCountdown, let next = destination(1) else { return nil }
        if case .online(let job, _) = next {
            guard !incognito, library.preferences.downloadAhead != 0,
                  extensions.api != nil || extensions.runtime.installed,
                  library.queue?.contains(where: { $0.id == job.id && $0.failure != nil }) != true,
                  downloadTask != nil || library.queue?.contains(where: { $0.failure == nil }) != true else { return nil }
        }
        return next
    }

    var chapterEndMessage: String {
        guard let key = current?.sourceSeriesKey else { return "No next chapter in this series" }
        if incognito || downloadedOnly || library.preferences.downloadAhead == 0 {
            return "No next chapter downloaded"
        }
        if let next = destination(1) {
            if library.queue?.contains(where: { $0.id == next.origin && $0.failure != nil }) == true {
                return "Next chapter download failed"
            }
            if downloadTask == nil && library.queue?.contains(where: { $0.failure == nil }) == true {
                return "Downloads are paused"
            }
        }
        guard let (_, chapters) = sourceChapters(for: key) else { return "Source unavailable" }
        if chapters.first?.url == current?.chapterLink { return "You’re on the latest chapter" }
        return "No next chapter available"
    }

    func continueReading(to target: URL) {
        guard let next = automaticNextChapter, (next.origin ?? next.id) == target else { return }
        if readerLayout.layout.isStrip, let last = document?.pages.indices.last, page != last {
            recordPage(last)
        }
        changeChapter(to: next, fromPage: true)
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

    func prepareNextChapter() {
        guard !incognito, let document, let last = document.pages.last, !last.isMissing,
              visible.contains(document.pages.count - 1), let next = destination(1) else { return }
        switch next {
        case .saved(let chapter, _):
            guard preparedChapter?.id != chapter.id else { return }
            preparedChapter?.task.cancel()
            let task = Task.detached(priority: .utility) {
                let book = try chapter.loadDocument()
                try Task.checkCancellation()
                _ = await PageCache.shared.image(for: book.pages[0], limit: 2560)
                return book
            }
            preparedChapter = (chapter.id, task)
        case .online(let job, _):
            guard library.preferences.downloadAhead != 0, canPrefetch(job.manga),
                  extensions.api != nil || extensions.runtime.installed else { return }
            enqueue(job.manga, chapters: [job.chapter])
        }
    }

    func chapter(_ delta: Int, fromPage: Bool = false) {
        guard !loading else { return }
        guard let next = destination(delta) else {
            autoplay = false
            if !fromPage { NSSound.beep() }
            return
        }
        changeChapter(to: next, fromPage: fromPage)
    }

    private func changeChapter(to next: ChapterDestination, fromPage: Bool) {
        if chapterEnd == .ready { chapterEnd = .stay }
        if fromPage && readerSettings.transition {
            autoplay = false
            proposedChapter = next
        } else {
            openChapter(next)
        }
    }

    func openChapter(_ destination: ChapterDestination) {
        proposedChapter = nil
        switch destination {
        case .saved(let chapter, let previous):
            open(chapter.id, at: previous ? Int.max : 0, continuing: !previous)
        case .online(let job, let previous):
            if let saved = library.chapters.first(where: { $0.origin == job.id }),
               FileManager.default.fileExists(atPath: saved.url.path) {
                open(saved.id, at: previous ? Int.max : 0, continuing: !previous)
                return
            }
            if downloadTask == nil && library.queue?.contains(where: { $0.failure == nil }) == true {
                autoplay = false
                error = "Downloads are paused. Resume them in Downloads to continue reading."
                return
            }
            library.queue?.removeAll { $0.id == job.id && $0.failure != nil }
            waitingForChapter = ChapterRequest(origin: job.id, previous: previous)
            loading = true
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
