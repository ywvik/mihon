import Foundation

extension LibraryModel {
    var canReloadChapter: Bool {
        guard let current, !loading, reloadTask == nil else { return false }
        if stream?.chapter.id == current.id || queuedStream?.chapter.id == current.id { return false }
        return true
    }

    func reloadChapter(startingAt index: Int? = nil) {
        guard canReloadChapter, let current else { return }
        let start = index ?? page
        guard document?.pages.indices.contains(start) == true else { return }
        autoplay = false
        reloadTask = Task {
            defer { if !Task.isCancelled { reloadTask = nil } }
            do {
                let book = try await Task.detached(priority: .userInitiated) {
                    let expected = current.onlineSeries == nil ? nil : current.count
                    var loaded = try Documents.load(current.id, expectedPages: expected)
                    if expected != nil, loaded.pages.indices.contains(start) {
                        let first = loaded.pages[start]
                        if !first.isMissing && first.render(limit: 2560) == nil {
                            let marker = first.file.deletingPathExtension().appendingPathExtension("mihon-missing")
                            loaded.replace(.placeholder(marker), at: start)
                        }
                    }
                    return loaded
                }.value
                try Task.checkCancellation()
                guard active == current.id else { return }
                if current.onlineSeries != nil, book.pages.count != current.count {
                    throw ReadingError("The chapter size has changed. Open it again from Browse.")
                }
                replacePages(book, for: current.id)
                guard let key = current.onlineSeries, let origin = current.origin,
                      book.pages.contains(where: \.isMissing) else { return }
                guard !downloadedOnly else {
                    throw ReadingError("Turn off Downloaded Only to retry missing pages from the source.")
                }
                let api = try await extensions.clientForReload()
                let job = try await api.reloadSource(for: current, key: key, origin: origin)
                try Task.checkCancellation()
                guard job.manga.folder(in: extensions.downloads, chapter: job.chapter).standardizedFileURL == current.id else {
                    throw ReadingError("The download folder no longer matches this chapter. Open it again from Browse.")
                }
                let failures = try await api.download(job.chapter, manga: job.manga.id, folder: current.id,
                                                      start: start, retryStart: book.pages[start].isMissing,
                                                      pageReady: { position, result in
                    guard !Task.isCancelled, self.active == current.id,
                          self.document?.pages[position].isMissing == true, !result.isMissing else { return nil }
                    self.document?.replace(result, at: position)
                    return nil
                }) { _ in }
                try Task.checkCancellation()
                guard active == current.id else { return }
                edit(current.id) { $0.missingPages = failures > 0 ? failures : nil }
                if failures > 0 {
                    throw ReadingError(failures == 1 ? "One page is still unavailable." : "\(failures) pages are still unavailable.")
                }
                library.queue?.removeAll { $0.id == origin && $0.failure != nil }
                markLastSpread()
            } catch {
                if !Task.isCancelled && active == current.id { self.error = error.localizedDescription }
            }
        }
    }
}

private extension ExtensionAPI {
    func reloadSource(for item: Chapter, key: String, origin: URL) async throws -> DownloadJob {
        guard let manga = try await storedManga(title: item.series, key: key) else {
            throw ReadingError("Open this series in Browse to reconnect its source, then reload the chapter.")
        }
        let cached = try await chapters(manga.id, onlineFetch: false)
        func match(_ chapters: [OnlineChapter]) -> OnlineChapter? {
            chapters.first { chapter in
                (item.chapterLink == nil || item.chapterLink == chapter.url) && manga.origin(for: chapter) == origin
            }
        }
        let candidate: OnlineChapter?
        if let saved = match(cached) {
            candidate = saved
        } else {
            let refreshed = try await chapters(manga.id)
            candidate = match(refreshed)
        }
        guard let candidate else { throw ReadingError("This chapter is no longer listed by the source.") }
        let details = try await chapter(manga.id, index: candidate.index)
        guard details.url == candidate.url, details.id == candidate.id, details.pageCount == item.count,
              (1...10000).contains(details.pageCount) else {
            throw ReadingError("The source changed this chapter. Open it again from Browse to get the new version.")
        }
        return DownloadJob(manga: manga, chapter: details)
    }
}
