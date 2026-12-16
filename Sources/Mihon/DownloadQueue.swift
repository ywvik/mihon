import SwiftUI

struct DownloadJob: Codable, Identifiable {
    let manga: OnlineManga
    let chapter: OnlineChapter
    var failure: String?
    var id: URL { manga.origin(for: chapter) }
}

enum ChapterDownload {
    case unread(Int?), bookmarked, all
}

extension LibraryModel {
    func downloadAhead(after item: Chapter) {
        let count = library.preferences.downloadAhead ?? 0
        guard count > 0, !incognito, !downloadedOnly, let key = item.onlineSeries,
              let (manga, _) = sourceChapters(for: key), manga.id >= 0, canPrefetch(manga) else { return }
        let chapters = readerChapters(for: item)
        guard let position = chapters.firstIndex(where: { $0.id == item.id }) else { return }
        let next = chapters.dropFirst(position + 1).prefix(min(count, 5))
        let unread = next.compactMap { destination -> OnlineChapter? in
            guard case .online(let job, _) = destination, library.onlineRead?.contains(job.id) != true else {
                return nil
            }
            return job.chapter
        }
        if !unread.isEmpty { enqueue(manga, chapters: unread) }
    }

    private var existingDownloads: Set<URL> {
        var existing = Set((library.queue ?? []).map(\.id))
        let onDisk = existingChapterFiles
        for item in library.chapters where item.missingPages == nil {
            if let origin = item.origin, onDisk.contains(item.id) {
                existing.insert(origin)
            }
        }
        if let origin = stream?.chapter.origin { existing.insert(origin) }
        return existing
    }

    func isManagedDownload(_ chapter: Chapter) -> Bool {
        guard chapter.origin?.scheme == "mihon-source" else { return false }
        let root = extensions.downloads.standardizedFileURL.path
        let path = chapter.url.standardizedFileURL.path
        return path.hasPrefix(root + "/")
    }

    @discardableResult
    func deleteDownloads(for origins: Set<URL>) -> Int {
        guard !origins.isEmpty else { return 0 }
        let files = FileManager.default
        var deleted = 0
        var removeIDs = Set<URL>()
        for index in library.chapters.indices {
            let item = library.chapters[index]
            guard let origin = item.origin, origins.contains(origin),
                  item.id != active, item.id != stream?.chapter.id,
                  isManagedDownload(item) else { continue }
            if files.fileExists(atPath: item.url.path) {
                try? files.removeItem(at: item.url)
                deleted += 1
            }
            if item.completed {
                var readSet = library.onlineRead ?? []
                readSet.insert(origin)
                library.onlineRead = readSet
            }
            library.chapters[index].missingPages = nil
            if item.opened == nil && item.bookmarks.isEmpty {
                removeIDs.insert(item.id)
            }
        }
        if !removeIDs.isEmpty {
            library.chapters.removeAll { removeIDs.contains($0.id) }
        }
        invalidateFileCache()
        return deleted
    }

    @discardableResult
    func deleteReadDownloads() -> Int {
        let readOrigins = Set(library.chapters.compactMap { item -> URL? in
            guard item.completed, let origin = item.origin, isManagedDownload(item) else { return nil }
            return origin
        })
        return deleteDownloads(for: readOrigins)
    }

    nonisolated static func directoryBytes(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }

    func downloadCandidates(_ manga: OnlineManga, chapters: [OnlineChapter],
                            choice: ChapterDownload) -> [OnlineChapter] {
        var excluded = existingDownloads
        var completed = library.onlineRead ?? []
        if case .unread = choice {
            for item in library.chapters {
                guard let origin = item.origin else { continue }
                if item.completed { completed.insert(origin) } else { completed.remove(origin) }
            }
        }
        var candidates = [OnlineChapter]()
        for item in chapters.reversed() {
            let origin = manga.origin(for: item)
            guard excluded.insert(origin).inserted else { continue }
            switch choice {
            case .unread:
                if completed.contains(origin) { continue }
            case .bookmarked:
                if library.starredChapters?.contains(origin) != true { continue }
            case .all: break
            }
            candidates.append(item)
            if case .unread(let limit) = choice, candidates.count == limit { break }
        }
        return candidates
    }

    func enqueue(_ manga: OnlineManga, chapters: [OnlineChapter]) {
        var jobs = library.queue ?? []
        let paused = downloadTask == nil && jobs.contains { $0.failure == nil }
        var existing = existingDownloads
        for chapter in chapters {
            let job = DownloadJob(manga: manga, chapter: chapter)
            if existing.insert(job.id).inserted { jobs.append(job) }
        }
        guard jobs.count != (library.queue?.count ?? 0) else { return }
        library.queue = jobs
        if !paused { resumeDownloads() }
    }

