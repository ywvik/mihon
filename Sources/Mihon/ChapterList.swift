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
    @State private var confirmDeleteAll = false

    private var isFollowed: Bool { model.library.subscriptions?[manga.seriesKey] != nil }
    private var splitLayout: Bool { model.library.displayOptions.interfaceStyle == .floatingDock }

    var body: some View {
        let local = model.chaptersByOrigin
        let onDisk = model.existingChapterFiles
        let queued = Set((model.library.queue ?? []).map(\.id))
        let groups = Set(chapters.compactMap(\.scanlator)).filter { !$0.isEmpty }.sorted()
        let stars = model.library.starredChapters ?? []
        let completed = model.library.onlineRead ?? []
        let options = model.library.options(for: manga.seriesKey)
        let filtered = options.filtered(chapters, query: query, manga: manga,
                                        local: local, completed: completed, stars: stars, onDisk: onDisk)
        let ordered = options.ordered(filtered)
        let batch = selection.isEmpty ? filtered : filtered.filter { selection.contains($0.id) }
        let downloadedOrigins = Set(chapters.compactMap { chapter -> URL? in
            let origin = manga.origin(for: chapter)
            guard let saved = local[origin], onDisk.contains(saved.id), model.isManagedDownload(saved) else { return nil }
            return origin
        })
        let readCount = chapters.reduce(0) { acc, ch in
            let origin = manga.origin(for: ch)
            return acc + ((local[origin]?.completed ?? completed.contains(origin)) ? 1 : 0)
        }
        let resume = nextReadable(local: local, onDisk: onDisk, completed: completed, queued: queued)

        VStack(spacing: 0) {
            topBar(options: options, groups: groups, filtered: filtered, batch: batch, hasDownloads: !downloadedOrigins.isEmpty)
            Divider()
            Group {
                if splitLayout {
                    HStack(spacing: 0) {
                        ScrollView { mangaHeader(compact: true) }
                            .frame(width: 256)
                            .background(.quaternary.opacity(0.14))
                        Divider()
                        VStack(spacing: 0) {
                            chapterSectionBar(filteredCount: filtered.count, readCount: readCount, options: options)
                            Divider()
                            chapterRows(ordered: ordered, local: local, onDisk: onDisk, queued: queued,
                                        completed: completed, stars: stars, options: options)
                        }
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            mangaHeader(compact: false)
                            chapterSectionBar(filteredCount: filtered.count, readCount: readCount, options: options)
                            Divider()
                            chapterRowsList(ordered: ordered, local: local, onDisk: onDisk, queued: queued,
                                            completed: completed, stars: stars, options: options)
                        }
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if selecting && !selection.isEmpty {
                    selectionBar(batch: batch, stars: stars, downloadedOrigins: downloadedOrigins)
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !selecting, let resume {
                    FloatingResumeButton(label: resume.label, help: resume.help, disabled: resume.disabled, action: resume.action)
                        .padding(18)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.2), value: selecting)
            .animation(.snappy(duration: 0.2), value: selection.isEmpty)
        }
        .onChange(of: filtered.map(\.id)) { selection.formIntersection(filtered.map(\.id)) }
        .confirmationDialog(pendingDownloads.count == 1 ? "Download this chapter?" : "Download \(pendingDownloads.count) chapters?",
                            isPresented: $confirmBatch, titleVisibility: .visible) {
            Button("Download") { model.enqueue(manga, chapters: pendingDownloads); exitSelection() }
        } message: { Text("Chapters will download in reading order.") }
        .confirmationDialog("Delete all downloaded chapters?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Delete Downloads", role: .destructive) {
                let removed = model.deleteDownloads(for: downloadedOrigins)
                if removed > 0 { model.status = "Deleted \(removed) downloaded " + (removed == 1 ? "chapter" : "chapters") }
            }
        } message: { Text("Reading progress and bookmarks stay saved.") }
        .alert("Nothing to Download", isPresented: $nothingToDownload) {
            Button("OK") {}
        } message: { Text("No matching chapters need downloading. Check your filters and selection.") }
    }

    private func chapterRows(ordered: [OnlineChapter], local: [URL: Chapter], onDisk: Set<URL>,
                             queued: Set<URL>, completed: Set<URL>, stars: Set<URL>,
                             options: ChapterOptions) -> some View {
        ScrollView {
            chapterRowsList(ordered: ordered, local: local, onDisk: onDisk, queued: queued,
                            completed: completed, stars: stars, options: options)
        }
    }

    @ViewBuilder
    private func chapterRowsList(ordered: [OnlineChapter], local: [URL: Chapter], onDisk: Set<URL>,
                                 queued: Set<URL>, completed: Set<URL>, stars: Set<URL>,
                                 options: ChapterOptions) -> some View {
        if ordered.isEmpty {
            emptyState.frame(minHeight: 220)
        } else {
            let showGaps = query.isEmpty && !options.hasFilters && (options.sort == .source || options.sort == .number)
            let pendingLinks = model.library.subscriptions?[manga.seriesKey]?.pending ?? []
            LazyVStack(spacing: 0) {
                ForEach(Array(ordered.enumerated()), id: \.element.id) { index, chapter in
                    let origin = manga.origin(for: chapter)
                    let saved = local[origin]
                    let savedExists = saved.map { onDisk.contains($0.id) } ?? false
                    let isRead = saved?.completed ?? completed.contains(origin)
                    ChapterRowView(
                        model: model, manga: manga, item: chapter, saved: saved, savedOnDisk: savedExists,
                        queued: queued.contains(origin),
                        streaming: saved != nil && model.stream?.chapter.id == saved?.id,
                        read: isRead, starred: stars.contains(origin),
                        isNew: !isRead && pendingLinks.contains(chapter.url),
                        selecting: selecting, selected: selection.contains(chapter.id), options: options,
                        open: { openChapter(chapter, saved: savedExists ? saved : nil, queued: queued.contains(origin)) },
                        toggleSelect: { if !selection.insert(chapter.id).inserted { selection.remove(chapter.id) } },
                        startSelecting: { selecting = true; selection.insert(chapter.id) },
                        toggleBookmark: { model.library.toggleChapterBookmark(origin) },
                        toggleRead: { mark([chapter], read: !isRead) },
                        markPreviousRead: {
                            if let pos = chapters.firstIndex(where: { $0.id == chapter.id }) {
                                mark(Array(chapters.dropFirst(pos + 1)), read: true)
                            }
                        },
                        download: { model.enqueue(manga, chapters: [chapter]) },
                        deleteDownload: (savedExists && saved.map(model.isManagedDownload) == true) ? {
                            _ = model.deleteDownloads(for: [origin])
                        } : nil
                    )
                    if showGaps, index + 1 < ordered.count,
                       let missing = Self.chapterGap(between: chapter.number, and: ordered[index + 1].number), missing > 0 {
                        HStack(spacing: 8) {
                            Rectangle().fill(.separator).frame(height: 0.5)
                            Text(missing == 1 ? "1 missing chapter" : "\(missing) missing chapters")
                                .font(.caption2).foregroundStyle(.tertiary)
                            Rectangle().fill(.separator).frame(height: 0.5)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 5)
                    } else {
                        Divider().padding(.leading, 16)
                    }
                }
            }
            .padding(.bottom, 72)
        }
    }

    private func topBar(options: ChapterOptions, groups: [String], filtered: [OnlineChapter],
                        batch: [OnlineChapter], hasDownloads: Bool) -> some View {
        HStack(spacing: 10) {
            if selecting {
                Button { exitSelection() } label: { Image(systemName: "xmark").frame(width: 24, height: 24).contentShape(Circle()) }
                    .buttonStyle(.plain).help("Cancel selection")
                Text(selection.isEmpty ? "Select chapters" : "\(selection.count) selected").font(.headline)
                Spacer()
                Button("Select All") { selection = Set(filtered.map(\.id)) }.buttonStyle(.borderless).disabled(filtered.isEmpty)
                Button("Invert") { selection = Set(filtered.map(\.id)).subtracting(selection) }.buttonStyle(.borderless).disabled(filtered.isEmpty)
                Button("Done") { exitSelection() }.buttonStyle(.borderedProminent).controlSize(.small)
            } else {
                if let onBack {
                    Button(action: onBack) { Label(backLabel ?? "Back", systemImage: "chevron.left") }
                        .buttonStyle(.borderless).keyboardShortcut("[")
                } else {
                    Text(manga.title).font(.headline).lineLimit(1)
                }
                Spacer()
                if model.extensions.busy { ProgressView().controlSize(.small) }
                if manga.id >= 0 { downloadMenu(batch) }
                Button { settings = true } label: {
                    Image(systemName: options.hasFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        .foregroundStyle(options.hasFilters ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        .frame(width: 26, height: 26).contentShape(Circle())
                }
                .buttonStyle(.plain).help("Filter, sort and display chapters")
                .popover(isPresented: $settings, arrowEdge: .bottom) {
                    ChapterSettings(model: model, series: manga.seriesKey, groups: groups)
                }
                Menu {
                    Button("Select Chapters", systemImage: "checkmark.circle") { selecting = true }.disabled(filtered.isEmpty)
                    if let webURL = manga.webURL {
                        ShareLink(item: webURL) { Label("Share Link", systemImage: "square.and.arrow.up") }
                    }
                    Button("Copy Title", systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(manga.title, forType: .string)
                    }
                    if hasDownloads {
                        Divider()
                        Button("Delete All Downloads…", systemImage: "trash", role: .destructive) {
                            confirmDeleteAll = true
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle").frame(width: 26, height: 26).contentShape(Circle()) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More options")
                if let onDone { Button("Done", action: onDone).keyboardShortcut(.cancelAction).controlSize(.small) }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
    }

    private func mangaHeader(compact: Bool) -> some View {
        let author = manga.author?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let artist = manga.artist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let description = manga.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let genres = (manga.genre ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

        return ZStack(alignment: .top) {
            CoverBackdrop(image: model.seriesCovers.cached(manga.seriesKey))
            VStack(alignment: compact ? .center : .leading, spacing: 10) {
                if compact {
                    MangaCover(model: model, manga: manga).frame(width: 112)
                    titleBlock(author: author, artist: artist, centered: true)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 4) { actionButtons }
                } else {
                    HStack(alignment: .center, spacing: 14) {
                        MangaCover(model: model, manga: manga).frame(width: 84)
                        titleBlock(author: author, artist: artist, centered: false)
                    }
                    HStack(spacing: 4) { actionButtons }
                }
                if !description.isEmpty {
                    Button { withAnimation(.snappy(duration: 0.2)) { expandedDescription.toggle() } } label: {
                        HStack(alignment: .bottom, spacing: 6) {
                            Text(description).font(.callout).foregroundStyle(.secondary)
                                .lineLimit(expandedDescription ? nil : (compact ? 4 : 2))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: expandedDescription ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                let notes = model.library.subscriptions?[manga.seriesKey]?.notes
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !notes.isEmpty {
                    Button { onFollow?() } label: {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "note.text").font(.caption).foregroundStyle(.tint)
                            Text(notes).font(.caption).foregroundStyle(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .lineLimit(3)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }.buttonStyle(.plain).help("Edit notes")
                }
                if !genres.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(genres, id: \.self) { tag in
                            Button { onTagSearch?(tag) } label: {
                                Text(tag).font(.caption).padding(.horizontal, 9).padding(.vertical, 3)
                                    .background(.quaternary.opacity(0.6), in: Capsule())
                            }.buttonStyle(.plain).disabled(onTagSearch == nil)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 10)
        }
    }

    private func titleBlock(author: String, artist: String, centered: Bool) -> some View {
        VStack(alignment: centered ? .center : .leading, spacing: 4) {
            Text(manga.title).font(.title3.bold()).lineLimit(2)
                .multilineTextAlignment(centered ? .center : .leading).textSelection(.enabled)
            if !author.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "person").font(.caption)
                    Text(author).font(.callout).lineLimit(1)
                    if !artist.isEmpty && artist != author {
                        Text("·")
                        Image(systemName: "paintbrush").font(.caption)
                        Text(artist).font(.callout).lineLimit(1)
                    }
                }.foregroundStyle(.secondary)
            }
            if manga.statusLabel != nil || !sourceName.isEmpty {
                HStack(spacing: 5) {
                    if let status = manga.statusLabel {
                        Image(systemName: manga.statusSymbol).font(.caption)
                        Text(status)
                        if !sourceName.isEmpty { Text("·") }
                    }
                    if !sourceName.isEmpty { Text(sourceName) }
                }.font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
        }.frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    }

    @ViewBuilder
    private var actionButtons: some View {
        if let onFollow {
            HeaderActionTile(title: isFollowed ? "In library" : "Add to library",
                             symbol: isFollowed ? "heart.fill" : "heart", active: isFollowed, action: onFollow)
        }
        if let onTracking, manga.id >= 0 {
            HeaderActionTile(title: "Tracking", symbol: "arrow.triangle.2.circlepath",
                             disabled: model.extensions.busy, action: onTracking)
        }
        if let onOpenWeb { HeaderActionTile(title: "WebView", symbol: "globe", action: onOpenWeb) }
        if let onRefresh {
            HeaderActionTile(title: "Refresh", symbol: "arrow.clockwise", disabled: model.extensions.busy, action: onRefresh)
        }
    }

    static func chapterGap(between first: Double?, and second: Double?) -> Int? {
        guard let first, let second else { return nil }
        let delta = Int(floor(max(first, second))) - Int(floor(min(first, second))) - 1
        return delta > 0 ? delta : nil
    }

    private func chapterSectionBar(filteredCount: Int, readCount: Int, options: ChapterOptions) -> some View {
        let countText = (options.hasFilters || !query.isEmpty)
            ? "\(filteredCount) of \(chapters.count) " + (chapters.count == 1 ? "chapter" : "chapters")
            : (chapters.count == 1 ? "1 chapter" : "\(chapters.count) chapters")
        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(countText).font(.subheadline.weight(.semibold))
                if readCount > 0 && !chapters.isEmpty {
                    Text("· \(readCount) read").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                CompactSearchField(placeholder: "Search chapters", text: $query, active: $searching)
                if options.hasFilters {
                    Button("Clear Filters", action: clearFilters).buttonStyle(.borderless).font(.caption)
                }
            }
            if readCount > 0 && !chapters.isEmpty {
                AccentProgressBar(value: Double(readCount) / Double(chapters.count))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 7)
    }

    private var emptyState: some View {
        Group {
            if model.extensions.busy { ProgressView() }
            else if chapters.isEmpty {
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
                } actions: { Button("Clear Filters", action: clearFilters) }
            }
        }.frame(maxWidth: .infinity)
    }

    private func selectionBar(batch: [OnlineChapter], stars: Set<URL>, downloadedOrigins: Set<URL>) -> some View {
        let selectedOrigins = Set(batch.map(manga.origin))
        let deletable = selectedOrigins.intersection(downloadedOrigins)
        return HStack(spacing: 6) {
            selectionIcon("Bookmark", "bookmark.fill") { model.library.starredChapters = stars.union(selectedOrigins); exitSelection() }
            selectionIcon("Remove Bookmarks", "bookmark.slash") { model.library.starredChapters = stars.subtracting(selectedOrigins); exitSelection() }
            Divider().frame(height: 16)
            selectionIcon("Mark Read", "checkmark") { mark(batch, read: true) }
            selectionIcon("Mark Unread", "eye.slash") { mark(batch, read: false) }
            if manga.id >= 0 || !deletable.isEmpty {
                Divider().frame(height: 16)
            }
            if manga.id >= 0 {
                selectionIcon("Download", "arrow.down.circle") { request(.all, from: batch) }
            }
            if !deletable.isEmpty {
                selectionIcon("Delete Downloads", "trash") {
                    let removed = model.deleteDownloads(for: deletable)
                    if removed > 0 { model.status = "Deleted \(removed) downloaded " + (removed == 1 ? "chapter" : "chapters") }
                    exitSelection()
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .liquidGlass(in: Capsule()).contentShape(Capsule())
    }

    private func selectionIcon(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 30, height: 28).contentShape(Circle()) }
            .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }

    private func downloadMenu(_ batch: [OnlineChapter]) -> some View {
        Menu {
            Button("Next Unread Chapter") { request(.unread(1), from: batch) }
            ForEach([5, 10, 25], id: \.self) { n in Button("Next \(n) Unread Chapters…") { request(.unread(n), from: batch) } }
            Divider()
            Button("Unread Chapters…") { request(.unread(nil), from: batch) }
            Button("Bookmarked Chapters…") { request(.bookmarked, from: batch) }
            Button(selection.isEmpty ? "All Shown Chapters…" : "Selected Chapters…") { request(.all, from: batch) }
        } label: { Image(systemName: "arrow.down.circle").frame(width: 26, height: 26).contentShape(Circle()) }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(batch.isEmpty).help("Download chapters")
    }

    private func request(_ choice: ChapterDownload, from batch: [OnlineChapter]) {
        let candidates = model.downloadCandidates(manga, chapters: batch, choice: choice)
        if candidates.isEmpty { nothingToDownload = true }
        else if case .unread(1) = choice { model.enqueue(manga, chapters: candidates); exitSelection() }
        else { pendingDownloads = candidates; confirmBatch = true }
    }

    private func exitSelection() { selection.removeAll(); selecting = false }

    private func openChapter(_ item: OnlineChapter, saved: Chapter?, queued: Bool) {
        if let saved {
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

    private func nextReadable(local: [URL: Chapter], onDisk: Set<URL>, completed: Set<URL>, queued: Set<URL>) -> ResumeTarget? {
        guard !chapters.isEmpty else { return nil }
        let key = manga.seriesKey
        let options = model.library.readerOptions(for: key)
        let eligible = options.filtered(chapters, query: "", manga: manga, local: local,
                                        completed: completed, stars: model.library.starredChapters ?? [])
        let links = Set(eligible.map(\.url))
        if let latest = local.values.filter({ $0.onlineSeries == key && $0.opened != nil && !$0.completed && links.contains($0.chapterLink ?? "") })
            .max(by: { ($0.opened ?? .distantPast) < ($1.opened ?? .distantPast) }), onDisk.contains(latest.id) {
            return ResumeTarget(label: "Resume", help: "Resume \(latest.title)", disabled: false) {
                model.seriesDetail = nil; model.open(latest.id)
            }
        }
        guard let next = options.readingOrder(eligible).first(where: { ch in
            let origin = manga.origin(for: ch)
            return !(local[origin]?.completed ?? completed.contains(origin))
        }) else { return nil }
        let origin = manga.origin(for: next)
        let saved = local[origin].flatMap { onDisk.contains($0.id) ? $0 : nil }
        guard saved != nil || manga.id >= 0 else { return nil }
        let hasRead = eligible.contains { ch in
            let itemOrigin = manga.origin(for: ch)
            return local[itemOrigin]?.completed == true || completed.contains(itemOrigin)
        }
        return ResumeTarget(
            label: hasRead ? "Resume" : "Start",
            help: "\(hasRead ? "Resume" : "Start") \(next.name)",
            disabled: saved == nil && (model.extensions.busy || queued.contains(origin))
        ) {
            if let saved { model.seriesDetail = nil; model.open(saved.id) }
            else { model.extensions.read(next, manga: manga, in: model) }
        }
    }

    private func clearFilters() {
        query = ""; searching = false
        var options = model.library.options(for: manga.seriesKey)
        guard options.hasFilters else { return }
        options.clearFilters()
        model.library.setOptions(options, for: manga.seriesKey)
    }

    private func mark(_ items: [OnlineChapter], read: Bool) {
        model.markChapters(Set(items.map(manga.origin)), read: read)
        exitSelection()
    }
}

private struct ChapterRowView: View {
    let model: LibraryModel
    let manga: OnlineManga
    let item: OnlineChapter
    let saved: Chapter?
    let savedOnDisk: Bool
    let queued: Bool
    let streaming: Bool
    let read: Bool
    let starred: Bool
    let isNew: Bool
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
    let deleteDownload: (() -> Void)?
    @State private var hovered = false

    private var subtitle: String {
        var parts = [String]()
        if options.showDates, let date = item.uploaded { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        if let saved, !saved.completed, saved.page > 0, saved.page < saved.count { parts.append("Page \(saved.page + 1)") }
        if options.showGroups, let group = item.scanlator, !group.isEmpty { parts.append(group) }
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
                            if isNew { Circle().fill(Color.indigo).frame(width: 6, height: 6) }
                            if starred { Image(systemName: "bookmark.fill").font(.caption2).foregroundStyle(.tint) }
                            Text(item.title(numberOnly: options.numberOnly)).font(.subheadline.weight(.medium))
                                .lineLimit(1).foregroundStyle(read ? .secondary : .primary)
                        }
                        if streaming {
                            Text(model.extensions.work ?? "Downloading…").font(.caption).foregroundStyle(.secondary)
                        } else if let missing = saved?.missingPages {
                            Text("\(missing) unavailable").font(.caption).foregroundStyle(.orange)
                        } else if !subtitle.isEmpty {
                            Text(subtitle).font(.caption).foregroundStyle(read ? .tertiary : .secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8).contentShape(Rectangle())
            }.buttonStyle(.plain).help(item.name)

            DownloadStatusIcon(streaming: streaming, queued: queued, downloaded: savedOnDisk,
                               hasMissing: saved?.missingPages != nil, canDownload: manga.id >= 0, onDownload: download)
        }
        .padding(.horizontal, 16)
        .background(selected ? Color.accentColor.opacity(0.14) : hovered ? Color.primary.opacity(0.045) : .clear)
        .onHover { hovered = $0 }
        .contextMenu {
            Button(savedOnDisk ? (saved?.opened == nil ? "Read Offline" : "Resume") : "Read", action: open)
            if savedOnDisk && saved?.missingPages != nil && !streaming { Button("Retry Download", action: download) }
            else if !savedOnDisk && !queued && manga.id >= 0 { Button("Download", action: download) }
            if let deleteDownload { Button("Delete Download", role: .destructive, action: deleteDownload) }
            Divider()
            Button(starred ? "Remove Bookmark" : "Bookmark", action: toggleBookmark)
            Button(read ? "Mark as Unread" : "Mark as Read", action: toggleRead)
            Button("Mark Previous Chapters as Read", action: markPreviousRead)
            Divider()
            Button(selected ? "Deselect" : "Select", action: selecting ? toggleSelect : startSelecting)
        }
    }
}
