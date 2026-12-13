import SwiftUI

struct DownloadJob: Codable, Identifiable {
    let manga: OnlineManga
    let chapter: OnlineChapter
    var failure: String?
    var id: URL { manga.origin(for: chapter) }
}

extension LibraryModel {
    func enqueue(_ manga: OnlineManga, chapters: [OnlineChapter]) {
        var jobs = library.queue ?? []
        var existing = Set(jobs.map(\.id))
        for item in library.chapters where item.missingPages == nil {
            if let origin = item.origin, FileManager.default.fileExists(atPath: item.url.path) {
                existing.insert(origin)
            }
        }
        for chapter in chapters {
            let job = DownloadJob(manga: manga, chapter: chapter)
            if existing.insert(job.id).inserted { jobs.append(job) }
        }
        library.queue = jobs
        resumeDownloads()
    }

    func resumeDownloads() {
        guard downloadTask == nil, library.queue?.contains(where: { $0.failure == nil }) == true else { return }
        if extensions.api == nil && !extensions.busy { extensions.start() }
        downloadTask = Task {
            defer { downloadTask = nil; downloadProgress = "" }
            while extensions.api == nil && extensions.busy && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let client = extensions.api else {
                if !Task.isCancelled { error = extensions.error ?? "Start the extension helper to resume downloads." }
                return
            }
            while let job = library.queue?.first(where: { $0.failure == nil }), !Task.isCancelled {
                downloadProgress = job.chapter.name
                do {
                    let saved = try await extensions.save(job.chapter, title: job.manga, api: client, in: self) { message in
                        self.downloadProgress = "\(job.chapter.name) · \(message)"
                    }
                    if let missing = saved.missingPages { throw ReadingError("\(missing) pages unavailable.") }
                    library.queue?.removeAll { $0.id == job.id }
                } catch {
                    if Task.isCancelled { return }
                    if let index = library.queue?.firstIndex(where: { $0.id == job.id }) {
                        library.queue?[index].failure = error.localizedDescription
                    }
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

    var body: some View {
        let jobs = model.library.queue ?? []
        let running = model.downloadTask != nil
        VStack(alignment: .leading) {
            HStack {
                Text("Downloads").font(.title2.bold())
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
            if running { Text(model.downloadProgress).lineLimit(1).foregroundStyle(.secondary) }
            List(jobs) { job in
                HStack {
                    VStack(alignment: .leading) {
                        Text(job.manga.title).font(.headline)
                        Text(job.chapter.name)
                        if let message = job.failure { Text(message).foregroundStyle(.orange) }
                    }
                    Spacer()
                    Button("Move to Top") {
                        model.library.queue?.removeAll { $0.id == job.id }
                        model.library.queue?.insert(job, at: 0)
                    }.disabled(jobs.first?.id == job.id)
                    Button { model.library.queue?.removeAll { $0.id == job.id } } label: {
                        Image(systemName: "xmark.circle")
                    }.help("Remove from queue")
                }.padding(.vertical, 4)
            }.disabled(running)
            if running { Text("Pause to reorder or remove chapters.").font(.caption).foregroundStyle(.secondary) }
            else { Button("Clear Queue") { model.library.queue = [] } }
        }.padding().frame(width: 540, height: 390)
        .onChange(of: jobs.isEmpty) { if jobs.isEmpty { dismiss() } }
    }
}
