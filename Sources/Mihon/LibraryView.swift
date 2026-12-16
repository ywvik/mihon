import SwiftUI

struct LibraryView: View {
    @Bindable var model: LibraryModel
    @State private var categoryItem: Chapter?
    @State private var newCategory = ""
    @State private var removing: Chapter?
    @State private var showLibrarySettings = false
    @State private var selectingLibrary = false
    @State private var selectedLibraryIDs = Set<String>()
    @State private var confirmingBatchRemove = false
    @State private var columnVisibility = NavigationSplitViewVisibility.automatic
    @AppStorage("coverSize") private var coverSize = 148.0
    @AppStorage("listStyle") private var listStyle = false

    private struct PreparedItem: Identifiable {
        enum Kind {
            case followed(FollowedSeries, local: [Chapter])
            case series(URL, [Chapter])
            case single(Chapter)
        }
        let id: String
        let kind: Kind
        let title: String
        let categories: Set<String>
        let total: Int
        let unread: Int
        let downloaded: Int
        let started: Bool
        let bookmarked: Bool
        let completed: Bool
        let latestChapter: Date
        let latestAdded: Date
        let latestOpened: Date
        let inProgress: Chapter?
    }

    private var groupsManga: Bool {
        switch model.shelf {
        case .library, .favorites, .category: true
        default: false
        }
    }

    private var effectiveList: Bool { listStyle || model.library.displayOptions.displayMode.isList }
    private var effectiveGridMode: LibraryDisplayOptions.Mode {
        let mode = model.library.displayOptions.displayMode
        return mode.isList ? .comfortableGrid : mode
    }
    private var activeFollowed: FollowedSeries? { model.selectedFollowedKey.flatMap { model.library.subscriptions?[$0] } }
    private var inDetailPage: Bool { model.selectedSeries != nil || activeFollowed != nil }

    private var visibleItems: [Chapter] {
        model.filtered.filter { item in
            guard let folder = model.selectedSeries else { return true }
            return item.url.deletingLastPathComponent() == folder
        }
    }

    private var continueItems: [Chapter] {
        var seen = Set<String>()
        return visibleItems.filter { seen.insert($0.seriesIdentifier).inserted }
    }

    private struct LibrarySnapshot {
        let all: [PreparedItem]
        let visible: [PreparedItem]
        static let empty = LibrarySnapshot(all: [], visible: [])
    }

    // Precomputes metrics once per item so sorting and filtering do O(N) work with no I/O inside comparators.
    private func buildLibrarySnapshot() -> LibrarySnapshot {
        let options = model.library.displayOptions
        let follows = model.matchingSeries
        let followedKeys = Set(follows.map(\.id))
        let completedSet = model.library.onlineRead ?? []
        let stars = model.library.starredChapters ?? []

        var localByFollow = [String: [Chapter]]()
        let onDisk = model.existingChapterFiles
        for ch in model.library.chapters {
            if let key = ch.sourceSeriesKey, followedKeys.contains(key) {
                localByFollow[key, default: []].append(ch)
            }
        }

        var all = [PreparedItem]()
        all.reserveCapacity(follows.count + visibleItems.count)

        for entry in follows {
            let local = localByFollow[entry.id] ?? []
            let localByOrigin = Dictionary(local.compactMap { ch in ch.origin.map { ($0, ch) } },
                                           uniquingKeysWith: { first, _ in first })
            let total = entry.chapters.count
            let unread = entry.chapters.reduce(0) { acc, ch in
                let origin = entry.manga.origin(for: ch)
                return acc + ((localByOrigin[origin]?.completed ?? completedSet.contains(origin)) ? 0 : 1)
            }
            let downloaded = local.reduce(0) { $0 + (onDisk.contains($1.id) ? 1 : 0) }
            let started = local.contains { $0.opened != nil }
                || entry.chapters.contains { completedSet.contains(entry.manga.origin(for: $0)) }
            let bookmarked = local.contains { !$0.bookmarks.isEmpty }
                || entry.chapters.contains { stars.contains(entry.manga.origin(for: $0)) }
            let done = entry.manga.status?.uppercased() == "COMPLETED" || (total > 0 && unread == 0)
            let inProgress = local.filter { $0.opened != nil && !$0.completed }
                .max { ($0.opened ?? .distantPast) < ($1.opened ?? .distantPast) }
            all.append(PreparedItem(
                id: "followed:\(entry.id)", kind: .followed(entry, local: local),
                title: entry.manga.title, categories: entry.categories,
                total: total, unread: unread, downloaded: downloaded,
                started: started, bookmarked: bookmarked, completed: done,
                latestChapter: entry.chapters.compactMap(\.uploaded).max() ?? .distantPast,
                latestAdded: local.map(\.added).max() ?? .distantPast,
                latestOpened: local.compactMap(\.opened).max() ?? .distantPast,
                inProgress: inProgress
            ))
        }

        let standalone = visibleItems.filter { item in
            guard let key = item.sourceSeriesKey else { return true }
            return !followedKeys.contains(key)
        }
        let byFolder = Dictionary(grouping: standalone) { $0.series.isEmpty ? $0.url : $0.url.deletingLastPathComponent() }
        for (folder, chapters) in byFolder {
            if chapters.count > 1 || (chapters.count == 1 && !chapters[0].series.isEmpty) {
                let ordered = chapters.sorted(by: LibraryModel.compare)
                let unread = ordered.reduce(0) { $0 + ($1.completed ? 0 : 1) }
                let inProgress = ordered.filter { !$0.completed && $0.opened != nil }
                    .max { ($0.opened ?? .distantPast) < ($1.opened ?? .distantPast) }
                all.append(PreparedItem(
                    id: "series:\(folder.absoluteString)", kind: .series(folder, ordered),
                    title: ordered.first(where: { !$0.series.isEmpty })?.series ?? folder.lastPathComponent,
                    categories: Set(ordered.flatMap(\.categories)),
                    total: ordered.count, unread: unread, downloaded: ordered.count,
                    started: ordered.contains { $0.opened != nil || $0.completed },
                    bookmarked: ordered.contains { !$0.bookmarks.isEmpty },
                    completed: unread == 0,
                    latestChapter: ordered.map(\.added).max() ?? .distantPast,
                    latestAdded: ordered.map(\.added).max() ?? .distantPast,
                    latestOpened: ordered.compactMap(\.opened).max() ?? .distantPast,
                    inProgress: inProgress
                ))
            } else if let only = chapters.first {
                all.append(PreparedItem(
                    id: "single:\(only.id.absoluteString)", kind: .single(only),
                    title: only.series.isEmpty ? only.title : only.series,
                    categories: only.categories,
                    total: 1, unread: only.completed ? 0 : 1, downloaded: 1,
                    started: only.opened != nil || only.completed,
                    bookmarked: !only.bookmarks.isEmpty,
                    completed: only.completed,
                    latestChapter: only.added, latestAdded: only.added,
                    latestOpened: only.opened ?? .distantPast,
                    inProgress: (only.opened != nil && !only.completed) ? only : nil
                ))
            }
        }

        let filtered = all.filter { item in
            if model.shelf == .library, let cat = model.activeCategory, !item.categories.contains(cat) { return false }
            if model.shelf == .library && model.library.preferences.hideRead && item.total > 0 && item.unread == 0 { return false }
            guard model.shelf == .library else { return true }
            let dlFilter = model.downloadedOnly ? .yes : options.downloaded
            return dlFilter.matches(item.downloaded > 0)
                && options.unread.matches(item.unread > 0)
                && options.started.matches(item.started)
                && options.bookmarked.matches(item.bookmarked)
                && options.completed.matches(item.completed)
        }

        let seed = model.randomSeed
        let asc = options.ascending
        let sorted = filtered.sorted { a, b in
            switch options.sort {
            case .alphabetical:
                let cmp = a.title.localizedStandardCompare(b.title)
                return asc ? cmp == .orderedAscending : cmp == .orderedDescending
            case .lastRead: return comparePair(a.latestOpened, b.latestOpened, a.title, b.title, asc: asc)
            case .unreadCount: return comparePair(a.unread, b.unread, a.title, b.title, asc: asc)
            case .totalChapters: return comparePair(a.total, b.total, a.title, b.title, asc: asc)
            case .latestChapter: return comparePair(a.latestChapter, b.latestChapter, a.title, b.title, asc: asc)
            case .dateAdded: return comparePair(a.latestAdded, b.latestAdded, a.title, b.title, asc: asc)
            case .random: return stableHash(a.id, seed: seed) < stableHash(b.id, seed: seed)
            }
        }
        return LibrarySnapshot(all: all, visible: sorted)
    }

