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

    private enum LibraryItem: Identifiable {
        case followed(FollowedSeries, local: [Chapter])
        case series(URL, [Chapter])
        case single(Chapter)

        var id: String {
            switch self {
            case .followed(let entry, _): "followed:\(entry.id)"
            case .series(let folder, _): "series:\(folder.absoluteString)"
            case .single(let item): "single:\(item.id.absoluteString)"
            }
        }

        var sortTitle: String {
            switch self {
            case .followed(let entry, _): entry.manga.title
            case .series(let folder, let chapters):
                chapters.first(where: { !$0.series.isEmpty })?.series ?? folder.lastPathComponent
            case .single(let item): item.series.isEmpty ? item.title : item.series
            }
        }

        var isLocal: Bool {
            switch self {
            case .followed: false
            case .series, .single: true
            }
        }

        var categories: Set<String> {
            switch self {
            case .followed(let entry, _): entry.categories
            case .series(_, let chapters): Set(chapters.flatMap(\.categories))
            case .single(let item): item.categories
            }
        }

        func metrics(library: Library) -> (total: Int, unread: Int, downloaded: Int, started: Bool, bookmarked: Bool, completed: Bool, latestChapter: Date, latestAdded: Date, latestOpened: Date) {
            switch self {
            case .followed(let entry, let local):
                let completedSet = library.onlineRead ?? []
                let stars = library.starredChapters ?? []
                let localByOrigin = Dictionary(local.compactMap { item in item.origin.map { ($0, item) } },
                                               uniquingKeysWith: { first, _ in first })
                let total = entry.chapters.count
                let unread = entry.chapters.filter { ch in
                    let origin = entry.manga.origin(for: ch)
                    return !(localByOrigin[origin]?.completed ?? completedSet.contains(origin))
                }.count
                let downloaded = local.filter { FileManager.default.fileExists(atPath: $0.url.path) }.count
                let started = local.contains { $0.opened != nil } || entry.chapters.contains { completedSet.contains(entry.manga.origin(for: $0)) }
                let bookmarked = local.contains { !$0.bookmarks.isEmpty } || entry.chapters.contains { stars.contains(entry.manga.origin(for: $0)) }
                let completed = entry.manga.status?.uppercased() == "COMPLETED" || (total > 0 && unread == 0)
                let latestChapter = entry.chapters.compactMap(\.uploaded).max() ?? .distantPast
                let latestAdded = local.map(\.added).max() ?? .distantPast
                let latestOpened = local.compactMap(\.opened).max() ?? .distantPast
                return (total, unread, downloaded, started, bookmarked, completed, latestChapter, latestAdded, latestOpened)
            case .series(_, let chapters):
                let total = chapters.count
                let unread = chapters.filter { !$0.completed }.count
                let started = chapters.contains { $0.opened != nil || $0.completed }
                let bookmarked = chapters.contains { !$0.bookmarks.isEmpty }
                let completed = total > 0 && unread == 0
                let latestAdded = chapters.map(\.added).max() ?? .distantPast
                let latestOpened = chapters.compactMap(\.opened).max() ?? .distantPast
                return (total, unread, total, started, bookmarked, completed, latestAdded, latestAdded, latestOpened)
            case .single(let item):
                let unread = item.completed ? 0 : 1
                let started = item.opened != nil || item.completed
                let bookmarked = !item.bookmarks.isEmpty
                return (1, unread, 1, started, bookmarked, item.completed, item.added, item.added, item.opened ?? .distantPast)
            }
        }
    }

    private var groupsManga: Bool {
        switch model.shelf {
        case .library, .favorites, .category: true
        default: false
        }
    }

    private var effectiveList: Bool {
        listStyle || model.library.displayOptions.displayMode.isList
    }

    private var effectiveGridMode: LibraryDisplayOptions.Mode {
        let mode = model.library.displayOptions.displayMode
        return mode.isList ? .comfortableGrid : mode
    }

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

    private var allGroupedItems: [LibraryItem] {
        let items = visibleItems
        let follows = model.matchingSeries
        let followedKeys = Set(follows.map(\.id))
        var localByFollow = [String: [Chapter]]()
        for item in model.library.chapters {
            if let key = item.sourceSeriesKey, followedKeys.contains(key) {
                localByFollow[key, default: []].append(item)
            }
        }
        let standalone = items.filter { item in
            guard let key = item.sourceSeriesKey else { return true }
            return !followedKeys.contains(key)
        }

        var result = [LibraryItem]()
        for entry in follows {
            result.append(.followed(entry, local: localByFollow[entry.id] ?? []))
        }
        let byFolder = Dictionary(grouping: standalone) { item in
            item.series.isEmpty ? item.url : item.url.deletingLastPathComponent()
        }
        for (folder, chapters) in byFolder {
            if chapters.count > 1 || (chapters.count == 1 && !chapters[0].series.isEmpty) {
                result.append(.series(folder, chapters))
            } else if let only = chapters.first {
                result.append(.single(only))
            }
        }
        return result
    }

    private var groupedLibraryItems: [LibraryItem] {
        let options = model.library.displayOptions
        let base = allGroupedItems
        let categoryFiltered = base.filter { item in
            guard model.shelf == .library, let category = model.activeCategory else { return true }
            return item.categories.contains(category)
        }
        let filtered = categoryFiltered.filter { item in
            let stats = item.metrics(library: model.library)
            if model.shelf == .library && model.library.preferences.hideRead && stats.total > 0 && stats.unread == 0 {
                return false
            }
            guard model.shelf == .library else { return true }
            let downloadFilter = model.downloadedOnly ? .yes : options.downloaded
            if !downloadFilter.matches(stats.downloaded > 0) { return false }
            if !options.unread.matches(stats.unread > 0) { return false }
            if !options.started.matches(stats.started) { return false }
            if !options.bookmarked.matches(stats.bookmarked) { return false }
            if !options.completed.matches(stats.completed) { return false }
            return true
        }
        return sortLibraryItems(filtered, options: options)
    }

    private func sortLibraryItems(_ items: [LibraryItem], options: LibraryDisplayOptions) -> [LibraryItem] {
        let seed = model.randomSeed
        return items.sorted { first, second in
            let lhs = first.metrics(library: model.library)
            let rhs = second.metrics(library: model.library)
            let ascending = options.ascending
            let ordered: Bool
            switch options.sort {
            case .alphabetical:
                let cmp = first.sortTitle.localizedStandardCompare(second.sortTitle)
                return ascending ? cmp == .orderedAscending : cmp == .orderedDescending
            case .lastRead:
                if lhs.latestOpened != rhs.latestOpened {
                    ordered = ascending ? lhs.latestOpened < rhs.latestOpened : lhs.latestOpened > rhs.latestOpened
                } else {
                    ordered = first.sortTitle.localizedStandardCompare(second.sortTitle) == .orderedAscending
                }
            case .unreadCount:
                if lhs.unread != rhs.unread {
                    ordered = ascending ? lhs.unread < rhs.unread : lhs.unread > rhs.unread
                } else {
                    ordered = first.sortTitle.localizedStandardCompare(second.sortTitle) == .orderedAscending
                }
            case .totalChapters:
                if lhs.total != rhs.total {
                    ordered = ascending ? lhs.total < rhs.total : lhs.total > rhs.total
                } else {
                    ordered = first.sortTitle.localizedStandardCompare(second.sortTitle) == .orderedAscending
                }
            case .latestChapter:
                if lhs.latestChapter != rhs.latestChapter {
                    ordered = ascending ? lhs.latestChapter < rhs.latestChapter : lhs.latestChapter > rhs.latestChapter
                } else {
                    ordered = first.sortTitle.localizedStandardCompare(second.sortTitle) == .orderedAscending
                }
            case .dateAdded:
                if lhs.latestAdded != rhs.latestAdded {
                    ordered = ascending ? lhs.latestAdded < rhs.latestAdded : lhs.latestAdded > rhs.latestAdded
                } else {
                    ordered = first.sortTitle.localizedStandardCompare(second.sortTitle) == .orderedAscending
                }
            case .random:
                let a = stableHash(first.id, seed: seed)
                let b = stableHash(second.id, seed: seed)
                ordered = a < b
            }
            return ordered
        }
    }

    private func stableHash(_ text: String, seed: UInt64) -> UInt64 {
        var value: UInt64 = 14695981039346656037 ^ seed
        for byte in text.utf8 {
            value ^= UInt64(byte)
            value = value &* 1099511628211
        }
        return value
    }

    private var activeFollowed: FollowedSeries? {
        guard let key = model.selectedFollowedKey else { return nil }
        return model.library.subscriptions?[key]
    }

    private var inDetailPage: Bool {
        model.selectedSeries != nil || activeFollowed != nil
    }

    private var subtitleText: String {
        guard ![.extensions, .browse, .more].contains(model.shelf) else { return "" }
        if let followed = activeFollowed {
            let count = followed.chapters.count
            return count == 1 ? "1 chapter" : "\(count) chapters"
        }
        if model.shelf == .updates {
            let count = model.pendingUpdates.count
            return count == 0 ? "" : (count == 1 ? "1 new chapter" : "\(count) new chapters")
        }
        if model.selectedSeries != nil {
            let items = visibleItems
            let unread = items.filter { !$0.completed }.count
            let count = items.count == 1 ? "1 chapter" : "\(items.count) chapters"
            return unread == 0 ? "\(count) · Completed" : "\(count) · \(unread) unread"
        }
        if groupsManga {
            let count = groupedLibraryItems.count
            guard count > 0 else { return "" }
            return "\(count) manga"
        }
        if model.shelf == .current {
            let count = continueItems.count
            return count == 0 ? "" : "\(count) in progress"
        }
        let items = visibleItems
        return items.isEmpty ? "" : "\(items.count) " + (items.count == 1 ? "chapter" : "chapters")
    }

    private var windowTitle: String {
        if model.shelf == .extensions {
            return model.extensions.title?.title ?? model.extensions.source?.name ?? "Browse"
        }
        if let followed = activeFollowed { return followed.manga.title }
        if let folder = model.selectedSeries { return folder.lastPathComponent }
        return model.shelf.title
    }

    var body: some View {
        let browsing = model.shelf == .extensions
        let collectionShelf = !browsing && ![.browse, .more, .updates].contains(model.shelf)
        let options = model.library.displayOptions
        return NavigationSplitView(columnVisibility: $columnVisibility) {
            LibraryNavigation(model: model)
                .navigationSplitViewColumnWidth(min: 165, ideal: 192, max: 230)
        } detail: {
            NavigationStack {
                detail
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(windowTitle)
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
                        Button("Library", systemImage: "chevron.backward") {
                            model.selectedSeries = nil
                            model.query = ""
                        }.keyboardShortcut("[")
                    }
                }
                if collectionShelf && !inDetailPage && (!model.library.chapters.isEmpty || !model.library.following.isEmpty) {
                    if model.shelf != .bookmarks {
                        ToolbarItem {
                            Picker("View", selection: Binding(
                                get: { effectiveList },
                                set: { isList in
                                    listStyle = isList
                                    if isList {
                                        model.library.displayOptions.displayMode = .list
                                    } else if model.library.displayOptions.displayMode.isList {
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
                                Button("Open Random Entry", systemImage: "shuffle") { openRandomEntry() }
                                    .disabled(groupedLibraryItems.isEmpty)
                                Button(selectingLibrary ? "Done Selecting" : "Select Manga", systemImage: "checkmark.circle") {
                                    if selectingLibrary { exitLibrarySelection() } else { selectingLibrary = true }
                                }.disabled(groupedLibraryItems.isEmpty)
                                Divider()
                                Button("Manage Categories…", systemImage: "tag") { model.showCategories = true }
                                Toggle("Hide Completed", isOn: $model.library.preferences.hideRead)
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
                if collectionShelf && model.shelf != .history && !inDetailPage {
                    ToolbarItem {
                        Button { model.choose() } label: { Label("Add Manga", systemImage: "plus") }.help("Add manga (⌘O)")
                    }
                }
            }
        }
        .sheet(isPresented: $model.showStatistics) { StatisticsView(model: model) }
        .sheet(isPresented: $model.showCategories) { CategoriesSheet(model: model) }
        .sheet(item: $model.seriesDetail) { entry in SeriesDetail(model: model, entry: entry) }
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
        }
        .alert("New Category", isPresented: Binding(get: { categoryItem != nil }, set: { if !$0 { categoryItem = nil } }),
               presenting: categoryItem) { item in
            TextField("Category name", text: $newCategory)
            Button("Add") {
                let name = newCategory.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty {
                    model.library.addCategory(name)
                    model.edit(item.id) { $0.categories.insert(name) }
                }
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
        .confirmationDialog("Remove \(selectedLibraryIDs.count) manga from library?",
                            isPresented: $confirmingBatchRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { removeSelectedLibraryItems() }
        } message: {
            Text("Followed manga stop tracking updates. Downloaded files stay on disk.")
        }
    }

    @ViewBuilder private var detail: some View {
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
            if let followed = activeFollowed {
                SeriesDetail(model: model, entry: followed, inline: true) {
                    model.selectedFollowedKey = nil
                }
            } else if let folder = model.selectedSeries {
                LocalSeriesView(model: model, folder: folder, chapters: visibleItems) { item in
                    menu(item)
                }
            } else {
                collection.searchable(text: $model.query, prompt: "Search manga")
            }
        }
    }

    @ViewBuilder private var collection: some View {
        let options = model.library.displayOptions
        let items = model.shelf == .current ? continueItems : visibleItems
        let libraryItems = groupsManga ? groupedLibraryItems : []
        let isEmpty = groupsManga ? libraryItems.isEmpty : items.isEmpty
        let showTabs = model.shelf == .library && options.showCategoryTabs && !model.categories.isEmpty

        VStack(spacing: 0) {
            if showTabs {
                categoryTabsBar(options: options)
                Divider()
            }
            if isEmpty {
                emptyCollectionView(options: options)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let list = effectiveList || model.shelf == .bookmarks
                ScrollView {
                    if groupsManga {
                        MangaGrid(list: list) {
                            ForEach(libraryItems) { entry in
                                switch entry {
                                case .followed(let followed, let local):
                                    followedEntry(followed, local: local, list: list, options: options)
                                case .series(let folder, let chapters):
                                    seriesEntry(folder, chapters: chapters, list: list, options: options)
                                case .single(let item):
                                    chapterEntry(item, list: list)
                                }
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, list ? 8 : 14)
                        .padding(.bottom, selectingLibrary ? 74 : 18)
                    } else {
                        MangaGrid(list: list) {
                            ForEach(items) { item in chapterEntry(item, list: list) }
                        }.padding(.horizontal, 18).padding(.vertical, list ? 8 : 14)
                    }
                }
                .id("\(model.shelf)-\(model.activeCategory ?? "")")
                .overlay(alignment: .bottom) {
                    if selectingLibrary && groupsManga {
                        librarySelectionBar(items: libraryItems)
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
            } actions: { Button("Clear Search") { model.query = "" } }
        } else if model.shelf == .library && options.hasFilters {
            ContentUnavailableView {
                Label("No manga match these filters", systemImage: "line.3.horizontal.decrease.circle")
            } actions: {
                Button("Clear Filters") { model.library.displayOptions.clearFilters() }
            }
        } else if model.shelf == .library, let activeCategory = model.activeCategory {
            ContentUnavailableView {
                Label("No manga in “\(activeCategory)”", systemImage: "tag")
            } actions: {
                Button("Show All Manga") { model.activeCategory = nil }
            }
        } else if model.downloadedOnly && !model.library.following.isEmpty {
            ContentUnavailableView {
                Label("No local chapters here", systemImage: "arrow.down.circle")
            } actions: { Button("Show All Manga") { model.downloadedOnly = false } }
        } else if model.shelf == .library && model.library.preferences.hideRead && (!model.library.following.isEmpty || model.library.chapters.contains(where: Shelf.library.contains)) {
            ContentUnavailableView {
                Label("All chapters completed", systemImage: "checkmark.circle")
            } actions: { Button("Show Completed") { model.library.preferences.hideRead = false } }
        } else if model.shelf == .library {
            ContentUnavailableView {
                Label("Your library is empty", systemImage: "books.vertical")
            } description: {
                Text("Add manga from Browse or History to track them here, or drop local comics into this window.")
            } actions: {
                Button("Browse Sources") { model.openExtensions() }
                    .buttonStyle(.borderedProminent)
                if model.library.chapters.contains(where: { $0.opened != nil }) {
                    Button("Open History") { model.shelf = .history }
                }
                Button("Add Local Manga") { model.choose() }
            }
        }
    }

    private func categoryTabsBar(options: LibraryDisplayOptions) -> some View {
        let all = allGroupedItems
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                categoryTabPill(title: "All", count: options.showCategoryCounts ? all.count : nil,
                                active: model.activeCategory == nil) {
                    model.activeCategory = nil
                }
                ForEach(model.categories, id: \.self) { name in
                    let count = options.showCategoryCounts ? all.filter { $0.categories.contains(name) }.count : nil
                    categoryTabPill(title: name, count: count, active: model.activeCategory == name) {
                        model.activeCategory = name
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
        }
    }

    private func categoryTabPill(title: String, count: Int?, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(.callout.weight(active ? .semibold : .regular))
                if let count {
                    Text("\(count)")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(active ? Color.white.opacity(0.22) : Color.primary.opacity(0.08), in: Capsule())
                }
            }
            .foregroundStyle(active ? .white : .primary)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(active ? Color.accentColor : Color.primary.opacity(0.06), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func librarySelectionBar(items: [LibraryItem]) -> some View {
        let selected = items.filter { selectedLibraryIDs.contains($0.id) }
        return HStack(spacing: 8) {
            Button { exitLibrarySelection() } label: {
                Image(systemName: "xmark")
                    .frame(width: 26, height: 26).contentShape(Circle())
            }.buttonStyle(.plain).help("Cancel selection")
            Text("\(selected.count) selected").font(.callout.weight(.semibold)).monospacedDigit()
            Divider().frame(height: 16)
            Button("All") { selectedLibraryIDs = Set(items.map(\.id)) }.buttonStyle(.borderless)
            Button("Invert") { selectedLibraryIDs = Set(items.map(\.id)).subtracting(selectedLibraryIDs) }.buttonStyle(.borderless)
            Divider().frame(height: 16)
            Menu {
                ForEach(model.categories, id: \.self) { name in
                    let allHave = !selected.isEmpty && selected.allSatisfy { $0.categories.contains(name) }
                    Button {
                        toggleCategory(name, on: selected, enable: !allHave)
                    } label: {
                        Label(name, systemImage: allHave ? "checkmark" : "tag")
                    }
                }
                if !model.categories.isEmpty { Divider() }
                Button("Manage Categories…") { model.showCategories = true }
            } label: {
                Image(systemName: "tag").frame(width: 28, height: 28).contentShape(Circle())
            }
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
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .liquidGlass(in: Capsule())
        .contentShape(Capsule())
    }

    private func toggleSelection(_ id: String) {
        if !selectedLibraryIDs.insert(id).inserted { selectedLibraryIDs.remove(id) }
    }

    private func exitLibrarySelection() {
        selectedLibraryIDs.removeAll()
        selectingLibrary = false
    }

    private func openRandomEntry() {
        guard let pick = groupedLibraryItems.randomElement() else { return }
        switch pick {
        case .followed(let entry, _): model.selectedFollowedKey = entry.id
        case .series(let folder, _): model.selectedSeries = folder
        case .single(let item): model.open(item.id)
        }
    }

    private func toggleCategory(_ name: String, on items: [LibraryItem], enable: Bool) {
        for item in items {
            switch item {
            case .followed(let entry, _):
                if enable { model.library.subscriptions?[entry.id]?.categories.insert(name) }
                else { model.library.subscriptions?[entry.id]?.categories.remove(name) }
            case .series(_, let chapters):
                for ch in chapters {
                    model.edit(ch.id) {
                        if enable { $0.categories.insert(name) } else { $0.categories.remove(name) }
                    }
                }
            case .single(let ch):
                model.edit(ch.id) {
                    if enable { $0.categories.insert(name) } else { $0.categories.remove(name) }
                }
            }
        }
    }

    private func downloadUnread(for items: [LibraryItem]) {
        for item in items {
            if case .followed(let entry, _) = item, entry.manga.id >= 0 {
                let candidates = model.downloadCandidates(entry.manga, chapters: entry.chapters, choice: .unread(nil))
                if !candidates.isEmpty { model.enqueue(entry.manga, chapters: candidates) }
            }
        }
        exitLibrarySelection()
    }

    private func markLibraryItems(_ items: [LibraryItem], read: Bool) {
        for item in items {
            switch item {
            case .followed(let entry, _):
                model.library.mark(Set(entry.chapters.map(entry.manga.origin)), read: read)
            case .series(_, let chapters):
                for ch in chapters {
                    model.edit(ch.id) {
                        $0.completed = read
                        if !read { $0.page = 0; $0.opened = nil }
                    }
                }
            case .single(let ch):
                model.edit(ch.id) {
                    $0.completed = read
                    if !read { $0.page = 0; $0.opened = nil }
                }
            }
        }
        exitLibrarySelection()
    }

    private func removeSelectedLibraryItems() {
        let targets = groupedLibraryItems.filter { selectedLibraryIDs.contains($0.id) }
        for item in targets {
            switch item {
            case .followed(let entry, _):
                model.library.subscriptions?.removeValue(forKey: entry.id)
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

    private func followedEntry(_ entry: FollowedSeries, local: [Chapter], list: Bool,
                               options: LibraryDisplayOptions) -> some View {
        let itemID = "followed:\(entry.id)"
        let stats = LibraryItem.followed(entry, local: local).metrics(library: model.library)
        let inProgress = local.filter { $0.opened != nil && !$0.completed }.max {
            ($0.opened ?? .distantPast) < ($1.opened ?? .distantPast)
        }
        let subtitle: String = if let inProgress {
            "\(inProgress.title) · Page \(inProgress.page + 1) of \(inProgress.count)"
        } else if entry.source != entry.manga.title {
            entry.source
        } else {
            entry.manga.author ?? ""
        }
        let countLabel = stats.total == 1 ? "1 chapter" : "\(stats.total) chapters"
        let caption: String = if !entry.pending.isEmpty {
            "\(entry.pending.count) new · \(countLabel)"
        } else if stats.unread > 0 {
            "\(stats.unread) unread · \(countLabel)"
        } else {
            "Completed · \(countLabel)"
        }

        var badges = [CoverBadge]()
        if options.showDownloadBadge && stats.downloaded > 0 {
            badges.append(CoverBadge("\(stats.downloaded)", tint: .teal))
        }
        if options.showUnreadBadge {
            if !entry.pending.isEmpty { badges.append(CoverBadge("\(entry.pending.count) new", tint: .accentColor)) }
            else if stats.unread > 0 { badges.append(CoverBadge("\(stats.unread)", tint: .accentColor)) }
        }

        return MangaEntry(
            list: list,
            displayMode: effectiveGridMode,
            cover: MangaCover(model: model, manga: entry.manga),
            title: entry.manga.title,
            subtitle: subtitle,
            caption: caption,
            progress: inProgress?.progress,
            badges: badges,
            selected: selectedLibraryIDs.contains(itemID),
            open: {
                if selectingLibrary { toggleSelection(itemID) }
                else { model.selectedFollowedKey = entry.id }
            }
        ) {
            if !selectingLibrary && options.showContinueButton, let inProgress {
                resumeButton(inProgress, list: list)
            }
        }
        .contextMenu {
            Button("Open Manga") { model.selectedFollowedKey = entry.id }
            if let inProgress {
                Button("Continue Reading") { model.open(inProgress.id) }
            }
            Divider()
            Menu("Categories") {
                ForEach(model.categories, id: \.self) { name in
                    Toggle(name, isOn: Binding(
                        get: { entry.categories.contains(name) },
                        set: { enable in
                            if enable { model.library.subscriptions?[entry.id]?.categories.insert(name) }
                            else { model.library.subscriptions?[entry.id]?.categories.remove(name) }
                        }
                    ))
                }
                if !model.categories.isEmpty { Divider() }
                Button("Manage Categories…") { model.showCategories = true }
            }
            Button("Select") {
                selectingLibrary = true
                selectedLibraryIDs.insert(itemID)
            }
        }
    }

    private func seriesEntry(_ folder: URL, chapters: [Chapter], list: Bool,
                             options: LibraryDisplayOptions) -> some View {
        let itemID = "series:\(folder.absoluteString)"
        let ordered = chapters.sorted(by: LibraryModel.compare)
        let remaining = ordered.filter { !$0.completed }
        let inProgress = remaining.filter { $0.opened != nil }.max {
            ($0.opened ?? .distantPast) < ($1.opened ?? .distantPast)
        }
        let next = inProgress ?? remaining.first ?? ordered[0]
        let title = ordered.first(where: { !$0.series.isEmpty })?.series ?? folder.lastPathComponent
        let isFavorite = ordered.contains(where: \.favorite)
        let subtitle: String = if let inProgress {
            "\(inProgress.title) · Page \(inProgress.page + 1) of \(inProgress.count)"
        } else if let firstUnread = remaining.first {
            firstUnread.title
        } else {
            ordered.last?.title ?? ""
        }
        let countLabel = chapters.count == 1 ? "1 chapter" : "\(chapters.count) chapters"
        let caption = remaining.isEmpty ? "Completed · \(countLabel)" : "\(remaining.count) unread · \(countLabel)"

        var badges = [CoverBadge]()
        if options.showLocalBadge { badges.append(CoverBadge("Local", tint: .indigo)) }
        if options.showUnreadBadge && !remaining.isEmpty {
            badges.append(CoverBadge("\(remaining.count)", tint: .accentColor))
        }

        return MangaEntry(
            list: list,
            displayMode: effectiveGridMode,
            cover: MangaCover(model: model, item: ordered[0]),
            title: title,
            subtitle: subtitle,
            caption: caption,
            progress: inProgress?.progress,
            badges: badges,
            selected: selectedLibraryIDs.contains(itemID),
            open: {
                if selectingLibrary { toggleSelection(itemID) }
                else { model.selectedSeries = folder }
            }
        ) {
            if !selectingLibrary {
                if options.showContinueButton && !remaining.isEmpty {
                    resumeButton(next, list: list)
                }
                favoriteButton(favorite: isFavorite, list: list) {
                    let target = !isFavorite
                    for item in chapters { model.edit(item.id) { $0.favorite = target } }
                }
                if list {
                    Menu {
                        seriesMenu(folder, itemID: itemID, chapters: ordered, next: next,
                                   restarting: remaining.isEmpty, favorite: isFavorite)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .foregroundStyle(.secondary)
                }
            }
        }
        .contextMenu {
            seriesMenu(folder, itemID: itemID, chapters: ordered, next: next,
                       restarting: remaining.isEmpty, favorite: isFavorite)
        }
    }

    @ViewBuilder
    private func seriesMenu(_ folder: URL, itemID: String, chapters: [Chapter],
                            next: Chapter, restarting: Bool, favorite: Bool) -> some View {
        Button(restarting ? "Read Again" : "Continue Reading") {
            model.open(next.id, at: restarting ? 0 : nil)
        }
        Button("View Chapters") { model.selectedSeries = folder }
        Divider()
        Button(favorite ? "Remove from Favorites" : "Add to Favorites") {
            let target = !favorite
            for item in chapters { model.edit(item.id) { $0.favorite = target } }
        }
        Button(restarting ? "Mark All Unread" : "Mark All Completed") {
            let markRead = !restarting
            for item in chapters {
                model.edit(item.id) {
                    $0.completed = markRead
                    if !markRead { $0.page = 0; $0.opened = nil }
                }
            }
        }
        Menu("Categories") {
            ForEach(model.categories, id: \.self) { name in
                let allHave = chapters.allSatisfy { $0.categories.contains(name) }
                Toggle(name, isOn: Binding(
                    get: { allHave },
                    set: { enable in
                        for item in chapters {
                            model.edit(item.id) {
                                if enable { $0.categories.insert(name) } else { $0.categories.remove(name) }
                            }
                        }
                    }
                ))
            }
            if !model.categories.isEmpty { Divider() }
            Button("Manage Categories…") { model.showCategories = true }
        }
        Button("Select") {
            selectingLibrary = true
            selectedLibraryIDs.insert(itemID)
        }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
    }

    private func chapterEntry(_ item: Chapter, list: Bool, removeHistory: (() -> Void)? = nil) -> some View {
        let title = item.series.isEmpty ? item.title : item.series
        let subtitle = item.series.isEmpty ? item.author : item.title
        let itemID = "single:\(item.id.absoluteString)"
        let options = model.library.displayOptions
        var badges = [CoverBadge]()
        if groupsManga && options.showLocalBadge && item.origin?.scheme != "mihon-source" {
            badges.append(CoverBadge("Local", tint: .indigo))
        }
        return MangaEntry(list: list, displayMode: groupsManga ? effectiveGridMode : .comfortableGrid,
                          cover: MangaCover(model: model, item: item),
                          title: title, subtitle: subtitle, caption: detail(item),
                          progress: item.opened != nil && !item.completed ? item.progress : nil,
                          badges: badges,
                          selected: groupsManga && selectedLibraryIDs.contains(itemID),
                          open: {
                              if groupsManga && selectingLibrary { toggleSelection(itemID) }
                              else { model.open(item.id) }
                          }) {
            if model.shelf == .bookmarks {
                Menu("\(item.bookmarks.count) saved") {
                    ForEach(item.bookmarks.sorted(), id: \.self) { index in
                        Button("Page \(index + 1)") { model.open(item.id, at: index) }
                    }
                }.fixedSize()
            }
            if model.shelf == .current {
                resumeButton(item, list: list)
            }
            if item.sourceSeriesKey != nil && !model.isInLibrary(item) {
                addToLibraryButton(item, list: list)
            }
            if !(groupsManga && selectingLibrary) {
                favoriteButton(favorite: item.favorite, list: list) {
                    model.edit(item.id) { $0.favorite.toggle() }
                }
                if let removeHistory {
                    Button(action: removeHistory) {
                        if list {
                            Image(systemName: "trash")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 28, height: 28)
                                .contentShape(Circle())
                        } else {
                            Image(systemName: "trash")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .liquidGlass(in: Circle(), interactive: true, tint: .black.opacity(0.48))
                                .contentShape(Circle())
                                .environment(\.colorScheme, .dark)
                        }
                    }.buttonStyle(.plain).help("Remove from History")
                } else if list {
                    Menu { menu(item) } label: {
                        Image(systemName: "ellipsis.circle")
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .foregroundStyle(.secondary)
                }
            }
        }.contextMenu { menu(item) }
    }

    private func addToLibraryButton(_ chapter: Chapter, list: Bool) -> some View {
        Button { model.addToLibrary(from: chapter) } label: {
            if list {
                Label("Add to library", systemImage: "plus")
                    .font(.caption.weight(.medium))
            } else {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .liquidGlass(in: Circle(), interactive: true, tint: .black.opacity(0.48))
                    .contentShape(Circle())
                    .environment(\.colorScheme, .dark)
            }
        }
        .modifier(ResumeButtonStyle(list: list))
        .disabled(model.extensions.busy)
        .help("Add \(chapter.series.isEmpty ? chapter.title : chapter.series) to Library")
    }

    private func resumeButton(_ chapter: Chapter, list: Bool) -> some View {
        Button { model.open(chapter.id) } label: {
            if list {
                Label("Resume", systemImage: "play.fill")
                    .font(.caption.weight(.semibold))
            } else {
                Image(systemName: "play.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .liquidGlass(in: Circle(), interactive: true, tint: .accentColor)
                    .contentShape(Circle())
                    .environment(\.colorScheme, .dark)
            }
        }
        .modifier(ResumeButtonStyle(list: list))
        .help("Read \(chapter.title)")
    }

    private func favoriteButton(favorite: Bool, list: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if list {
                Image(systemName: favorite ? "heart.fill" : "heart")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(favorite ? AnyShapeStyle(.pink) : AnyShapeStyle(.secondary))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            } else {
                Image(systemName: favorite ? "heart.fill" : "heart")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(favorite ? .pink : .white)
                    .frame(width: 28, height: 28)
                    .liquidGlass(in: Circle(), interactive: true, tint: .black.opacity(0.48))
                    .contentShape(Circle())
                    .environment(\.colorScheme, .dark)
            }
        }.buttonStyle(.plain).help(favorite ? "Remove from favorites" : "Favorite")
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
        return progress
    }

    @ViewBuilder private func menu(_ item: Chapter) -> some View {
        Button("Read") { model.open(item.id) }
        if let key = item.sourceSeriesKey {
            if let entry = model.library.subscriptions?[key] {
                Button("Open Manga") { model.seriesDetail = entry }
            } else {
                Button("Add to Library") { model.addToLibrary(from: item) }
                    .disabled(model.extensions.busy)
            }
        }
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

private struct ResumeButtonStyle: ViewModifier {
    let list: Bool

    func body(content: Content) -> some View {
        if list {
            content.buttonStyle(.bordered).controlSize(.small)
        } else {
            content.buttonStyle(.plain)
        }
    }
}
