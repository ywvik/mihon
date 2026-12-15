import SwiftUI

struct ChapterList: View {
    @Bindable var model: LibraryModel
    let manga: OnlineManga
    let chapters: [OnlineChapter]
    @State private var query = ""
    @State private var settings = false
    @State private var pendingDownloads = [OnlineChapter]()
    @State private var nothingToDownload = false
    @State private var selection = Set<Int>()
    @State private var confirmBatch = false

    var body: some View {
        let local = model.library.chaptersByOrigin
        let queued = Set((model.library.queue ?? []).map(\.id))
        let groups = Set(chapters.compactMap(\.scanlator)).filter { !$0.isEmpty }.sorted()
        let stars = model.library.starredChapters ?? []
        let completed = model.library.onlineRead ?? []
        let options = model.library.options(for: manga.seriesKey)
        let filtered = options.filtered(chapters, query: query, manga: manga,
                                        local: local, completed: completed, stars: stars)
        let batch = selection.isEmpty ? filtered : filtered.filter { selection.contains($0.id) }
        return VStack {
            HStack(spacing: 16) {
                MangaCover(model: model, manga: manga).frame(width: 78)
                VStack(alignment: .leading, spacing: 6) {
                    if let author = manga.author, !author.isEmpty {
                        Text(author).font(.headline).lineLimit(1)
                    }
                    if let description = manga.description, !description.isEmpty {
                        Text(description).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                    }
                    if !chapters.isEmpty {
                        startReading(local: local, completed: completed, queued: queued)
                            .padding(.top, 2)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.bottom, 8)
            HStack {
                let filter = chapters.count == 1 ? "Filter 1 chapter" : "Filter \(chapters.count) chapters"
                TextField(filter, text: $query).textFieldStyle(.roundedBorder)
                if options.hasFilters || !query.isEmpty {
                    Text("\(filtered.count) of \(chapters.count)").foregroundStyle(.secondary)
                    Button(action: clearFilters) { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).help("Clear filters and search")
                }
                Button { settings = true } label: {
                    Image(systemName: options.hasFilters
                          ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .help("Filter, sort and display chapters")
                .popover(isPresented: $settings) {
                    ChapterSettings(model: model, series: manga.seriesKey, groups: groups)
                }
                if manga.id >= 0 { downloadMenu(batch) }
                Menu(selection.isEmpty ? "Actions" : "\(batch.count) selected") {
                    Button("Select All") { selection = Set(filtered.map(\.id)) }
                    Button("Invert Selection") { selection = Set(filtered.map(\.id)).subtracting(selection) }
                    Button("Clear Selection") { selection.removeAll() }.disabled(selection.isEmpty)
                    Divider()
                    Button("Mark \(batch.count) as Read") { mark(batch, read: true) }
                    Button("Mark \(batch.count) as Unread") { mark(batch, read: false) }
                    Button("Bookmark Chapters") {
                        model.library.starredChapters = stars.union(batch.map(manga.origin))
                        selection.removeAll()
                    }
                    Button("Remove Bookmarks") {
                        model.library.starredChapters = stars.subtracting(batch.map(manga.origin))
                        selection.removeAll()
                    }
                }.fixedSize().disabled(filtered.isEmpty)
            }
            if filtered.isEmpty {
                if model.extensions.busy { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
                else if chapters.isEmpty {
                    ContentUnavailableView {
                        Label("No chapters available", systemImage: "book.closed")
                    } actions: {
                        Button("Try Again") {
                            if model.seriesDetail != nil { model.checkUpdates(only: manga.seriesKey) }
                            else { model.extensions.select(manga, in: model) }
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView {
                        Label("No matching chapters", systemImage: "magnifyingglass")
                    } actions: { Button("Clear Filters") { clearFilters() } }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(options.ordered(filtered)) { chapter in
                            let origin = manga.origin(for: chapter)
                            let saved = local[origin]
                            row(chapter, origin: origin, saved: saved, queued: queued.contains(origin),
                                read: saved?.completed ?? completed.contains(origin), starred: stars.contains(origin),
                                options: options)
                            Divider()
                        }
                    }.padding(.horizontal, 6)
                }
            }
        }
        .onChange(of: filtered.map(\.id)) { selection.formIntersection(filtered.map(\.id)) }
        .confirmationDialog(downloadPrompt, isPresented: $confirmBatch, titleVisibility: .visible) {
            Button("Download") { queue(pendingDownloads) }
        } message: { Text("Chapters will download in reading order.") }
        .alert("Nothing to Download", isPresented: $nothingToDownload) {
            Button("OK") {}
        } message: {
            Text("No matching chapters need downloading. Check your filters and selection.")
        }
    }

    private var downloadPrompt: String {
        pendingDownloads.count == 1 ? "Download this chapter?" : "Download \(pendingDownloads.count) chapters?"
    }

    private func downloadMenu(_ batch: [OnlineChapter]) -> some View {
        Menu {
            Button("Next Unread Chapter") { request(.unread(1), from: batch) }
            ForEach([5, 10, 25], id: \.self) { limit in
                Button("Next \(limit) Unread Chapters…") { request(.unread(limit), from: batch) }
            }
            Divider()
            Button("Unread Chapters…") { request(.unread(nil), from: batch) }
            Button("Bookmarked Chapters…") { request(.bookmarked, from: batch) }
            Button(selection.isEmpty ? "All Shown Chapters…" : "Selected Chapters…") {
                request(.all, from: batch)
            }
        } label: { Image(systemName: "arrow.down.circle") }
        .fixedSize()
        .disabled(batch.isEmpty)
        .help("Download selected or visible chapters")
    }

    private func request(_ choice: ChapterDownload, from batch: [OnlineChapter]) {
        let candidates = model.downloadCandidates(manga, chapters: batch, choice: choice)
        if candidates.isEmpty {
            nothingToDownload = true
        } else if case .unread(1) = choice {
            queue(candidates)
        } else {
            pendingDownloads = candidates
            confirmBatch = true
        }
    }

    private func queue(_ items: [OnlineChapter]) {
        model.enqueue(manga, chapters: items)
        selection.removeAll()
    }

    @ViewBuilder
    private func startReading(local: [URL: Chapter], completed: Set<URL>, queued: Set<URL>) -> some View {
        let key = manga.seriesKey
        let options = model.library.readerOptions(for: key)
        let eligible = options.filtered(chapters, query: "", manga: manga, local: local,
                                        completed: completed, stars: model.library.starredChapters ?? [])
        let links = Set(eligible.map(\.url))
        let latest = local.values.filter { item in
            item.onlineSeries == key && item.opened != nil && !item.completed
                && links.contains(item.chapterLink ?? "")
        }.max { ($0.opened ?? .distantPast) < ($1.opened ?? .distantPast) }
        if let latest, FileManager.default.fileExists(atPath: latest.url.path) {
            Button {
                model.seriesDetail = nil
                model.open(latest.id)
            } label: { Label("Resume · \(latest.title)", systemImage: "play.fill").lineLimit(1) }
                .buttonStyle(.link)
        } else if let next = options.readingOrder(eligible).first(where: { chapter in
            let origin = manga.origin(for: chapter)
            return !(local[origin]?.completed ?? completed.contains(origin))
        }) {
            let origin = manga.origin(for: next)
            let saved = local[origin].flatMap { FileManager.default.fileExists(atPath: $0.url.path) ? $0 : nil }
            if saved != nil || manga.id >= 0 {
                Button {
                    if let saved {
                        model.seriesDetail = nil
                        model.open(saved.id)
                    } else {
                        model.extensions.read(next, manga: manga, in: model)
                    }
                } label: { Label("Read · \(next.name)", systemImage: "play.fill").lineLimit(1) }
                    .buttonStyle(.link)
                    .disabled(saved == nil && (model.extensions.busy || queued.contains(origin)))
            }
        } else {
            Label(options.hasFilters ? "No matching unread chapters" : "All caught up",
                  systemImage: "checkmark.circle").foregroundStyle(.secondary)
        }
    }

    private func clearFilters() {
        query = ""
        var options = model.library.options(for: manga.seriesKey)
        guard options.hasFilters else { return }
        options.clearFilters()
        model.library.setOptions(options, for: manga.seriesKey)
    }

    private func mark(_ items: [OnlineChapter], read: Bool) {
        model.library.mark(Set(items.map(manga.origin)), read: read)
        selection.removeAll()
    }

    private func metadata(_ item: OnlineChapter, saved: Chapter?, options: ChapterOptions) -> String {
        var details = [String]()
        if let saved, !saved.completed, saved.page > 0, saved.page < saved.count {
            details.append("Page \(saved.page + 1) of \(saved.count)")
        }
        if options.showDates, let date = item.uploaded {
            details.append(date.formatted(date: .abbreviated, time: .omitted))
        }
        if options.showGroups, let group = item.scanlator, !group.isEmpty {
            details.append(group)
        }
        return details.joined(separator: " · ")
    }

    private func row(_ item: OnlineChapter, origin: URL, saved: Chapter?, queued: Bool,
                     read: Bool, starred: Bool, options: ChapterOptions) -> some View {
        HStack {
            Toggle("Select", isOn: Binding(get: { selection.contains(item.id) }, set: { enabled in
                if enabled { selection.insert(item.id) } else { selection.remove(item.id) }
            })).labelsHidden().toggleStyle(.checkbox)
            if options.showThumbnails, let saved {
                MangaCover(model: model, item: saved, chapterPreview: true).frame(width: 32)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title(numberOnly: options.numberOnly)).lineLimit(2).fontWeight(.medium)
                    .foregroundStyle(read ? .secondary : .primary).help(item.name)
                let details = metadata(item, saved: saved, options: options)
                if !details.isEmpty {
                    Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if let saved, model.stream?.chapter.id == saved.id {
                    Text(model.extensions.work ?? "Downloading…").font(.caption).foregroundStyle(.secondary)
                } else if let missing = saved?.missingPages {
                    Text("\(missing) unavailable").font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            Button {
                model.library.toggleChapterBookmark(origin)
            } label: { Image(systemName: starred ? "bookmark.fill" : "bookmark") }.buttonStyle(.plain).help("Bookmark chapter")
            Menu {
                Button(read ? "Mark as Unread" : "Mark as Read") { mark([item], read: !read) }
                Button("Mark Previous Chapters as Read") {
                    if let position = chapters.firstIndex(where: { $0.id == item.id }) {
                        mark(Array(chapters.dropFirst(position + 1)), read: true)
                    }
                }
            } label: { Image(systemName: read ? "checkmark.circle.fill" : "ellipsis.circle") }.fixedSize()
            if queued { Text("Queued").foregroundStyle(.secondary) }
            else if let saved, FileManager.default.fileExists(atPath: saved.url.path) {
                if saved.missingPages != nil && model.stream?.chapter.id != saved.id { Button("Retry") { model.enqueue(manga, chapters: [item]) } }
                Button(saved.opened == nil ? "Read Offline" : "Resume") {
                    model.seriesDetail = nil
                    model.open(saved.id)
                }
            } else if manga.id >= 0 {
                Button { model.enqueue(manga, chapters: [item]) } label: {
                    Image(systemName: "arrow.down.circle")
                }.help("Save for offline reading")
                Button("Read") { model.extensions.read(item, manga: manga, in: model) }.disabled(model.extensions.busy)
            }
        }.padding(.vertical, 6)
    }
}
