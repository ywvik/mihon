import SwiftUI

struct ChapterList: View {
    @Bindable var model: LibraryModel
    let manga: OnlineManga
    let chapters: [OnlineChapter]
    var sourceName = ""
    var backLabel: String? = nil
    var onBack: (() -> Void)? = nil
    var onDone: (() -> Void)? = nil
    var onRefresh: (() -> Void)? = nil
    var onOpenWeb: (() -> Void)? = nil
    var onFollow: (() -> Void)? = nil
    var onTracking: (() -> Void)? = nil
    var onTagSearch: ((String) -> Void)? = nil

    @State private var query = ""
    @State private var searching = false
    @State private var settings = false
    @State private var expandedDescription = false
    @State private var selecting = false
    @State private var selection = Set<Int>()
    @State private var pendingDownloads = [OnlineChapter]()
    @State private var nothingToDownload = false
    @State private var confirmBatch = false
    @FocusState private var searchFocused: Bool

    private var isFollowed: Bool { model.library.subscriptions?[manga.seriesKey] != nil }

    var body: some View {
        let local = model.library.chaptersByOrigin
        let queued = Set((model.library.queue ?? []).map(\.id))
        let groups = Set(chapters.compactMap(\.scanlator)).filter { !$0.isEmpty }.sorted()
        let stars = model.library.starredChapters ?? []
        let completed = model.library.onlineRead ?? []
        let options = model.library.options(for: manga.seriesKey)
        let filtered = options.filtered(chapters, query: query, manga: manga,
                                        local: local, completed: completed, stars: stars)
        let ordered = options.ordered(filtered)
        let batch = selection.isEmpty ? filtered : filtered.filter { selection.contains($0.id) }
        let resume = nextReadable(local: local, completed: completed, queued: queued)

        VStack(spacing: 0) {
            topBar(options: options, groups: groups, filtered: filtered, batch: batch)
            Divider()
            ScrollView {
                VStack(spacing: 0) {
                    header
                    chapterSectionBar(filteredCount: filtered.count, options: options)
                    Divider()
                    if filtered.isEmpty {
                        emptyState
                            .frame(minHeight: 220)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(ordered) { chapter in
                                let origin = manga.origin(for: chapter)
                                let saved = local[origin]
                                let isRead = saved?.completed ?? completed.contains(origin)
                                let isStarred = stars.contains(origin)
                                let isStreaming = saved != nil && model.stream?.chapter.id == saved?.id
                                ChapterRowView(
                                    model: model,
                                    manga: manga,
                                    item: chapter,
                                    origin: origin,
                                    saved: saved,
                                    queued: queued.contains(origin),
                                    streaming: isStreaming,
                                    read: isRead,
                                    starred: isStarred,
                                    selecting: selecting,
                                    selected: selection.contains(chapter.id),
                                    options: options,
                                    open: { openChapter(chapter, saved: saved, queued: queued.contains(origin)) },
                                    toggleSelect: { toggleSelection(chapter.id) },
                                    startSelecting: {
                                        selecting = true
                                        selection.insert(chapter.id)
                                    },
                                    toggleBookmark: { model.library.toggleChapterBookmark(origin) },
                                    toggleRead: { mark([chapter], read: !isRead) },
                                    markPreviousRead: {
                                        if let position = chapters.firstIndex(where: { $0.id == chapter.id }) {
                                            mark(Array(chapters.dropFirst(position + 1)), read: true)
                                        }
                                    },
                                    download: { model.enqueue(manga, chapters: [chapter]) }
                                )
                                Divider().padding(.leading, 16)
                            }
                        }
                        .padding(.bottom, 72)
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if selecting && !selection.isEmpty {
                    selectionBar(batch: batch, stars: stars)
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !selecting, let resume {
                    Button(action: resume.action) {
                        Label(resume.label, systemImage: "play.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .liquidGlass(in: Capsule(), interactive: true, tint: .accentColor)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(resume.disabled)
                    .help(resume.help)
                    .padding(18)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.2), value: selecting)
            .animation(.snappy(duration: 0.2), value: selection.isEmpty)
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

    private func topBar(options: ChapterOptions, groups: [String],
                        filtered: [OnlineChapter], batch: [OnlineChapter]) -> some View {
        HStack(spacing: 10) {
            if selecting {
                Button { exitSelection() } label: {
                    Image(systemName: "xmark")
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Cancel selection")
                Text(selection.isEmpty ? "Select chapters" : "\(selection.count) selected")
                    .font(.headline)
                Spacer()
                Button("Select All") { selection = Set(filtered.map(\.id)) }
                    .buttonStyle(.borderless)
                    .disabled(filtered.isEmpty)
                Button("Invert") { selection = Set(filtered.map(\.id)).subtracting(selection) }
                    .buttonStyle(.borderless)
                    .disabled(filtered.isEmpty)
                Button("Done") { exitSelection() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            } else {
                if let onBack {
                    Button(action: onBack) {
                        Label(backLabel ?? "Back", systemImage: "chevron.left")
                    }
                    .buttonStyle(.borderless)
                    .keyboardShortcut("[")
                }
                Spacer()
                if model.extensions.busy {
                    ProgressView().controlSize(.small)
                }
                if manga.id >= 0 {
                    downloadMenu(batch)
                }
                Button { settings = true } label: {
                    Image(systemName: options.hasFilters
                          ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        .foregroundStyle(options.hasFilters ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        .frame(width: 26, height: 26)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Filter, sort and display chapters")
                .popover(isPresented: $settings, arrowEdge: .bottom) {
                    ChapterSettings(model: model, series: manga.seriesKey, groups: groups)
                }
                Menu {
                    if let onRefresh {
                        Button("Refresh", systemImage: "arrow.clockwise", action: onRefresh)
                            .disabled(model.extensions.busy)
                    }
                    Button("Select Chapters", systemImage: "checkmark.circle") { selecting = true }
                        .disabled(filtered.isEmpty)
                    if let onOpenWeb {
                        Button("Open in WebView", systemImage: "globe", action: onOpenWeb)
                    }
                    Divider()
                    Button("Copy Title", systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(manga.title, forType: .string)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(width: 26, height: 26)
                        .contentShape(Circle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More options")
                if let onDone {
                    Button("Done", action: onDone)
                        .keyboardShortcut(.cancelAction)
                        .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
    }

    private var header: some View {
        let backdrop = model.seriesCovers.cached(manga.seriesKey)
        let author = manga.author?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let artist = manga.artist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let description = manga.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let genres = (manga.genre ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

        return ZStack(alignment: .top) {
            if let backdrop {
                Image(decorative: backdrop, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 180)
                    .blur(radius: 22)
                    .opacity(0.22)
                    .clipped()
                    .mask(LinearGradient(colors: [.black, .black.opacity(0.5), .clear],
                                         startPoint: .top, endPoint: .bottom))
                    .allowsHitTesting(false)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 14) {
                    MangaCover(model: model, manga: manga)
                        .frame(width: 84)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(manga.title)
                            .font(.title3.bold())
                            .lineLimit(2)
                            .textSelection(.enabled)
                        if !author.isEmpty {
                            HStack(spacing: 4) {
                                Image(systemName: "person")
                                    .font(.caption)
                                Text(author)
                                    .font(.callout)
                                    .lineLimit(1)
                                if !artist.isEmpty && artist != author {
                                    Text("·")
                                    Image(systemName: "paintbrush")
                                        .font(.caption)
                                    Text(artist)
                                        .font(.callout)
                                        .lineLimit(1)
                                }
                            }
                            .foregroundStyle(.secondary)
                        }
                        if manga.statusLabel != nil || !sourceName.isEmpty {
                            HStack(spacing: 5) {
                                if let status = manga.statusLabel {
                                    Image(systemName: manga.statusSymbol)
                                        .font(.caption)
                                    Text(status)
                                    if !sourceName.isEmpty { Text("·") }
                                }
                                if !sourceName.isEmpty {
                                    Text(sourceName)
                                }
                            }
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                actionRow

                if !description.isEmpty || !genres.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        if !description.isEmpty {
                            Button {
                                withAnimation(.snappy(duration: 0.2)) { expandedDescription.toggle() }
                            } label: {
                                HStack(alignment: .bottom, spacing: 6) {
                                    Text(description)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(expandedDescription ? nil : 2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Image(systemName: expandedDescription ? "chevron.up" : "chevron.down")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        if !genres.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(genres, id: \.self) { tag in
                                        Button {
                                            onTagSearch?(tag)
                                        } label: {
                                            Text(tag)
                                                .font(.caption)
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 3)
                                                .background(.quaternary.opacity(0.6), in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(onTagSearch == nil)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 10)
        }
    }

    private var actionRow: some View {
        HStack(spacing: 4) {
            if let onFollow {
                MangaHeaderAction(
                    title: isFollowed ? "In library" : "Add to library",
                    symbol: isFollowed ? "heart.fill" : "heart",
                    active: isFollowed,
                    disabled: !isFollowed && chapters.isEmpty,
                    action: onFollow
                )
            }
            if let onTracking, manga.id >= 0 {
                MangaHeaderAction(
                    title: "Tracking",
                    symbol: "arrow.triangle.2.circlepath",
                    active: false,
                    disabled: model.extensions.busy,
                    action: onTracking
                )
            }
            if let onOpenWeb {
                MangaHeaderAction(
                    title: "WebView",
                    symbol: "globe",
                    active: false,
                    disabled: false,
                    action: onOpenWeb
                )
            }
            if let onRefresh {
                MangaHeaderAction(
                    title: "Refresh",
                    symbol: "arrow.clockwise",
                    active: false,
                    disabled: model.extensions.busy,
                    action: onRefresh
                )
            }
        }
    }

    private func chapterSectionBar(filteredCount: Int, options: ChapterOptions) -> some View {
        let countText: String = if options.hasFilters || !query.isEmpty {
            "\(filteredCount) of \(chapters.count) " + (chapters.count == 1 ? "chapter" : "chapters")
        } else {
            chapters.count == 1 ? "1 chapter" : "\(chapters.count) chapters"
        }
        return HStack(spacing: 8) {
            Text(countText)
                .font(.subheadline.weight(.semibold))
            Spacer()
            if searching || !query.isEmpty {
                HStack(spacing: 4) {
                    TextField("Search chapters", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .frame(width: 180)
                        .focused($searchFocused)
                    Button {
                        query = ""
                        searching = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Close search")
                }
            } else {
                Button {
                    searching = true
                    searchFocused = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Search chapters")
            }
            if options.hasFilters {
                Button("Clear Filters", action: clearFilters)
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
    }

    private var emptyState: some View {
        Group {
            if model.extensions.busy {
                ProgressView()
            } else if chapters.isEmpty {
                ContentUnavailableView {
                    Label("No chapters available", systemImage: "book.closed")
                } actions: {
                    Button("Try Again") {
                        if let onRefresh { onRefresh() }
                        else if model.seriesDetail != nil { model.checkUpdates(only: manga.seriesKey) }
                        else { model.extensions.select(manga, in: model) }
                    }
                }
            } else {
                ContentUnavailableView {
                    Label("No matching chapters", systemImage: "magnifyingglass")
                } actions: { Button("Clear Filters") { clearFilters() } }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func selectionBar(batch: [OnlineChapter], stars: Set<URL>) -> some View {
        HStack(spacing: 6) {
            selectionBarButton("Bookmark", symbol: "bookmark.fill") {
                model.library.starredChapters = stars.union(batch.map(manga.origin))
                exitSelection()
            }
            selectionBarButton("Remove Bookmarks", symbol: "bookmark.slash") {
                model.library.starredChapters = stars.subtracting(batch.map(manga.origin))
                exitSelection()
            }
            Divider().frame(height: 16)
            selectionBarButton("Mark Read", symbol: "checkmark") {
                mark(batch, read: true)
            }
            selectionBarButton("Mark Unread", symbol: "eye.slash") {
                mark(batch, read: false)
            }
            if manga.id >= 0 {
                Divider().frame(height: 16)
                selectionBarButton("Download", symbol: "arrow.down.circle") {
                    request(.all, from: batch)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .liquidGlass(in: Capsule())
        .contentShape(Capsule())
    }

    private func selectionBarButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 30, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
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
        } label: {
            Image(systemName: "arrow.down.circle")
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(batch.isEmpty)
        .help("Download chapters")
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
        exitSelection()
    }

    private func toggleSelection(_ id: Int) {
        if !selection.insert(id).inserted { selection.remove(id) }
    }

    private func exitSelection() {
        selection.removeAll()
        selecting = false
    }

    private func openChapter(_ item: OnlineChapter, saved: Chapter?, queued: Bool) {
        if let saved, FileManager.default.fileExists(atPath: saved.url.path) {
            model.seriesDetail = nil
            model.open(saved.id)
        } else if manga.id >= 0 && !model.extensions.busy && !queued {
            model.extensions.read(item, manga: manga, in: model)
        }
    }

    private struct ResumeTarget {
        let label: String
        let help: String
        let disabled: Bool
        let action: () -> Void
    }

    private func nextReadable(local: [URL: Chapter], completed: Set<URL>, queued: Set<URL>) -> ResumeTarget? {
        guard !chapters.isEmpty else { return nil }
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
            return ResumeTarget(label: "Resume", help: "Resume \(latest.title)", disabled: false) {
                model.seriesDetail = nil
                model.open(latest.id)
            }
        }
        guard let next = options.readingOrder(eligible).first(where: { chapter in
            let origin = manga.origin(for: chapter)
            return !(local[origin]?.completed ?? completed.contains(origin))
        }) else { return nil }
        let origin = manga.origin(for: next)
        let saved = local[origin].flatMap { FileManager.default.fileExists(atPath: $0.url.path) ? $0 : nil }
        guard saved != nil || manga.id >= 0 else { return nil }
        let hasRead = eligible.contains { chapter in
            let itemOrigin = manga.origin(for: chapter)
            return local[itemOrigin]?.completed == true || completed.contains(itemOrigin)
        }
        return ResumeTarget(
            label: hasRead ? "Resume" : "Start",
            help: "\(hasRead ? "Resume" : "Start") \(next.name)",
            disabled: saved == nil && (model.extensions.busy || queued.contains(origin))
        ) {
            if let saved {
                model.seriesDetail = nil
                model.open(saved.id)
            } else {
                model.extensions.read(next, manga: manga, in: model)
            }
        }
    }

    private func clearFilters() {
        query = ""
        searching = false
        var options = model.library.options(for: manga.seriesKey)
        guard options.hasFilters else { return }
        options.clearFilters()
        model.library.setOptions(options, for: manga.seriesKey)
    }

    private func mark(_ items: [OnlineChapter], read: Bool) {
        model.library.mark(Set(items.map(manga.origin)), read: read)
        exitSelection()
    }
}

private struct MangaHeaderAction: View {
    let title: String
    let symbol: String
    let active: Bool
    let disabled: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                Text(title)
                    .font(.caption)
                    .lineLimit(1)
            }
            .foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hovered ? Color.primary.opacity(0.06) : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovered = $0 }
    }
}

private struct ChapterRowView: View {
    let model: LibraryModel
    let manga: OnlineManga
    let item: OnlineChapter
    let origin: URL
    let saved: Chapter?
    let queued: Bool
    let streaming: Bool
    let read: Bool
    let starred: Bool
    let selecting: Bool
    let selected: Bool
    let options: ChapterOptions
    let open: () -> Void
    let toggleSelect: () -> Void
    let startSelecting: () -> Void
    let toggleBookmark: () -> Void
    let toggleRead: () -> Void
    let markPreviousRead: () -> Void
    let download: () -> Void
    @State private var hovered = false

    private var savedOnDisk: Bool {
        saved.map { FileManager.default.fileExists(atPath: $0.url.path) } ?? false
    }

    private var subtitle: String {
        var parts = [String]()
        if options.showDates, let date = item.uploaded {
            parts.append(date.formatted(date: .abbreviated, time: .omitted))
        }
        if let saved, !saved.completed, saved.page > 0, saved.page < saved.count {
            parts.append("Page \(saved.page + 1)")
        }
        if options.showGroups, let group = item.scanlator, !group.isEmpty {
            parts.append(group)
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: selecting ? toggleSelect : open) {
                HStack(spacing: 10) {
                    if selecting {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .font(.system(size: 16))
                    }
                    if options.showThumbnails, let saved {
                        MangaCover(model: model, item: saved, chapterPreview: true).frame(width: 30)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            if starred {
                                Image(systemName: "bookmark.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.tint)
                            }
                            Text(item.title(numberOnly: options.numberOnly))
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                                .foregroundStyle(read ? .secondary : .primary)
                        }
                        if streaming {
                            Text(model.extensions.work ?? "Downloading…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if let missing = saved?.missingPages {
                            Text("\(missing) unavailable")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(read ? .tertiary : .secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(item.name)

            downloadIndicator
        }
        .padding(.horizontal, 16)
        .background(
            selected ? Color.accentColor.opacity(0.14) :
                hovered ? Color.primary.opacity(0.045) : .clear
        )
        .onHover { hovered = $0 }
        .contextMenu {
            Button(savedOnDisk ? (saved?.opened == nil ? "Read Offline" : "Resume") : "Read", action: open)
            if savedOnDisk && saved?.missingPages != nil && !streaming {
                Button("Retry Download", action: download)
            } else if !savedOnDisk && !queued && manga.id >= 0 {
                Button("Download", action: download)
            }
            Divider()
            Button(starred ? "Remove Bookmark" : "Bookmark", action: toggleBookmark)
            Button(read ? "Mark as Unread" : "Mark as Read", action: toggleRead)
            Button("Mark Previous Chapters as Read", action: markPreviousRead)
            Divider()
            Button(selected ? "Deselect" : "Select", action: selecting ? toggleSelect : startSelecting)
        }
    }

    @ViewBuilder
    private var downloadIndicator: some View {
        if streaming {
            ProgressView()
                .controlSize(.small)
                .frame(width: 28, height: 28)
        } else if queued {
            Image(systemName: "clock")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .help("Queued for download")
        } else if savedOnDisk {
            if saved?.missingPages != nil {
                Button(action: download) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.orange)
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Retry missing pages")
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .help("Downloaded")
            }
        } else if manga.id >= 0 {
            Button(action: download) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Download chapter")
        }
    }
}
