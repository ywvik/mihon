import SwiftUI

struct UpdatesView: View {
    @Bindable var model: LibraryModel
    @State private var selecting = false
    @State private var selection = Set<String>()

    private func dayTitle(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.year().month().day())
    }

    private func exitSelection() {
        selection.removeAll()
        selecting = false
    }

    private func downloadItems(_ items: [LibraryUpdateItem]) {
        let grouped = Dictionary(grouping: items.filter { $0.entry.manga.id >= 0 }, by: { $0.entry.id })
        for group in grouped.values {
            guard let manga = group.first?.entry.manga else { continue }
            model.enqueue(manga, chapters: group.map(\.chapter).reversed())
        }
    }

    var body: some View {
        let updates = model.pendingUpdates
        let local = model.chaptersByOrigin
        let onDisk = model.existingChapterFiles
        let queued = Set((model.library.queue ?? []).map(\.id))
        let days = Dictionary(grouping: updates) { Calendar.current.startOfDay(for: $0.discovered) }
        let selectedItems = updates.filter { selection.contains($0.id) }
        let bottomPad: CGFloat = selecting ? 76 : (model.library.displayOptions.interfaceStyle == .floatingDock ? 72 : 18)

        Group {
            if updates.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if let lastCheck = model.library.lastCheck {
                            Text("Last updated \(lastCheck.formatted(.relative(presentation: .named)))")
                                .font(.caption).italic().foregroundStyle(.secondary)
                                .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 6)
                        }
                        ForEach(days.keys.sorted(by: >), id: \.self) { day in
                            Text(dayTitle(day)).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 6)
                            ForEach(days[day] ?? []) { item in
                                let saved = local[item.origin]
                                UpdateRowView(
                                    model: model, item: item, saved: saved,
                                    savedOnDisk: saved.map { onDisk.contains($0.id) } ?? false,
                                    queued: queued.contains(item.origin),
                                    streaming: saved != nil && model.stream?.chapter.id == saved?.id,
                                    selecting: selecting,
                                    selected: selection.contains(item.id),
                                    toggleSelect: {
                                        if !selection.insert(item.id).inserted { selection.remove(item.id) }
                                    },
                                    startSelecting: {
                                        selecting = true
                                        selection.insert(item.id)
                                    }
                                )
                                Divider().padding(.leading, 72)
                            }
                        }
                    }.padding(.bottom, bottomPad)
                }
                .overlay(alignment: .bottom) {
                    if selecting {
                        selectionBar(all: updates, selected: selectedItems)
                            .padding(.bottom, 16)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.snappy(duration: 0.2), value: selecting)
            }
        }
        .searchable(text: $model.query, prompt: "Search updates")
        .toolbar {
            if !updates.isEmpty {
                ToolbarItemGroup {
                    Button {
                        downloadItems(updates)
                    } label: { Label("Download All New", systemImage: "arrow.down.circle") }
                    .help("Download all new chapters")
                    Button {
                        if selecting { exitSelection() } else { selecting = true }
                    } label: { Label(selecting ? "Done" : "Select", systemImage: "checkmark.circle") }
                    .help(selecting ? "Done selecting" : "Select updates")
                }
            }
            ToolbarItem {
                Button { model.checkUpdates() } label: { Label("Check for Updates", systemImage: "arrow.clockwise") }
                    .disabled(!model.canCheck).help("Check library for new chapters (⌘R)")
            }
        }
    }

    private func selectionBar(all: [LibraryUpdateItem], selected: [LibraryUpdateItem]) -> some View {
        let stars = model.library.starredChapters ?? []
        return HStack(spacing: 8) {
            Button { exitSelection() } label: {
                Image(systemName: "xmark").frame(width: 26, height: 26).contentShape(Circle())
            }.buttonStyle(.plain).help("Cancel selection")
            Text("\(selected.count) selected").font(.callout.weight(.semibold)).monospacedDigit()
            Divider().frame(height: 16)
            Button("All") { selection = Set(all.map(\.id)) }.buttonStyle(.borderless)
            Button("Invert") { selection = Set(all.map(\.id)).subtracting(selection) }.buttonStyle(.borderless)
            Divider().frame(height: 16)
            Button {
                model.library.starredChapters = stars.union(selected.map(\.origin))
                exitSelection()
            } label: { Image(systemName: "bookmark.fill").frame(width: 28, height: 28).contentShape(Circle()) }
            .buttonStyle(.plain).disabled(selected.isEmpty).help("Bookmark")
            Button {
                model.markChapters(Set(selected.map(\.origin)), read: true)
                exitSelection()
            } label: { Image(systemName: "checkmark").frame(width: 28, height: 28).contentShape(Circle()) }
            .buttonStyle(.plain).disabled(selected.isEmpty).help("Mark as read")
            Button {
                downloadItems(selected)
                exitSelection()
            } label: { Image(systemName: "arrow.down.circle").frame(width: 28, height: 28).contentShape(Circle()) }
            .buttonStyle(.plain).disabled(selected.isEmpty).help("Download selected")
            Button {
                for item in selected { model.dismissUpdate(item) }
                exitSelection()
            } label: { Image(systemName: "eye.slash").frame(width: 28, height: 28).contentShape(Circle()) }
            .buttonStyle(.plain).disabled(selected.isEmpty).help("Dismiss selected")
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .liquidGlass(in: Capsule()).contentShape(Capsule())
    }

    @ViewBuilder
    private var emptyState: some View {
        if !model.query.isEmpty {
            ContentUnavailableView.search(text: model.query)
        } else if model.library.following.isEmpty {
            ContentUnavailableView {
                Label("No manga in your library", systemImage: "sparkles")
            } description: {
                Text("Add manga to your library from Browse or History to see newly released chapters here.")
            } actions: {
                Button("Browse Sources") { model.openExtensions() }.buttonStyle(.borderedProminent)
                if model.library.chapters.contains(where: { $0.opened != nil }) {
                    Button("Open History") { model.shelf = .history }
                }
            }
        } else {
            ContentUnavailableView {
                Label("No recent updates", systemImage: "sparkles")
            } description: {
                if let lastCheck = model.library.lastCheck {
                    Text("Last checked \(lastCheck.formatted(.relative(presentation: .named))). New chapters released after your last check will appear here.")
                } else {
                    Text("New chapters for manga in your library will appear here when you check for updates.")
                }
            } actions: {
                Button("Check for Updates") { model.checkUpdates() }.buttonStyle(.borderedProminent).disabled(!model.canCheck)
            }
        }
    }
}