    private func comparePair<T: Comparable>(_ a: T, _ b: T, _ titleA: String, _ titleB: String, asc: Bool) -> Bool {
        if a != b { return asc ? a < b : a > b }
        return titleA.localizedStandardCompare(titleB) == .orderedAscending
    }

    private func stableHash(_ text: String, seed: UInt64) -> UInt64 {
        text.utf8.reduce(14695981039346656037 ^ seed) { ($0 ^ UInt64($1)) &* 1099511628211 }
    }

    private func subtitle(for entries: [PreparedItem]) -> String {
        guard ![.extensions, .browse, .more].contains(model.shelf) else { return "" }
        let studio = model.library.displayOptions.interfaceStyle == .studio
        if !studio, let followed = activeFollowed {
            return followed.chapters.count == 1 ? "1 chapter" : "\(followed.chapters.count) chapters"
        }
        if model.shelf == .updates {
            let count = model.pendingUpdates.count
            return count == 0 ? "" : (count == 1 ? "1 new chapter" : "\(count) new chapters")
        }
        if !studio, model.selectedSeries != nil {
            let items = visibleItems
            let unread = items.filter { !$0.completed }.count
            let label = items.count == 1 ? "1 chapter" : "\(items.count) chapters"
            return unread == 0 ? "\(label) · Completed" : "\(label) · \(unread) unread"
        }
        if groupsManga { return entries.isEmpty ? "" : "\(entries.count) manga" }
        if model.shelf == .current {
            let count = continueItems.count
            return count == 0 ? "" : "\(count) in progress"
        }
        let count = visibleItems.count
        return count == 0 ? "" : "\(count) " + (count == 1 ? "chapter" : "chapters")
    }

    private var windowTitle: String {
        if model.shelf == .extensions { return model.extensions.title?.title ?? model.extensions.source?.name ?? "Browse" }
        if model.library.displayOptions.interfaceStyle != .studio {
            if let followed = activeFollowed { return followed.manga.title }
            if let folder = model.selectedSeries { return folder.lastPathComponent }
        }
        return model.shelf.title
    }

