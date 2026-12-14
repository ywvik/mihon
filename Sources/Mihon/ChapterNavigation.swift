import AppKit

enum ChapterDestination {
    case saved(Chapter, previous: Bool)
    case online(DownloadJob)

    var id: URL {
        switch self {
        case .saved(let chapter, _): chapter.id
        case .online(let job): job.id
        }
    }

    var title: String {
        switch self {
        case .saved(let chapter, _): chapter.title
        case .online(let job): job.chapter.name
        }
    }
}

extension LibraryModel {
    func sourceChapters(for key: String) -> (OnlineManga, [OnlineChapter])? {
        if let manga = extensions.title, manga.seriesKey == key, !extensions.chapters.isEmpty {
            return (manga, extensions.chapters)
        }
        guard let entry = library.subscriptions?[key] else { return nil }
        return (entry.manga, entry.chapters)
    }

    func destination(_ delta: Int) -> ChapterDestination? {
        guard let current else { return nil }
        let skipRead = library.preferences.skipCompleted == true
        let skipDuplicates = readerSettings.skipDuplicates
        if delta == 1, let key = current.onlineSeries, let link = current.chapterLink,
           let (manga, chapters) = sourceChapters(for: key),
           let position = chapters.firstIndex(where: { $0.url == link }) {
            // Sources list newest first. A downloaded chapter further ahead must not hide a gap.
            for item in chapters[..<position].reversed() {
                if item.url == link || (skipDuplicates && item.name == current.title) { continue }
                let job = DownloadJob(manga: manga, chapter: item)
                let origin = job.id
                let saved = library.chapters.first { $0.origin == origin }
                if skipRead && (saved?.completed ?? (library.onlineRead?.contains(origin) == true)) { continue }
                if let saved, FileManager.default.fileExists(atPath: saved.url.path) {
                    return .saved(saved, previous: false)
                }
                if !downloadedOnly && manga.id >= 0 { return .online(job) }
            }
            return nil
        }

        let candidates = series.filter { chapter in
            if chapter.id == current.id { return true }
            if skipRead && chapter.completed { return false }
            return !skipDuplicates || chapter.title != current.title
        }
        guard let index = candidates.firstIndex(where: { $0.id == current.id }),
              candidates.indices.contains(index + delta) else { return nil }
        return .saved(candidates[index + delta], previous: delta < 0)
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
        case .online(let job):
            guard library.preferences.downloadAhead != 0,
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
        case .online(let job):
            if let saved = library.chapters.first(where: { $0.origin == job.id }),
               FileManager.default.fileExists(atPath: saved.url.path) {
                open(saved.id, at: 0, continuing: true)
                return
            }
            if downloadTask == nil && library.queue?.contains(where: { $0.failure == nil }) == true {
                autoplay = false
                error = "Downloads are paused. Resume them in Downloads to continue reading."
                return
            }
            library.queue?.removeAll { $0.id == job.id && $0.failure != nil }
            waitingForChapter = job.id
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