    func resumeDownloads() {
        guard downloadTask == nil, library.queue?.contains(where: { $0.failure == nil }) == true else { return }
        if extensions.api == nil && !extensions.busy { extensions.start() }
        downloadTask = Task {
            defer {
                downloadTask = nil
                activeDownloadID = nil
                downloadProgress = ""
                if waitingForChapter != nil { cancelChapterWait() }
            }
            while extensions.api == nil && extensions.busy && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let client = extensions.api else {
                if !Task.isCancelled {
                    let message = extensions.error ?? "Start the extension helper to resume downloads."
                    error = message
                    for kind in [TransitionKind.next, .prev] {
                        if var slot = adjacentSlot(kind), slot.state == .loading {
                            slot.state = .error(message)
                            setAdjacentSlot(kind, slot)
                        }
                    }
                }
                return
            }
            while !Task.isCancelled {
                let requested = waitingForChapter.flatMap { request in
                    library.queue?.first { $0.id == request.origin && $0.failure == nil }
                } ?? adjacentPreloadOrigin().flatMap { origin in
                    library.queue?.first { $0.id == origin && $0.failure == nil }
                }
                guard let job = requested ?? library.queue?.first(where: { $0.failure == nil }) else { break }
                activeDownloadID = job.id
                downloadProgress = job.chapter.name
                do {
                    let saved = try await extensions.save(job.chapter, title: job.manga, api: client, in: self) { message in
                        self.downloadProgress = "\(job.chapter.name) · \(message)"
                    }
                    if let missing = saved.missingPages { throw ReadingError("\(missing) pages unavailable.") }
                    library.queue?.removeAll { $0.id == job.id }
                    if current?.onlineSeries == saved.onlineSeries && active != saved.id {
                        adjacentDownloadFinished(saved)
                    }
                } catch {
                    if Task.isCancelled {
                        adjacentDownloadCancelled(job.id)
                        return
                    }
                    if waitingForChapter?.origin == job.id {
                        cancelChapterWait()
                        self.error = "Could not open \(job.chapter.name). \(error.localizedDescription)"
                    }
                    if let index = library.queue?.firstIndex(where: { $0.id == job.id }) {
                        library.queue?[index].failure = error.localizedDescription
                    }
                    adjacentDownloadFailed(job.id, message: error.localizedDescription)
                }
            }
        }
    }

    func pauseDownloads() { downloadTask?.cancel() }

    func retryDownloads() {
        library.queue = library.queue?.map { DownloadJob(manga: $0.manga, chapter: $0.chapter) }
        resumeDownloads()
    }
}

struct DownloadList: View {
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss

    private func removeJob(_ job: DownloadJob) {
        if model.activeDownloadID == job.id { model.pauseDownloads() }
        model.library.queue?.removeAll { $0.id == job.id }
    }

    private func cancelManga(_ seriesKey: String) {
        let removingActive = model.library.queue?.contains { $0.id == model.activeDownloadID && $0.manga.seriesKey == seriesKey } == true
        if removingActive { model.pauseDownloads() }
        model.library.queue?.removeAll { $0.manga.seriesKey == seriesKey }
    }

    var body: some View {
        let jobs = model.library.queue ?? []
        let running = model.downloadTask != nil
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Downloads").font(.title2.bold())
                    Text(jobs.count == 1 ? "1 chapter queued" : "\(jobs.count) chapters queued")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if running {
                    Button("Pause") { model.pauseDownloads() }
                } else {
                    Button("Resume") { model.resumeDownloads() }.disabled(jobs.allSatisfy { $0.failure != nil })
                    if jobs.contains(where: { $0.failure != nil }) {
                        Button("Retry Failed") { model.retryDownloads() }
                    }
                }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if running && !model.downloadProgress.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(model.downloadProgress).font(.callout).lineLimit(1).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            List(jobs) { job in
                let isActive = running && model.activeDownloadID == job.id
                HStack(spacing: 12) {
                    MangaCover(model: model, manga: job.manga).frame(width: 34, height: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(job.manga.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(job.chapter.name).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        if isActive {
                            Text("Downloading…").font(.caption).foregroundStyle(.tint)
                        } else if let message = job.failure {
                            Text(message).font(.caption).foregroundStyle(.orange).lineLimit(2)
                        }
                    }
                    Spacer()
                    if isActive {
                        ProgressView().controlSize(.small)
                    } else {
                        Button {
                            model.library.queue?.removeAll { $0.id == job.id }
                            model.library.queue?.insert(job, at: 0)
                        } label: {
                            Image(systemName: "arrow.up.to.line")
                        }
                        .buttonStyle(.borderless)
                        .disabled(jobs.first?.id == job.id)
                        .help("Move to top")
                    }
                    Button { removeJob(job) } label: {
                        Image(systemName: "xmark.circle").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Remove from queue")
                }
                .padding(.vertical, 3)
                .contextMenu {
                    if !isActive && jobs.first?.id != job.id {
                        Button("Move to Top") {
                            model.library.queue?.removeAll { $0.id == job.id }
                            model.library.queue?.insert(job, at: 0)
                        }
                    }
                    Button("Remove Chapter", role: .destructive) { removeJob(job) }
                    Button("Cancel All for \(job.manga.title)", role: .destructive) { cancelManga(job.manga.seriesKey) }
                }
            }
            .listStyle(.inset)
            HStack {
                Button("Clear Queue", role: .destructive) {
                    model.pauseDownloads()
                    model.library.queue = []
                }
                Spacer()
            }
        }
        .padding(18)
        .frame(width: 560, height: 420)
        .onChange(of: jobs.isEmpty) { if jobs.isEmpty { dismiss() } }
    }
}