    @ViewBuilder
    private func layoutShell(snapshot: LibrarySnapshot, style: InterfaceStyle) -> some View {
        switch style {
        case .floatingGlass:
            NavigationSplitView(columnVisibility: $columnVisibility) {
                LibraryNavigation(model: model)
                    .navigationSplitViewColumnWidth(min: 165, ideal: 192, max: 230)
            } detail: {
                contentPane(snapshot: snapshot, style: style)
            }
        case .floatingDock:
            contentPane(snapshot: snapshot, style: style)
                .overlay(alignment: .bottom) {
                    if !inDetailPage && !selectingLibrary && !(model.shelf == .extensions && model.extensions.title != nil) {
                        FloatingNavigationDock(model: model)
                            .padding(.bottom, 14)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.snappy(duration: 0.2), value: inDetailPage || selectingLibrary)
        case .studio:
            HStack(spacing: 0) {
                StudioIconRail(model: model)
                Divider()
                contentPane(snapshot: snapshot, style: style)
            }
        }
    }

    private var categoryAlertPresented: Binding<Bool> {
        Binding(get: { categoryItem != nil }, set: { if !$0 { categoryItem = nil } })
    }

    private var removeAlertPresented: Binding<Bool> {
        Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
    }

    var body: some View {
        let style = model.library.displayOptions.interfaceStyle
        let snapshot = groupsManga ? buildLibrarySnapshot() : .empty
        withAlerts(
            layoutShell(snapshot: snapshot, style: style)
                .sheet(isPresented: $model.showStatistics) { StatisticsView(model: model) }
                .sheet(isPresented: $model.showCategories) { CategoriesSheet(model: model) }
                .sheet(item: $model.seriesDetail) { SeriesDetail(model: model, entry: $0) }
                .onChange(of: model.selectionHasContent, initial: true) {
                    guard !model.selectionHasContent else { return }
                    model.selectedSeries = nil
                    model.selectedFollowedKey = nil
                    if !model.selectionHasContent { model.shelf = .library }
                }
                .onChange(of: model.shelf) {
                    model.query = ""
                    model.selectedSeries = nil
                    model.selectedFollowedKey = nil
                    exitLibrarySelection()
                }
                .onChange(of: model.library.displayOptions.displayMode) {
                    let shouldBeList = model.library.displayOptions.displayMode.isList
                    if listStyle != shouldBeList { listStyle = shouldBeList }
                },
            visible: snapshot.visible
        )
    }

    private func withAlerts<Content: View>(_ content: Content, visible: [PreparedItem]) -> some View {
        content
            .alert("New Category", isPresented: categoryAlertPresented, presenting: categoryItem) { item in
                TextField("Category name", text: $newCategory)
                Button("Add") { addNewCategory(for: item) }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Remove from library?", isPresented: removeAlertPresented, presenting: removing) { item in
                Button("Remove", role: .destructive) { removeSingleChapter(item) }
                Button("Cancel", role: .cancel) {}
            } message: { item in
                Text("This removes “\(item.title)” and its progress. Your files stay on disk. A watched parent folder can add it again.")
            }
            .confirmationDialog(
                "Remove \(selectedLibraryIDs.count) manga from library?",
                isPresented: $confirmingBatchRemove,
                titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) { removeSelected(from: visible) }
            } message: {
                Text("Followed manga stop tracking updates. Downloaded files stay on disk.")
            }
    }

    private func addNewCategory(for item: Chapter) {
        let name = newCategory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty {
            model.library.addCategory(name)
            model.edit(item.id) { $0.categories.insert(name) }
        }
        newCategory = ""
    }

    private func removeSingleChapter(_ item: Chapter) {
        model.library.chapters.removeAll { $0.id == item.id }
        model.library.folders.removeAll { $0 == item.id }
    }

