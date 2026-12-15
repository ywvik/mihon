import SwiftUI

struct LibraryView: View {
    @Bindable var model: LibraryModel
    @State private var categoryItem: Chapter?
    @State private var newCategory = ""
    @State private var removing: Chapter?
    @State private var columnVisibility = NavigationSplitViewVisibility.automatic
    @AppStorage("coverSize") private var coverSize = 148.0
    @AppStorage("listStyle") private var listStyle = false

    private var subtitleText: String {
        guard ![.extensions, .browse, .more].contains(model.shelf) else { return "" }
        let items = visibleItems
        let follows = model.matchingSeries
        var parts = [String]()
        if !follows.isEmpty { parts.append("\(follows.count) followed") }
        if !items.isEmpty { parts.append("\(items.count) " + (items.count == 1 ? "chapter" : "chapters")) }
        return parts.joined(separator: " · ")
    }

    private var visibleItems: [Chapter] {
        model.filtered.filter { item in
            guard let folder = model.selectedSeries else { return true }
            return item.url.deletingLastPathComponent() == folder
        }
    }

    var body: some View {
        let browsing = model.shelf == .extensions
        let collectionShelf = !browsing && ![.browse, .more].contains(model.shelf)
        return NavigationSplitView(columnVisibility: $columnVisibility) {
            LibraryNavigation(model: model)
                .navigationSplitViewColumnWidth(min: 165, ideal: 192, max: 230)
        } detail: {
            NavigationStack {
                detail
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(browsing ? (model.extensions.title?.title ?? model.extensions.source?.name ?? "Browse") : model.selectedSeries?.lastPathComponent ?? model.shelf.title)
            .navigationSubtitle(subtitleText)
            .overlay(alignment: .bottomTrailing) {
                if let status = model.status, !status.isEmpty {
                    Text(status)
                        .font(.callout)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .liquidGlass(in: Capsule())
                        .padding(16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.22), value: model.status)
            .toolbar {
                if model.selectedSeries != nil {
                    ToolbarItem(placement: .navigation) {
                        Button("All Series", systemImage: "chevron.backward") {
                            model.selectedSeries = nil
                            model.query = ""
                        }.keyboardShortcut("[")
                    }
                }
                if collectionShelf && (!model.library.chapters.isEmpty || !model.library.following.isEmpty) {
                    if model.selectedSeries == nil && model.shelf != .bookmarks {
                        ToolbarItem {
                            Picker("View", selection: $listStyle) {
                                Image(systemName: "square.grid.2x2").help("Grid").tag(false)
                                Image(systemName: "list.bullet").help("List").tag(true)
                            }.pickerStyle(.segmented).labelsHidden()
                        }
                    }
                    ToolbarItemGroup {
                        if model.shelf != .history {
                            Button { model.checkUpdates() } label: {
                                Label("Check for New Chapters", systemImage: "arrow.clockwise")
                            }.disabled(!model.canCheck).help("Check library (⌘R)")
                        }
                        Menu {
                            if ![.updates, .history].contains(model.shelf) {
                                Picker("Sort by", selection: $model.order) {
                                    ForEach(Ordering.allCases) { Text($0.rawValue).tag($0) }
                                }.pickerStyle(.inline)
                                if model.shelf == .library {
                                    Toggle("Hide Completed", isOn: $model.library.preferences.hideRead)
                                }
                                Divider()
                            }
                            Button("Larger Covers") { coverSize = min(260, coverSize + 20) }.disabled(listStyle || coverSize >= 260)
                            Button("Smaller Covers") { coverSize = max(110, coverSize - 20) }.disabled(listStyle || coverSize <= 110)
                        } label: { Label("Display Options", systemImage: "slider.horizontal.3") }
                    }
                }
                ToolbarItem {
                    if !browsing, let jobs = model.library.queue, !jobs.isEmpty {
                        Button { model.showDownloads = true } label: {
                            Label("Downloads (\(jobs.count))", systemImage: "arrow.down.circle")
                        }.help(model.downloadProgress.isEmpty ? "Downloads" : model.downloadProgress)
                    }
                }
                if collectionShelf && model.shelf != .history {
                    ToolbarItem {
                        Button { model.choose() } label: { Label("Add Manga", systemImage: "plus") }.help("Add manga (⌘O)")
                    }
                }
            }
        }
        .sheet(isPresented: $model.showStatistics) { StatisticsView(model: model) }
        .sheet(item: $model.seriesDetail) { entry in SeriesDetail(model: model, entry: entry) }
        .onChange(of: model.selectionHasContent, initial: true) {
            guard !model.selectionHasContent else { return }
            model.selectedSeries = nil
            if !model.selectionHasContent { model.shelf = .library }
        }
        .onChange(of: model.shelf) {
            model.query = ""
            model.selectedSeries = nil
        }
        .alert("New Category", isPresented: Binding(get: { categoryItem != nil }, set: { if !$0 { categoryItem = nil } }),
               presenting: categoryItem) { item in
            TextField("Category name", text: $newCategory)
            Button("Add") {
                let name = newCategory.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { model.edit(item.id) { $0.categories.insert(name) } }
                newCategory = ""
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Remove from library?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { item in
            Button("Remove", role: .destructive) {
                model.library.chapters.removeAll { $0.id == item.id }
                model.library.folders.removeAll { $0 == item.id }
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text("This removes “\(item.title)” and its progress. Your files stay on disk. A watched parent folder can add it again.")
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.shelf {
        case .extensions: ExtensionsView(model: model, center: model.extensions)
        case .browse: BrowseView(model: model)
        case .more: MoreView(model: model)
        case .history:
            HistoryView(model: model, list: listStyle) { item, remove in
                chapterEntry(item, list: listStyle, removeHistory: remove)
            }
        case .library where model.library.chapters.isEmpty && model.library.following.isEmpty:
            WelcomeView(model: model)
        default: collection.searchable(text: $model.query, prompt: "Search manga")
        }
    }

    @ViewBuilder private var collection: some View {
        let items = visibleItems
        let follows = model.matchingSeries
        if items.isEmpty && follows.isEmpty {
            if !model.query.isEmpty {
                ContentUnavailableView {
                    Label("No matching manga", systemImage: "magnifyingglass")
                } actions: { Button("Clear Search") { model.query = "" } }
            } else if model.downloadedOnly && !model.library.following.isEmpty {
                ContentUnavailableView {
                    Label("No local chapters here", systemImage: "arrow.down.circle")
                } actions: { Button("Show All Manga") { model.downloadedOnly = false } }
            } else if model.shelf == .library && model.library.preferences.hideRead {
                ContentUnavailableView {
                    Label("All chapters completed", systemImage: "checkmark.circle")
                } actions: { Button("Show Completed") { model.library.preferences.hideRead = false } }
            }
        } else {
            ScrollView {
                if model.shelf == .library && model.selectedSeries == nil && model.query.isEmpty {
                    let recent = model.recentSeries
                    if !recent.isEmpty { ReadingShelf(model: model, items: recent) }
                }
                if !follows.isEmpty {
                    FollowingView(model: model, entries: follows)
                    if !items.isEmpty {
                        Text("On This Mac").font(.title3.bold())
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18)
                    }
                }
                let list = listStyle || model.selectedSeries != nil || model.shelf == .bookmarks
                MangaGrid(list: list) {
                    if !list && model.shelf == .library && model.query.isEmpty {
                        let groups = Dictionary(grouping: items) { $0.series.isEmpty ? $0.url : $0.url.deletingLastPathComponent() }
                        ForEach(items) { item in
                            let key = item.series.isEmpty ? item.url : item.url.deletingLastPathComponent()
                            if let chapters = groups[key], chapters.count > 1 {
                                if item.id == chapters.first?.id { seriesCard(key, chapters: chapters) }
                            } else {
                                chapterEntry(item, list: false)
                            }
                        }
                    } else {
                        ForEach(items) { item in chapterEntry(item, list: list) }
                    }
                }.padding(.horizontal, 18).padding(.vertical, list ? 6 : 14)
            }.id(model.shelf)
        }
    }

    private func seriesCard(_ folder: URL, chapters: [Chapter]) -> some View {
        let ordered = chapters.sorted(by: LibraryModel.compare)
        let remaining = ordered.filter { !$0.completed }
        let latest = remaining.filter { $0.opened != nil }.max {
            ($0.opened ?? .distantPast) < ($1.opened ?? .distantPast)
        }
        let next = latest ?? remaining.first ?? ordered[0]
        return VStack(alignment: .leading, spacing: 8) {
            MangaEntry(list: false, cover: MangaCover(model: model, item: ordered[0]),
                       title: folder.lastPathComponent, subtitle: "",
                       caption: remaining.isEmpty ? "Completed" : "\(remaining.count) unread",
                       open: { model.selectedSeries = folder }) {
                Label(String(chapters.count), systemImage: "square.stack.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .liquidGlass(in: Capsule(), tint: .black.opacity(0.48))
                    .environment(\.colorScheme, .dark)
                    .allowsHitTesting(false)
            }
            Button { model.open(next.id, at: remaining.isEmpty ? 0 : nil) } label: {
                Label(next.title, systemImage: "play.fill").font(.callout).lineLimit(1)
            }.buttonStyle(.link).help("Read \(next.title)")
        }
    }

    private func chapterEntry(_ item: Chapter, list: Bool, removeHistory: (() -> Void)? = nil) -> some View {
        let title = item.series.isEmpty ? item.title : item.series
        let subtitle = item.series.isEmpty ? item.author : item.title
        return MangaEntry(list: list, cover: MangaCover(model: model, item: item),
                          title: title, subtitle: subtitle, caption: detail(item),
                          progress: item.opened == nil ? nil : item.progress,
                          open: { model.open(item.id) }) {
            if model.shelf == .bookmarks {
                Menu("\(item.bookmarks.count) saved") {
                    ForEach(item.bookmarks.sorted(), id: \.self) { index in
                        Button("Page \(index + 1)") { model.open(item.id, at: index) }
                    }
                }.fixedSize()
            }
            Button { model.edit(item.id) { $0.favorite.toggle() } } label: {
                Image(systemName: item.favorite ? "heart.fill" : "heart")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(item.favorite ? .pink : .white)
                    .frame(width: 28, height: 28)
                    .liquidGlass(in: Circle(), interactive: true, tint: .black.opacity(0.48))
                    .contentShape(Circle())
                    .environment(\.colorScheme, .dark)
            }.buttonStyle(.plain).help(item.favorite ? "Remove from favorites" : "Favorite")
            if let removeHistory {
                Button(action: removeHistory) {
                    Image(systemName: "trash")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .liquidGlass(in: Circle(), interactive: true, tint: .black.opacity(0.48))
                        .contentShape(Circle())
                        .environment(\.colorScheme, .dark)
                }.buttonStyle(.plain).help("Remove from History")
            } else if list {
                Menu { menu(item) } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
            }
        }.contextMenu { menu(item) }
    }

    private func detail(_ item: Chapter) -> String {
        let progress: String
        if let count = item.missingPages { progress = "\(count) unavailable · Retry in Extensions" }
        else if item.completed { progress = "Completed" }
        else if item.opened != nil { progress = "Page \(item.page + 1) of \(item.count)" }
        else { progress = "Unread" }
        if model.shelf == .history, let date = item.opened {
            return "\(date.formatted(date: .omitted, time: .shortened)) · \(progress)"
        }
        if model.shelf == .updates {
            return "\(item.added.formatted(date: .abbreviated, time: .shortened)) · \(progress)"
        }
        return progress
    }

    @ViewBuilder private func menu(_ item: Chapter) -> some View {
        Button("Read") { model.open(item.id) }
        if item.coverPage != nil {
            Button("Reset Cover") { model.edit(item.id) { $0.coverPage = nil } }
        }
        Button("Read from Beginning") { model.open(item.id, at: 0) }
        Button(item.completed ? "Mark Unread" : "Mark Completed") {
            model.edit(item.id) {
                $0.completed.toggle()
                if !$0.completed { $0.page = 0; $0.opened = nil }
            }
        }
        Button(item.favorite ? "Remove from Favorites" : "Add to Favorites") { model.edit(item.id) { $0.favorite.toggle() } }
        Menu("Categories") {
            ForEach(model.categories, id: \.self) { name in
                Toggle(name, isOn: Binding(get: { item.categories.contains(name) }, set: { include in
                    model.edit(item.id) {
                        if include { $0.categories.insert(name) } else { $0.categories.remove(name) }
                    }
                }))
            }
            Button("New Category…") { newCategory = ""; categoryItem = item }
        }
        if item.opened != nil { Button("Remove from History") { model.edit(item.id) { $0.opened = nil } } }
        Divider()
        if item.origin?.scheme == "mihon-source" && item.missingPages == nil {
            Button("Export Chapter as CBZ…") { model.exportArchive(item) }
        }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        ShareLink(item: item.url)
        Button("Remove from Library…", role: .destructive) { removing = item }
    }
}
