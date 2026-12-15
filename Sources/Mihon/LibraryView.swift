import SwiftUI

struct LibraryView: View {
    @Bindable var model: LibraryModel
    @State private var categoryItem: Chapter?
    @State private var newCategory = ""
    @State private var removing: Chapter?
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

        var latestAdded: Date {
            switch self {
            case .followed(_, let local): local.map(\.added).max() ?? .distantPast
            case .series(_, let chapters): chapters.map(\.added).max() ?? .distantPast
            case .single(let item): item.added
            }
        }

        var latestOpened: Date {
            switch self {
            case .followed(_, let local): local.compactMap(\.opened).max() ?? .distantPast
            case .series(_, let chapters): chapters.compactMap(\.opened).max() ?? .distantPast
            case .single(let item): item.opened ?? .distantPast
            }
        }
    }

    private var groupsManga: Bool {
        switch model.shelf {
        case .library, .favorites, .category: true
        default: false
        }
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

    private var groupedLibraryItems: [LibraryItem] {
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

        let completed = model.library.onlineRead ?? []
        var result = [LibraryItem]()
        for entry in follows {
            let local = localByFollow[entry.id] ?? []
            if model.shelf == .library && model.library.preferences.hideRead && !entry.chapters.isEmpty {
                let localByOrigin = Dictionary(local.compactMap { ch in ch.origin.map { ($0, ch) } },
                                               uniquingKeysWith: { first, _ in first })
                let hasUnread = entry.chapters.contains { ch in
                    let origin = entry.manga.origin(for: ch)
                    return !(localByOrigin[origin]?.completed ?? completed.contains(origin))
                }
                if !hasUnread { continue }
            }
            result.append(.followed(entry, local: local))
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

        return result.sorted { first, second in
            switch model.order {
            case .title:
                return first.sortTitle.localizedStandardCompare(second.sortTitle) == .orderedAscending
            case .newest:
                if first.latestAdded != second.latestAdded { return first.latestAdded > second.latestAdded }
                return first.sortTitle.localizedStandardCompare(second.sortTitle) == .orderedAscending
            case .recent:
                if first.latestOpened != second.latestOpened { return first.latestOpened > second.latestOpened }
                return first.sortTitle.localizedStandardCompare(second.sortTitle) == .orderedAscending
            }
        }
    }

    private var subtitleText: String {
        guard ![.extensions, .browse, .more].contains(model.shelf) else { return "" }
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

    var body: some View {
        let browsing = model.shelf == .extensions
        let collectionShelf = !browsing && ![.browse, .more, .updates].contains(model.shelf)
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
                        Button("Library", systemImage: "chevron.backward") {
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
                        if model.shelf != .history && model.selectedSeries == nil {
                            Button { model.checkUpdates() } label: {
                                Label("Check for New Chapters", systemImage: "arrow.clockwise")
                            }.disabled(!model.canCheck).help("Check library (⌘R)")
                        }
                        if model.selectedSeries == nil {
                            Menu {
                                if ![.updates, .history, .current].contains(model.shelf) {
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
                if collectionShelf && model.shelf != .history && model.selectedSeries == nil {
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
        case .updates: UpdatesView(model: model)
        case .history:
            HistoryView(model: model, list: listStyle) { item, remove in
                chapterEntry(item, list: listStyle, removeHistory: remove)
            }
        case .library where model.library.chapters.isEmpty && model.library.following.isEmpty:
            WelcomeView(model: model)
        default:
            if let folder = model.selectedSeries {
                LocalSeriesView(model: model, folder: folder, chapters: visibleItems) { item in
                    menu(item)
                }
            } else {
                collection.searchable(text: $model.query, prompt: "Search manga")
            }
        }
    }

    @ViewBuilder private var collection: some View {
        let items = model.shelf == .current ? continueItems : visibleItems
        let follows = model.matchingSeries
        let isEmpty = groupsManga ? groupedLibraryItems.isEmpty : (items.isEmpty && follows.isEmpty)
        if isEmpty {
            if !model.query.isEmpty {
                ContentUnavailableView {
                    Label("No matching manga", systemImage: "magnifyingglass")
                } actions: { Button("Clear Search") { model.query = "" } }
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
        } else {
            let list = listStyle || model.shelf == .bookmarks
            ScrollView {
                if groupsManga {
                    MangaGrid(list: list) {
                        ForEach(groupedLibraryItems) { entry in
                            switch entry {
                            case .followed(let followed, let local):
                                followedEntry(followed, local: local, list: list)
                            case .series(let folder, let chapters):
                                seriesEntry(folder, chapters: chapters, list: list)
                            case .single(let item):
                                chapterEntry(item, list: list)
                            }
                        }
                    }.padding(.horizontal, 18).padding(.vertical, list ? 8 : 14)
                } else {
                    if !follows.isEmpty {
                        FollowingView(model: model, entries: follows)
                        if !items.isEmpty {
                            Text("On This Mac").font(.title3.bold())
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18)
                        }
                    }
                    MangaGrid(list: list) {
                        ForEach(items) { item in chapterEntry(item, list: list) }
                    }.padding(.horizontal, 18).padding(.vertical, list ? 8 : 14)
                }
            }.id(model.shelf)
        }
    }

    private func followedEntry(_ entry: FollowedSeries, local: [Chapter], list: Bool) -> some View {
        let completed = model.library.onlineRead ?? []
        let localByOrigin = Dictionary(local.compactMap { item in item.origin.map { ($0, item) } },
                                       uniquingKeysWith: { first, _ in first })
        let unread = entry.chapters.filter { chapter in
            let origin = entry.manga.origin(for: chapter)
            return !(localByOrigin[origin]?.completed ?? completed.contains(origin))
        }.count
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
        let countLabel = entry.chapters.count == 1 ? "1 chapter" : "\(entry.chapters.count) chapters"
        let caption: String = if !entry.pending.isEmpty {
            "\(entry.pending.count) new · \(countLabel)"
        } else if unread > 0 {
            "\(unread) unread · \(countLabel)"
        } else {
            "Completed · \(countLabel)"
        }
        let badge: String? = !entry.pending.isEmpty ? "\(entry.pending.count) new" : (unread > 0 ? "\(unread)" : nil)
        return MangaEntry(
            list: list,
            cover: MangaCover(model: model, manga: entry.manga),
            title: entry.manga.title,
            subtitle: subtitle,
            caption: caption,
            progress: inProgress?.progress,
            badge: list ? nil : badge,
            open: { model.seriesDetail = entry }
        ) {
            if let inProgress {
                resumeButton(inProgress, list: list)
            }
            if list, let badge {
                Text(badge)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.accentColor, in: Capsule())
            }
        }
    }

    private func seriesEntry(_ folder: URL, chapters: [Chapter], list: Bool) -> some View {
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
        let badge = remaining.isEmpty ? nil : "\(remaining.count)"
        return MangaEntry(
            list: list,
            cover: MangaCover(model: model, item: ordered[0]),
            title: title,
            subtitle: subtitle,
            caption: caption,
            progress: inProgress?.progress,
            badge: list ? nil : badge,
            open: { model.selectedSeries = folder }
        ) {
            if !remaining.isEmpty {
                resumeButton(next, list: list)
            }
            favoriteButton(favorite: isFavorite, list: list) {
                let target = !isFavorite
                for item in chapters { model.edit(item.id) { $0.favorite = target } }
            }
            if list {
                Menu {
                    seriesMenu(folder, chapters: ordered, next: next, restarting: remaining.isEmpty, favorite: isFavorite)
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
        .contextMenu {
            seriesMenu(folder, chapters: ordered, next: next, restarting: remaining.isEmpty, favorite: isFavorite)
        }
    }

    @ViewBuilder
    private func seriesMenu(_ folder: URL, chapters: [Chapter], next: Chapter, restarting: Bool, favorite: Bool) -> some View {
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
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
    }

    private func chapterEntry(_ item: Chapter, list: Bool, removeHistory: (() -> Void)? = nil) -> some View {
        let title = item.series.isEmpty ? item.title : item.series
        let subtitle = item.series.isEmpty ? item.author : item.title
        return MangaEntry(list: list, cover: MangaCover(model: model, item: item),
                          title: title, subtitle: subtitle, caption: detail(item),
                          progress: item.opened != nil && !item.completed ? item.progress : nil,
                          open: { model.open(item.id) }) {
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
        if model.shelf == .updates {
            return "\(item.added.formatted(date: .abbreviated, time: .shortened)) · \(progress)"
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
