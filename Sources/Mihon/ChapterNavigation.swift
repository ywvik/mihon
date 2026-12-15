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
        guard let entry = library.subscriptions?[key] else { return nil }
        return (entry.manga, entry.chapters)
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