private struct UpdateRowView: View {
    let model: LibraryModel
    let item: LibraryUpdateItem
    let saved: Chapter?
    let savedOnDisk: Bool
    let queued: Bool
    let streaming: Bool
    let selecting: Bool
    let selected: Bool
    let toggleSelect: () -> Void
    let startSelecting: () -> Void
    @State private var hovered = false

    private func openChapter() {
        if let saved, savedOnDisk { model.open(saved.id) }
        else if item.entry.manga.id >= 0 && !model.extensions.busy && !queued {
            model.extensions.read(item.chapter, manga: item.entry.manga, in: model)
        }
    }

    private func downloadChapter() {
        guard item.entry.manga.id >= 0 else { return }
        model.enqueue(item.entry.manga, chapters: [item.chapter])
    }

    var body: some View {
        HStack(spacing: 12) {
            if selecting {
                Button(action: toggleSelect) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .font(.system(size: 16))
                }.buttonStyle(.plain)
            }
            Button {
                if selecting { toggleSelect() } else { model.seriesDetail = item.entry }
            } label: {
                MangaCover(model: model, manga: item.entry.manga).frame(width: 42)
            }.buttonStyle(.plain).help("Open \(item.entry.manga.title)")

            Button(action: selecting ? toggleSelect : openChapter) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.entry.manga.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    HStack(spacing: 5) {
                        Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                        Text(item.chapter.name).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if streaming {
                        Text(model.extensions.work ?? "Downloading…").font(.caption).foregroundStyle(.secondary)
                    } else if let group = item.chapter.scanlator, !group.isEmpty {
                        Text(group).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6).contentShape(Rectangle())
            }.buttonStyle(.plain)

            DownloadStatusIcon(streaming: streaming, queued: queued, downloaded: savedOnDisk,
                               hasMissing: saved?.missingPages != nil, canDownload: item.entry.manga.id >= 0,
                               onDownload: downloadChapter)
        }
        .padding(.horizontal, 18).padding(.vertical, 4)
        .background(selected ? Color.accentColor.opacity(0.14) : hovered ? Color.primary.opacity(0.045) : .clear)
        .onHover { hovered = $0 }
        .contextMenu {
            Button(savedOnDisk ? "Read Offline" : "Read", action: openChapter)
            if !savedOnDisk && !queued && item.entry.manga.id >= 0 { Button("Download", action: downloadChapter) }
            if savedOnDisk, let saved, model.isManagedDownload(saved) {
                Button("Delete Download", role: .destructive) { _ = model.deleteDownloads(for: [item.origin]) }
            }
            Button("Open Manga") { model.seriesDetail = item.entry }
            Divider()
            Button("Mark as Read") { model.markChapters([item.origin], read: true) }
            Button("Dismiss Update") { model.dismissUpdate(item) }
            Divider()
            Button(selected ? "Deselect" : "Select", action: selecting ? toggleSelect : startSelecting)
        }
    }
}
