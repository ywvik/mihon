import SwiftUI

struct ChapterList: View {
    @Bindable var model: LibraryModel
    let manga: OnlineManga
    let chapters: [OnlineChapter]
    @State private var query = ""
    @State private var ascending = false
    @State private var unread = false
    @State private var downloaded = false
    @State private var bookmarked = false
    @State private var scanlator = ""
    @State private var selection = Set<Int>()
    @State private var confirmBatch = false

    var body: some View {
        let local = model.library.chapters.reduce(into: [URL: Chapter]()) { result, item in
            if let origin = item.origin { result[origin] = item }
        }
        let queued = Set((model.library.queue ?? []).map(\.id))
        let groups = Set(chapters.compactMap(\.scanlator)).filter { !$0.isEmpty }.sorted()
        let stars = model.library.starredChapters ?? []
        let completed = model.library.onlineRead ?? []
        let filtered = chapters.filter { item in
            if !query.isEmpty && !item.name.localizedCaseInsensitiveContains(query) { return false }
            if !scanlator.isEmpty && item.scanlator != scanlator { return false }
            if !unread && !downloaded && !bookmarked { return true }
            let origin = manga.origin(for: item)
            if unread && (local[origin]?.completed ?? completed.contains(origin)) { return false }
            if downloaded && local[origin] == nil { return false }
            return !bookmarked || stars.contains(origin)
        }
        let batch = filtered.reversed().filter { selection.isEmpty || selection.contains($0.id) }
        return VStack {
            HStack(spacing: 14) {
                MangaCover(model: model, manga: manga).frame(width: 62)
                VStack(alignment: .leading, spacing: 5) {
                    if let author = manga.author, !author.isEmpty {
                        Text(author).font(.headline).lineLimit(1)
                    }
                    if let description = manga.description, !description.isEmpty {
                        Text(description).foregroundStyle(.secondary).lineLimit(2)
                    }
                    if !chapters.isEmpty {
                        startReading(local: local, completed: completed, queued: queued)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.bottom, 6)
            HStack {
                let filter = chapters.count == 1 ? "Filter 1 chapter" : "Filter \(chapters.count) chapters"
                TextField(filter, text: $query).textFieldStyle(.roundedBorder)
                Menu {
                    Toggle("Oldest first", isOn: $ascending)
                    Divider()
                    Toggle("Unread", isOn: $unread)
                    Toggle("Downloaded", isOn: $downloaded)
                    Toggle("Bookmarked", isOn: $bookmarked)
                    if !groups.isEmpty {
                        Picker("Translation group", selection: $scanlator) {
                            Text("All").tag("")
                            ForEach(groups, id: \.self) { Text($0).tag($0) }
                        }
                    }
                    Button("Clear Filters") { clearFilters() }
                } label: { Image(systemName: "line.3.horizontal.decrease.circle") }.fixedSize().help("Filter and sort")
                Menu(selection.isEmpty ? "Actions" : "\(batch.count) selected") {
                    if manga.id >= 0 {
                        Button("Download Next Unread") {
                            let next = batch.first { item in
                                let origin = manga.origin(for: item)
                                return !(local[origin]?.completed ?? completed.contains(origin)) && local[origin] == nil
                            }
                            if let next { model.enqueue(manga, chapters: [next]) }
                        }
                        Button("Download \(batch.count) Chapters…") { confirmBatch = true }
                    }
                    Divider()
                    Button("Mark \(batch.count) as Read") { mark(batch, read: true) }
                    Button("Mark \(batch.count) as Unread") { mark(batch, read: false) }
                    Button("Bookmark \(batch.count) Chapters") {
                        model.library.starredChapters = stars.union(batch.map(manga.origin))
                        selection.removeAll()
                    }
                    Button("Clear Selection") { selection.removeAll() }.disabled(selection.isEmpty)
                }.fixedSize().disabled(batch.isEmpty)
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
                    }
                } else {
                    ContentUnavailableView {
                        Label("No matching chapters", systemImage: "magnifyingglass")
                    } actions: { Button("Clear Filters") { clearFilters() } }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(ascending ? Array(filtered.reversed()) : filtered) { chapter in
                            let origin = manga.origin(for: chapter)
                            let saved = local[origin]
                            row(chapter, origin: origin, saved: saved, queued: queued.contains(origin),
                                read: saved?.completed ?? completed.contains(origin), starred: stars.contains(origin))
                            Divider()
                        }
                    }.padding(.horizontal, 6)
                }
            }
        }
        .onChange(of: filtered.map(\.id)) { selection.formIntersection(filtered.map(\.id)) }
        .confirmationDialog("Download \(batch.count) chapters?", isPresented: $confirmBatch) {
            Button("Download") { model.enqueue(manga, chapters: batch); selection.removeAll() }
        } message: { Text("Chapters already saved or queued will be skipped.") }
    }

    @ViewBuilder
    private func startReading(local: [URL: Chapter], completed: Set<URL>, queued: Set<URL>) -> some View {
        let key = manga.seriesKey
        let latest = local.values.filter { $0.onlineSeries == key && $0.opened != nil && !$0.completed }
            .max { ($0.opened ?? .distantPast) < ($1.opened ?? .distantPast) }
        if let latest, FileManager.default.fileExists(atPath: latest.url.path) {
            Button {
                model.seriesDetail = nil
                model.open(latest.id)
            } label: { Label("Resume · \(latest.title)", systemImage: "play.fill").lineLimit(1) }
                .buttonStyle(.link)
        } else if let next = chapters.last(where: { chapter in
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
            Label("All caught up", systemImage: "checkmark.circle").foregroundStyle(.secondary)
        }
    }

    private func clearFilters() {
        query = ""
        unread = false
        bookmarked = false
        downloaded = false
        scanlator = ""
    }

    private func mark(_ items: [OnlineChapter], read: Bool) {
        model.library.mark(Set(items.map(manga.origin)), read: read)
        selection.removeAll()
    }

    private func row(_ item: OnlineChapter, origin: URL, saved: Chapter?, queued: Bool,
                     read: Bool, starred: Bool) -> some View {
        HStack {
            Toggle("Select", isOn: Binding(get: { selection.contains(item.id) }, set: { enabled in
                if enabled { selection.insert(item.id) } else { selection.remove(item.id) }
            })).labelsHidden().toggleStyle(.checkbox)
            if let saved {
                MangaCover(model: model, item: saved, chapterPreview: true).frame(width: 32)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).lineLimit(2).fontWeight(.medium).foregroundStyle(read ? .secondary : .primary)
                if let scanlator = item.scanlator, !scanlator.isEmpty {
                    Text(scanlator).font(.caption).foregroundStyle(.secondary)
                }
                if let saved, model.stream?.chapter.id == saved.id {
                    Text(model.extensions.work ?? "Downloading…").font(.caption).foregroundStyle(.secondary)
                } else if let missing = saved?.missingPages {
                    Text("\(missing) unavailable").font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            Button {
                var stars = model.library.starredChapters ?? []
                if !stars.insert(origin).inserted { stars.remove(origin) }
                model.library.starredChapters = stars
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