    private func contentPane(snapshot: LibrarySnapshot, style: InterfaceStyle) -> some View {
        let browsing = model.shelf == .extensions
        let collectionShelf = !browsing && ![.browse, .more, .updates].contains(model.shelf)
        let options = model.library.displayOptions
        let showBackButton = model.selectedSeries != nil && style != .studio
        return NavigationStack {
            detailContent(snapshot: snapshot, style: style)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(windowTitle)
        .navigationSubtitle(subtitle(for: snapshot.visible))
        .overlay(alignment: .bottomTrailing) {
            if let status = model.status, !status.isEmpty {
                Text(status).font(.callout).padding(.horizontal, 14).padding(.vertical, 8)
                    .liquidGlass(in: Capsule()).padding(16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.22), value: model.status)
        .toolbar {
            if showBackButton {
                ToolbarItem(placement: .navigation) {
                    Button("Library", systemImage: "chevron.backward") {
                        model.selectedSeries = nil
                        model.query = ""
                    }.keyboardShortcut("[")
                }
            }
            if collectionShelf && (!inDetailPage || style == .studio)
                && (!model.library.chapters.isEmpty || !model.library.following.isEmpty) {
                if model.shelf != .bookmarks && style != .studio {
                    ToolbarItem {
                        Picker("View", selection: Binding(
                            get: { effectiveList },
                            set: { isList in
                                listStyle = isList
                                if isList { model.library.displayOptions.displayMode = .list }
                                else if model.library.displayOptions.displayMode.isList {
                                    model.library.displayOptions.displayMode = .comfortableGrid
                                }
                            }
                        )) {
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
                    if model.shelf == .library {
                        Button { showLibrarySettings = true } label: {
                            Label("Filter & Display",
                                  systemImage: options.hasFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                                .foregroundStyle(options.hasFilters ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        }
                        .help("Filter, sort and display library")
                        .popover(isPresented: $showLibrarySettings, arrowEdge: .bottom) {
                            LibrarySettingsPopover(model: model, coverSize: $coverSize)
                        }
                        Menu {
                            Button("Quick Switcher…", systemImage: "magnifyingglass") { model.showQuickSwitcher = true }
                            Button("Open Random Entry", systemImage: "shuffle") { openRandom(from: snapshot.visible) }
                                .disabled(snapshot.visible.isEmpty)
                            Button(selectingLibrary ? "Done Selecting" : "Select Manga", systemImage: "checkmark.circle") {
                                if selectingLibrary { exitLibrarySelection() } else { selectingLibrary = true }
                            }.disabled(snapshot.visible.isEmpty)
                            Divider()
                            Button("Manage Categories…", systemImage: "tag") { model.showCategories = true }
                        } label: { Label("Library Options", systemImage: "ellipsis.circle") }
                            .menuIndicator(.hidden)
                    } else {
                        Menu {
                            if ![.history, .current].contains(model.shelf) {
                                Picker("Sort by", selection: $model.order) {
                                    ForEach(Ordering.allCases) { Text($0.rawValue).tag($0) }
                                }.pickerStyle(.inline)
                                Divider()
                            }
                            Button("Larger Covers") { coverSize = min(260, coverSize + 20) }.disabled(effectiveList || coverSize >= 260)
                            Button("Smaller Covers") { coverSize = max(110, coverSize - 20) }.disabled(effectiveList || coverSize <= 110)
                        } label: { Label("Display Options", systemImage: "slider.horizontal.3") }
                            .menuIndicator(.hidden)
                    }
                }
            }
            ToolbarItem {
                if !browsing, let jobs = model.library.queue, !jobs.isEmpty {
                    Button { model.showDownloads = true } label: {
                        Label("Downloads (\(jobs.count))", systemImage: "arrow.down.circle")
                    }.help(model.downloadProgress.isEmpty ? "Downloads" : model.downloadProgress)
                }
            }
            if collectionShelf && model.shelf != .history && (!inDetailPage || style == .studio) {
                ToolbarItem {
                    Button { model.choose() } label: { Label("Add Manga", systemImage: "plus") }.help("Add manga (⌘O)")
                }
            }
        }
    }

    @ViewBuilder
    private func detailContent(snapshot: LibrarySnapshot, style: InterfaceStyle) -> some View {
        switch model.shelf {
        case .extensions: ExtensionsView(model: model, center: model.extensions)
        case .browse: BrowseView(model: model)
        case .more: MoreView(model: model)
        case .updates: UpdatesView(model: model)
        case .history:
            HistoryView(model: model, list: effectiveList) { item, remove in
                chapterEntry(item, list: effectiveList, removeHistory: remove)
            }
        case .library where model.library.chapters.isEmpty && model.library.following.isEmpty:
            WelcomeView(model: model)
        default:
            if style == .studio && groupsManga && !snapshot.visible.isEmpty {
                studioSplit(snapshot: snapshot)
            } else if let followed = activeFollowed {
                SeriesDetail(model: model, entry: followed, inline: true) { model.selectedFollowedKey = nil }
            } else if let folder = model.selectedSeries {
                LocalSeriesView(model: model, folder: folder, chapters: visibleItems) { menu($0) }
            } else {
                collectionView(snapshot: snapshot, style: style)
                    .searchable(text: $model.query, prompt: "Search manga")
            }
        }
    }

    private func studioSplit(snapshot: LibrarySnapshot) -> some View {
        let options = model.library.displayOptions
        let selected: PreparedItem? = snapshot.visible.first { item in
            switch item.kind {
            case .followed(let entry, _): return entry.id == model.selectedFollowedKey
            case .series(let folder, _): return folder == model.selectedSeries
            case .single: return false
            }
        } ?? snapshot.visible.first

        return HStack(spacing: 0) {
            VStack(spacing: 0) {
                if model.shelf == .library && options.showCategoryTabs && !model.categories.isEmpty {
                    categoryTabsBar(all: snapshot.all, options: options)
                    Divider()
                }
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(snapshot.visible) { entry in
                            let isActive = entry.id == selected?.id
                            libraryCard(entry, list: true, options: options, highlight: isActive)
                        }
                    }.padding(8)
                }
            }
            .frame(width: 280)
            .background(.quaternary.opacity(0.18))
            Divider()
            Group {
                if let selected {
                    switch selected.kind {
                    case .followed(let entry, _):
                        SeriesDetail(model: model, entry: entry, inline: true, showBack: false)
                            .id(entry.id)
                    case .series(let folder, let chapters):
                        LocalSeriesView(model: model, folder: folder, chapters: chapters) { menu($0) }
                            .id(folder)
                    case .single(let item):
                        ContentUnavailableView {
                            Label(item.title, systemImage: "book")
                        } actions: {
                            Button("Read Now") { model.open(item.id) }.buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .searchable(text: $model.query, prompt: "Search manga")
    }

    @ViewBuilder
    private func collectionView(snapshot: LibrarySnapshot, style: InterfaceStyle) -> some View {
        let options = model.library.displayOptions
        let items = model.shelf == .current ? continueItems : visibleItems
        let isEmpty = groupsManga ? snapshot.visible.isEmpty : items.isEmpty
        let showTabs = model.shelf == .library && options.showCategoryTabs && !model.categories.isEmpty
        let bottomPad: CGFloat = selectingLibrary ? 76 : (style == .floatingDock ? 72 : 18)

        VStack(spacing: 0) {
            if showTabs {
                categoryTabsBar(all: snapshot.all, options: options)
                Divider()
            }
            if isEmpty {
                emptyCollectionView(options: options).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let list = effectiveList || model.shelf == .bookmarks
                ScrollView {
                    MangaGrid(list: list) {
                        if groupsManga {
                            ForEach(snapshot.visible) { libraryCard($0, list: list, options: options) }
                        } else {
                            ForEach(items) { chapterEntry($0, list: list) }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, list ? 8 : 14)
                    .padding(.bottom, bottomPad)
                }
                .id("\(model.shelf)-\(model.activeCategory ?? "")")
                .overlay(alignment: .bottom) {
                    if selectingLibrary && groupsManga {
                        librarySelectionBar(items: snapshot.visible)
                            .padding(.bottom, 16)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.snappy(duration: 0.2), value: selectingLibrary)
            }
        }
    }

    @ViewBuilder
    private func emptyCollectionView(options: LibraryDisplayOptions) -> some View {
        if !model.query.isEmpty {
            ContentUnavailableView {
                Label("No matching manga", systemImage: "magnifyingglass")
            } actions: {
                Button("Search Globally for “\(model.query)”") {
                    model.pendingGlobalSearch = model.query
                    model.shelf = .extensions
                }.buttonStyle(.borderedProminent)
                Button("Clear Search") { model.query = "" }
            }
        } else if model.shelf == .library && options.hasFilters {
            ContentUnavailableView {
                Label("No manga match these filters", systemImage: "line.3.horizontal.decrease.circle")
            } actions: { Button("Clear Filters") { model.library.displayOptions.clearFilters() } }
        } else if model.shelf == .library, let activeCategory = model.activeCategory {
            ContentUnavailableView {
                Label("No manga in “\(activeCategory)”", systemImage: "tag")
            } actions: { Button("Show All Manga") { model.activeCategory = nil } }
        } else if model.downloadedOnly && !model.library.following.isEmpty {
            ContentUnavailableView {
                Label("No local chapters here", systemImage: "arrow.down.circle")
            } actions: { Button("Show All Manga") { model.downloadedOnly = false } }
        } else if model.shelf == .library && model.library.preferences.hideRead
            && (!model.library.following.isEmpty || model.library.chapters.contains(where: Shelf.library.contains)) {
            ContentUnavailableView {
                Label("All chapters completed", systemImage: "checkmark.circle")
            } actions: { Button("Show Completed") { model.library.preferences.hideRead = false } }
        } else if model.shelf == .library {
            ContentUnavailableView {
                Label("Your library is empty", systemImage: "books.vertical")
            } description: {
                Text("Add manga from Browse or History to track them here, or drop local comics into this window.")
            } actions: {
                Button("Browse Sources") { model.openExtensions() }.buttonStyle(.borderedProminent)
                if model.library.chapters.contains(where: { $0.opened != nil }) {
                    Button("Open History") { model.shelf = .history }
                }
                Button("Add Local Manga") { model.choose() }
            }
        }
    }

    private func categoryTabsBar(all: [PreparedItem], options: LibraryDisplayOptions) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                categoryPill("All", count: options.showCategoryCounts ? all.count : nil, active: model.activeCategory == nil) {
                    model.activeCategory = nil
                }
                ForEach(model.categories, id: \.self) { name in
                    let count = options.showCategoryCounts ? all.filter { $0.categories.contains(name) }.count : nil
                    categoryPill(name, count: count, active: model.activeCategory == name) {
                        model.activeCategory = name
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
        }
        .mask(
            HStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 18)
            }
        )
    }

    private func categoryPill(_ title: String, count: Int?, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(.callout.weight(active ? .semibold : .regular))
                if let count {
                    Text("\(count)").font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(active ? Color.white.opacity(0.22) : Color.primary.opacity(0.08), in: Capsule())
                }
            }
            .foregroundStyle(active ? .white : .primary)
            .padding(.horizontal, 11).padding(.vertical, 5)
            .background(active ? Color.accentColor : Color.primary.opacity(0.06), in: Capsule())
            .contentShape(Capsule())
        }.buttonStyle(.plain)
    }

    private func librarySelectionBar(items: [PreparedItem]) -> some View {
        let selected = items.filter { selectedLibraryIDs.contains($0.id) }
        return HStack(spacing: 8) {
            Button { exitLibrarySelection() } label: {
                Image(systemName: "xmark").frame(width: 26, height: 26).contentShape(Circle())
            }.buttonStyle(.plain).help("Cancel selection")
            Text("\(selected.count) selected").font(.callout.weight(.semibold)).monospacedDigit()
            Divider().frame(height: 16)
            Button("All") { selectedLibraryIDs = Set(items.map(\.id)) }.buttonStyle(.borderless)
            Button("Invert") { selectedLibraryIDs = Set(items.map(\.id)).subtracting(selectedLibraryIDs) }.buttonStyle(.borderless)
            Divider().frame(height: 16)
            Menu {
                ForEach(model.categories, id: \.self) { name in
                    let allHave = !selected.isEmpty && selected.allSatisfy { $0.categories.contains(name) }
                    Button { toggleCategory(name, on: selected, enable: !allHave) } label: {
                        Label(name, systemImage: allHave ? "checkmark" : "tag")
                    }
                }
                if !model.categories.isEmpty { Divider() }
                Button("Manage Categories…") { model.showCategories = true }
            } label: { Image(systemName: "tag").frame(width: 28, height: 28).contentShape(Circle()) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .disabled(selected.isEmpty).help("Set categories")
            Button { downloadUnread(for: selected) } label: {
                Image(systemName: "arrow.down.circle").frame(width: 28, height: 28).contentShape(Circle())
            }.buttonStyle(.plain).disabled(selected.isEmpty).help("Download unread chapters")
            Button { markLibraryItems(selected, read: true) } label: {
                Image(systemName: "checkmark").frame(width: 28, height: 28).contentShape(Circle())
            }.buttonStyle(.plain).disabled(selected.isEmpty).help("Mark all read")
            Button { markLibraryItems(selected, read: false) } label: {
                Image(systemName: "eye.slash").frame(width: 28, height: 28).contentShape(Circle())
            }.buttonStyle(.plain).disabled(selected.isEmpty).help("Mark all unread")
            Button { confirmingBatchRemove = true } label: {
                Image(systemName: "trash").frame(width: 28, height: 28).contentShape(Circle())
            }.buttonStyle(.plain).foregroundStyle(.red).disabled(selected.isEmpty).help("Remove from library")
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .liquidGlass(in: Capsule()).contentShape(Capsule())
    }

    @ViewBuilder
    private func libraryCard(_ item: PreparedItem, list: Bool, options: LibraryDisplayOptions, highlight: Bool = false) -> some View {
        let isSelected = selectedLibraryIDs.contains(item.id)
        switch item.kind {
        case .followed(let entry, _):
            let subtitle: String = if let cur = item.inProgress {
                "\(cur.title) · Page \(cur.page + 1) of \(cur.count)"
            } else if entry.source != entry.manga.title { entry.source }
            else { entry.manga.author ?? "" }
            let countLabel = item.total == 1 ? "1 chapter" : "\(item.total) chapters"
            let caption = !entry.pending.isEmpty ? "\(entry.pending.count) new · \(countLabel)"
                : (item.unread > 0 ? "\(item.unread) unread · \(countLabel)" : "Completed · \(countLabel)")
            let badges: [CoverBadge] = [
                options.showDownloadBadge && item.downloaded > 0 ? CoverBadge("\(item.downloaded)", tint: .teal) : nil,
                options.showUnreadBadge ? (!entry.pending.isEmpty ? CoverBadge("\(entry.pending.count) new", tint: .indigo)
                    : (item.unread > 0 ? CoverBadge("\(item.unread)", tint: .accentColor) : nil)) : nil
            ].compactMap { $0 }

            MangaEntry(list: list, displayMode: effectiveGridMode, cover: MangaCover(model: model, manga: entry.manga),
                       title: entry.manga.title, subtitle: subtitle, caption: caption,
                       progress: item.inProgress?.progress, badges: badges, selected: isSelected, highlighted: highlight,
                       open: {
                           if selectingLibrary { toggleSelection(item.id) }
                           else { model.selectedSeries = nil; model.selectedFollowedKey = entry.id }
                       }) {
                if !selectingLibrary && options.showContinueButton, let cur = item.inProgress {
                    CardActionButton(list: list, symbol: "play.fill", label: "Resume", tint: .accentColor, borderedInList: true,
                                     help: "Read \(cur.title)") { model.open(cur.id) }
                }
            }.contextMenu {
                Button("Open Manga") { model.selectedSeries = nil; model.selectedFollowedKey = entry.id }
                if let cur = item.inProgress { Button("Continue Reading") { model.open(cur.id) } }
                Button("Check for Updates") { model.checkUpdates(only: entry.id) }.disabled(!model.canCheck)
                if entry.manga.id >= 0 && item.unread > 0 {
                    Button("Download Unread Chapters") {
                        let candidates = model.downloadCandidates(entry.manga, chapters: entry.chapters, choice: .unread(nil))
                        if !candidates.isEmpty { model.enqueue(entry.manga, chapters: candidates) }
                    }
                }
                Divider()
                Button(item.unread == 0 ? "Mark All Unread" : "Mark All Read") {
                    model.markChapters(Set(entry.chapters.map(entry.manga.origin)), read: item.unread > 0)
                }
                Menu("Categories") {
                    ForEach(model.categories, id: \.self) { name in
                        Toggle(name, isOn: Binding(get: { entry.categories.contains(name) }, set: { enable in
                            if enable { model.library.subscriptions?[entry.id]?.categories.insert(name) }
                            else { model.library.subscriptions?[entry.id]?.categories.remove(name) }
                        }))
                    }
                    if !model.categories.isEmpty { Divider() }
                    Button("Manage Categories…") { model.showCategories = true }
                }
                Button("Select") { selectingLibrary = true; selectedLibraryIDs.insert(item.id) }
                Divider()
                Button("Remove from Library", role: .destructive) {
                    model.library.subscriptions?.removeValue(forKey: entry.id)
                    if model.selectedFollowedKey == entry.id { model.selectedFollowedKey = nil }
                }
            }

        case .series(let folder, let chapters):
            let remaining = chapters.filter { !$0.completed }
            let next = item.inProgress ?? remaining.first ?? chapters[0]
            let isFavorite = chapters.contains(where: \.favorite)
            let subtitle: String = if let cur = item.inProgress {
                "\(cur.title) · Page \(cur.page + 1) of \(cur.count)"
            } else { remaining.first?.title ?? chapters.last?.title ?? "" }
            let countLabel = chapters.count == 1 ? "1 chapter" : "\(chapters.count) chapters"
            let caption = remaining.isEmpty ? "Completed · \(countLabel)" : "\(remaining.count) unread · \(countLabel)"
            let badges: [CoverBadge] = [
                options.showLocalBadge ? CoverBadge("Local", tint: .indigo) : nil,
                options.showUnreadBadge && !remaining.isEmpty ? CoverBadge("\(remaining.count)", tint: .accentColor) : nil
            ].compactMap { $0 }

            MangaEntry(list: list, displayMode: effectiveGridMode, cover: MangaCover(model: model, item: chapters[0]),
                       title: item.title, subtitle: subtitle, caption: caption,
                       progress: item.inProgress?.progress, badges: badges, selected: isSelected, highlighted: highlight,
                       open: {
                           if selectingLibrary { toggleSelection(item.id) }
                           else { model.selectedFollowedKey = nil; model.selectedSeries = folder }
                       }) {
                if !selectingLibrary {
                    if options.showContinueButton && !remaining.isEmpty {
                        CardActionButton(list: list, symbol: "play.fill", label: "Resume", tint: .accentColor, borderedInList: true,
                                         help: "Read \(next.title)") { model.open(next.id) }
                    }
                    CardActionButton(list: list, symbol: isFavorite ? "heart.fill" : "heart",
                                     color: isFavorite ? .pink : nil,
                                     help: isFavorite ? "Remove from favorites" : "Favorite") {
                        let target = !isFavorite
                        for ch in chapters { model.edit(ch.id) { $0.favorite = target } }
                    }
                    if list {
                        Menu { seriesMenu(folder, itemID: item.id, chapters: chapters, next: next, restarting: remaining.isEmpty, favorite: isFavorite) } label: {
                            Image(systemName: "ellipsis.circle").frame(width: 28, height: 28).contentShape(Circle())
                        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().foregroundStyle(.secondary)
                    }
                }
            }.contextMenu {
                seriesMenu(folder, itemID: item.id, chapters: chapters, next: next, restarting: remaining.isEmpty, favorite: isFavorite)
            }

        case .single(let ch):
            chapterEntry(ch, list: list)
        }
    }

    @ViewBuilder
    private func seriesMenu(_ folder: URL, itemID: String, chapters: [Chapter], next: Chapter, restarting: Bool, favorite: Bool) -> some View {
        Button(restarting ? "Read Again" : "Continue Reading") { model.open(next.id, at: restarting ? 0 : nil) }
        Button("View Chapters") { model.selectedFollowedKey = nil; model.selectedSeries = folder }
        Divider()
        Button(favorite ? "Remove from Favorites" : "Add to Favorites") {
            let target = !favorite
            for ch in chapters { model.edit(ch.id) { $0.favorite = target } }
        }
        Button(restarting ? "Mark All Unread" : "Mark All Completed") {
            let markRead = !restarting
            for ch in chapters { model.edit(ch.id) { $0.completed = markRead; if !markRead { $0.page = 0; $0.opened = nil } } }
        }
        Menu("Categories") {
            ForEach(model.categories, id: \.self) { name in
                Toggle(name, isOn: Binding(get: { chapters.allSatisfy { $0.categories.contains(name) } }, set: { enable in
                    for ch in chapters { model.edit(ch.id) { if enable { $0.categories.insert(name) } else { $0.categories.remove(name) } } }
                }))
            }
            if !model.categories.isEmpty { Divider() }
            Button("Manage Categories…") { model.showCategories = true }
        }
        Button("Select") { selectingLibrary = true; selectedLibraryIDs.insert(itemID) }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
    }

    private func chapterEntry(_ item: Chapter, list: Bool, removeHistory: (() -> Void)? = nil) -> some View {
        let title = item.series.isEmpty ? item.title : item.series
        let subtitle = item.series.isEmpty ? item.author : item.title
        let itemID = "single:\(item.id.absoluteString)"
        let badges: [CoverBadge] = (groupsManga && model.library.displayOptions.showLocalBadge && item.origin?.scheme != "mihon-source")
            ? [CoverBadge("Local", tint: .indigo)] : []
        return MangaEntry(list: list, displayMode: groupsManga ? effectiveGridMode : .comfortableGrid,
                          cover: MangaCover(model: model, item: item),
                          title: title, subtitle: subtitle, caption: detailText(item),
                          progress: item.opened != nil && !item.completed ? item.progress : nil,
                          badges: badges, selected: groupsManga && selectedLibraryIDs.contains(itemID),
                          open: {
                              if groupsManga && selectingLibrary { toggleSelection(itemID) }
                              else { model.open(item.id) }
                          }) {
            if model.shelf == .bookmarks {
                Menu("\(item.bookmarks.count) saved") {
                    ForEach(item.bookmarks.sorted(), id: \.self) { idx in Button("Page \(idx + 1)") { model.open(item.id, at: idx) } }
                }.fixedSize()
            }
            if model.shelf == .current || model.shelf == .history {
                CardActionButton(list: list, symbol: "play.fill", label: "Resume", tint: .accentColor, borderedInList: true,
                                 help: "Read \(item.title)") { model.open(item.id) }
            }
            if model.shelf == .history, let key = item.sourceSeriesKey, let entry = model.library.subscriptions?[key] {
                CardActionButton(list: list, symbol: "book.closed", help: "Open \(entry.manga.title)") {
                    model.seriesDetail = entry
                }
            }
            if item.sourceSeriesKey != nil && !model.isInLibrary(item) {
                CardActionButton(list: list, symbol: "plus", label: "Add to library", borderedInList: true,
                                 disabled: model.extensions.busy,
                                 help: "Add \(title) to Library") { model.addToLibrary(from: item) }
            }
            if !(groupsManga && selectingLibrary) {
                CardActionButton(list: list, symbol: item.favorite ? "heart.fill" : "heart",
                                 color: item.favorite ? .pink : nil,
                                 help: item.favorite ? "Remove from favorites" : "Favorite") {
                    model.edit(item.id) { $0.favorite.toggle() }
                }
                if let removeHistory {
                    CardActionButton(list: list, symbol: "trash", help: "Remove from History", action: removeHistory)
                } else if list {
                    Menu { menu(item) } label: {
                        Image(systemName: "ellipsis.circle").frame(width: 28, height: 28).contentShape(Circle())
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().foregroundStyle(.secondary)
                }
            }
        }.contextMenu { menu(item) }
    }

    private func detailText(_ item: Chapter) -> String {
        let progress: String = if let count = item.missingPages { "\(count) unavailable · Retry in Extensions" }
            else if item.completed { "Completed" }
            else if item.opened != nil { "Page \(item.page + 1) of \(item.count)" }
            else { "Unread" }
        if model.shelf == .history, let date = item.opened {
            return "\(date.formatted(date: .omitted, time: .shortened)) · \(progress)"
        }
        return progress
    }

    @ViewBuilder private func menu(_ item: Chapter) -> some View {
        Button("Read") { model.open(item.id) }
        if let key = item.sourceSeriesKey {
            if let entry = model.library.subscriptions?[key] {
                Button("Open Manga") { model.seriesDetail = entry }
            } else {
                Button("Add to Library") { model.addToLibrary(from: item) }.disabled(model.extensions.busy)
            }
        }
        if item.coverPage != nil { Button("Reset Cover") { model.edit(item.id) { $0.coverPage = nil } } }
        Button("Read from Beginning") { model.open(item.id, at: 0) }
        Button(item.completed ? "Mark Unread" : "Mark Completed") {
            model.edit(item.id) { $0.completed.toggle(); if !$0.completed { $0.page = 0; $0.opened = nil } }
        }
        Button(item.favorite ? "Remove from Favorites" : "Add to Favorites") { model.edit(item.id) { $0.favorite.toggle() } }
        Menu("Categories") {
            ForEach(model.categories, id: \.self) { name in
                Toggle(name, isOn: Binding(get: { item.categories.contains(name) }, set: { include in
                    model.edit(item.id) { if include { $0.categories.insert(name) } else { $0.categories.remove(name) } }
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

    private func toggleSelection(_ id: String) {
        if !selectedLibraryIDs.insert(id).inserted { selectedLibraryIDs.remove(id) }
    }

    private func exitLibrarySelection() {
        selectedLibraryIDs.removeAll()
        selectingLibrary = false
    }

    private func openRandom(from items: [PreparedItem]) {
        guard let pick = items.randomElement() else { return }
        switch pick.kind {
        case .followed(let entry, _): model.selectedSeries = nil; model.selectedFollowedKey = entry.id
        case .series(let folder, _): model.selectedFollowedKey = nil; model.selectedSeries = folder
        case .single(let ch): model.open(ch.id)
        }
    }

    private func toggleCategory(_ name: String, on items: [PreparedItem], enable: Bool) {
        for item in items {
            switch item.kind {
            case .followed(let entry, _):
                if enable { model.library.subscriptions?[entry.id]?.categories.insert(name) }
                else { model.library.subscriptions?[entry.id]?.categories.remove(name) }
            case .series(_, let chapters):
                for ch in chapters { model.edit(ch.id) { if enable { $0.categories.insert(name) } else { $0.categories.remove(name) } } }
            case .single(let ch):
                model.edit(ch.id) { if enable { $0.categories.insert(name) } else { $0.categories.remove(name) } }
            }
        }
    }

    private func downloadUnread(for items: [PreparedItem]) {
        for item in items {
            if case .followed(let entry, _) = item.kind, entry.manga.id >= 0 {
                let candidates = model.downloadCandidates(entry.manga, chapters: entry.chapters, choice: .unread(nil))
                if !candidates.isEmpty { model.enqueue(entry.manga, chapters: candidates) }
            }
        }
        exitLibrarySelection()
    }

    private func markLibraryItems(_ items: [PreparedItem], read: Bool) {
        for item in items {
            switch item.kind {
            case .followed(let entry, _): model.markChapters(Set(entry.chapters.map(entry.manga.origin)), read: read)
            case .series(_, let chapters):
                for ch in chapters { model.edit(ch.id) { $0.completed = read; if !read { $0.page = 0; $0.opened = nil } } }
            case .single(let ch):
                model.edit(ch.id) { $0.completed = read; if !read { $0.page = 0; $0.opened = nil } }
            }
        }
        exitLibrarySelection()
    }

    private func removeSelected(from items: [PreparedItem]) {
        for item in items where selectedLibraryIDs.contains(item.id) {
            switch item.kind {
            case .followed(let entry, _): model.library.subscriptions?.removeValue(forKey: entry.id)
            case .series(_, let chapters):
                let ids = Set(chapters.map(\.id))
                model.library.chapters.removeAll { ids.contains($0.id) }
            case .single(let ch):
                model.library.chapters.removeAll { $0.id == ch.id }
                model.library.folders.removeAll { $0 == ch.id }
            }
        }
        exitLibrarySelection()
    }
}

private struct CardActionButton: View {
    let list: Bool
    let symbol: String
    var label: String? = nil
    var color: Color? = nil
    var tint: Color = .black.opacity(0.48)
    var borderedInList = false
    var disabled = false
    let help: String
    let action: () -> Void

    var body: some View {
        if list && borderedInList, let label {
            Button(action: action) {
                Label(label, systemImage: symbol).font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(disabled)
            .help(help)
        } else {
            Button(action: action) {
                if list {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(color ?? .white)
                        .frame(width: 28, height: 28)
                        .liquidGlass(in: Circle(), interactive: true, tint: tint)
                        .contentShape(Circle())
                        .environment(\.colorScheme, .dark)
                }
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .help(help)
        }
    }
}
