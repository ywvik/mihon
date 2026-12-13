import SwiftUI

struct LibraryView: View {
    @Bindable var model: LibraryModel
    @State private var categoryItem: Chapter?
    @State private var newCategory = ""
    @State private var removing: Chapter?
    @State private var columns = NavigationSplitViewVisibility.all
    @AppStorage("coverSize") private var coverSize = 166.0
    @AppStorage("listStyle") private var listStyle = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            VStack(spacing: 0) {
                List(selection: $model.shelf) {
                    Section("Collection") {
                        ForEach([Shelf.library, .current, .favorites, .bookmarks, .history], id: \.self) { shelf in
                            Label(shelf.title, systemImage: shelf.icon).tag(shelf)
                        }
                    }
                    Section("Discover") {
                        ForEach([Shelf.updates, .browse, .extensions], id: \.self) { shelf in
                            Label(shelf.title, systemImage: shelf.icon).tag(shelf)
                        }
                    }
                    if !model.categories.isEmpty {
                        Section("Categories") {
                            ForEach(model.categories, id: \.self) { name in
                                Label(name, systemImage: "folder").tag(Shelf.category(name))
                            }
                        }
                    }
                }.listStyle(.sidebar)
                Divider()
                HStack {
                    SettingsLink { Label("Settings", systemImage: "gearshape") }
                    Spacer()
                    Button { model.showHelp = true } label: { Image(systemName: "keyboard") }
                        .help("Keyboard shortcuts (⌘/)")
                }.buttonStyle(.plain).foregroundStyle(.secondary).padding(16)
            }
            .navigationSplitViewColumnWidth(min: 172, ideal: 215, max: 300)
        } detail: {
            Group {
                if model.shelf == .extensions { ExtensionsView(model: model, center: model.extensions) }
                else if model.shelf == .browse { BrowseView(model: model) }
                else { collection.searchable(text: $model.query, prompt: "Search manga") }
            }
            .navigationTitle(model.selectedSeries?.lastPathComponent ?? model.shelf.title)
            .toolbar {
                if model.selectedSeries != nil {
                    ToolbarItem(placement: .navigation) {
                        Button("All Series", systemImage: "chevron.backward") {
                            model.selectedSeries = nil
                            model.query = ""
                        }.keyboardShortcut("[")
                    }
                }
                if model.shelf != .browse && model.shelf != .extensions {
                    ToolbarItemGroup {
                        Button { model.add(model.library.folders, refresh: true) } label: {
                            Label("Check for New Chapters", systemImage: "arrow.clockwise")
                        }.disabled(model.library.folders.isEmpty || model.importing).help("Check folders (⌘R)")
                        Menu {
                            Picker("Sort by", selection: $model.order) {
                                ForEach(Ordering.allCases) { Text($0.rawValue).tag($0) }
                            }.pickerStyle(.inline)
                            if model.shelf == .library {
                                Toggle("Hide Completed", isOn: $model.library.preferences.hideRead)
                            }
                            Divider()
                            Button(listStyle ? "Show Grid" : "Show List") { listStyle.toggle() }
                            Button("Larger Covers") { coverSize = min(260, coverSize + 20) }.disabled(listStyle || coverSize >= 260)
                            Button("Smaller Covers") { coverSize = max(110, coverSize - 20) }.disabled(listStyle || coverSize <= 110)
                        } label: { Label("Display Options", systemImage: "slider.horizontal.3") }
                    }
                }
                ToolbarItem {
                    Button { model.choose() } label: { Label("Add Manga", systemImage: "plus") }.help("Add manga (⌘O)")
                }
            }
        }
        .onChange(of: model.library.chapters.count) {
            if let folder = model.selectedSeries,
               !model.library.chapters.contains(where: { $0.url.deletingLastPathComponent() == folder }) {
                model.selectedSeries = nil
            }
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

    @ViewBuilder private var collection: some View {
        let items = model.filtered.filter { item in
            guard let folder = model.selectedSeries else { return true }
            return item.url.deletingLastPathComponent() == folder
        }
        if items.isEmpty {
            if !model.query.isEmpty { ContentUnavailableView.search(text: model.query) }
            else if model.shelf == .library && model.library.chapters.isEmpty { welcome }
            else {
                ContentUnavailableView {
                    Label(model.shelf.title, systemImage: model.shelf.icon)
                } description: { Text(emptyMessage) }
            }
        } else {
            VStack(spacing: 0) {
                ScrollView {
                    if listStyle || model.selectedSeries != nil || [.history, .bookmarks, .updates].contains(model.shelf) {
                        LazyVStack(spacing: 0) {
                            ForEach(items) { item in
                                row(item).contextMenu { menu(item) }
                                Divider()
                            }
                        }.padding(.horizontal, 24)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: coverSize, maximum: coverSize * 1.5),
                                                     spacing: 20, alignment: .top)], spacing: 24) {
                            if model.shelf == .library && model.query.isEmpty {
                                let groups = Dictionary(grouping: items) { item in
                                    item.series.isEmpty ? item.url : item.url.deletingLastPathComponent()
                                }
                                ForEach(items) { item in
                                    let key = item.series.isEmpty ? item.url : item.url.deletingLastPathComponent()
                                    if let chapters = groups[key], chapters.count > 1 {
                                        if item.id == chapters.first?.id { seriesCard(key, chapters: chapters) }
                                    } else {
                                        card(item).contextMenu { menu(item) }
                                    }
                                }
                            } else {
                                ForEach(items) { item in
                                    card(item).contextMenu { menu(item) }
                                }
                            }
                        }.padding(24)
                    }
                }.id(model.shelf)
                Divider()
                HStack {
                    Text("\(items.count) " + (items.count == 1 ? "chapter" : "chapters"))
                    Spacer()
                    if let status = model.status { Text(status) }
                }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.vertical, 7)
            }
        }
    }

    private var emptyMessage: String {
        switch model.shelf {
        case .current: "Your unfinished chapters will appear here."
        case .favorites: "Use the heart on a chapter to keep it here."
        case .bookmarks: "Press ⌘B while reading to save a page."
        case .history: "Your recently opened chapters will appear here."
        case .updates: "Add a manga folder to discover new chapters."
        default: "No chapters match your filters."
        }
    }

    private var welcome: some View {
        VStack(spacing: 0) {
            HStack(spacing: 13) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 62, height: 62)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Mihon").font(.system(size: 30, weight: .bold, design: .rounded))
                    Text("Your manga library").foregroundStyle(.secondary)
                }
            }.padding(.bottom, 26)
            VStack(spacing: 12) {
                Image(systemName: "books.vertical").font(.system(size: 38, weight: .light)).foregroundStyle(.tint)
                Text("Drop manga here").font(.title2.weight(.semibold))
                Text("Open a comic archive, PDF or folder of images.\nAdd a series folder to follow new chapters.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).lineSpacing(3)
                Button { model.choose() } label: {
                    Label("Add Manga", systemImage: "plus").frame(minWidth: 125)
                }.buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 6)
                Text("CBZ, CBR, CB7, ZIP, RAR, 7Z, PDF and images").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 30).frame(maxWidth: 455)
            .background(.tint.opacity(0.04), in: RoundedRectangle(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).stroke(.tint.opacity(0.45), style: .init(lineWidth: 1.5, dash: [6,5])) }
            HStack(spacing: 24) {
                Button { model.shelf = .browse } label: { Label("Browse catalogs", systemImage: "globe") }
                Button { model.showHelp = true } label: { Label("Keyboard shortcuts", systemImage: "keyboard") }
            }.buttonStyle(.link).padding(.top, 22)
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func seriesCard(_ folder: URL, chapters: [Chapter]) -> some View {
        let ordered = chapters.sorted(by: LibraryModel.compare)
        let remaining = ordered.filter { !$0.completed }
        let latest = remaining.filter { $0.opened != nil }.max {
            ($0.opened ?? .distantPast) < ($1.opened ?? .distantPast)
        }
        let next = latest ?? remaining.first ?? ordered[0]
        return VStack(alignment: .leading, spacing: 8) {
            Button { model.selectedSeries = folder } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Cover(item: ordered[0]).clipShape(RoundedRectangle(cornerRadius: 9))
                        .shadow(color: .black.opacity(0.16), radius: 4, y: 2)
                        .overlay(alignment: .topTrailing) {
                            Label(String(chapters.count), systemImage: "square.stack.fill")
                                .font(.caption.weight(.semibold)).foregroundStyle(.white)
                                .padding(7).background(.black.opacity(0.7), in: Capsule()).padding(7)
                        }
                    Text(folder.lastPathComponent).font(.headline).lineLimit(2)
                    Text(remaining.isEmpty ? "Completed" : "\(remaining.count) unread")
                        .font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button { model.open(next.id, at: remaining.isEmpty ? 0 : nil) } label: {
                Label(next.title, systemImage: "play.fill").lineLimit(1)
            }.buttonStyle(.link).help("Read \(next.title)")
        }
    }

    private func card(_ item: Chapter) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                Button { model.open(item.id) } label: {
                    Cover(item: item)
                        .overlay(alignment: .bottom) {
                            if item.opened != nil {
                                GeometryReader { proxy in
                                    Rectangle().fill(Color.accentColor).frame(width: proxy.size.width * item.progress)
                                }.frame(height: 4).background(.black.opacity(0.5))
                            }
                        }.clipShape(RoundedRectangle(cornerRadius: 9))
                        .shadow(color: .black.opacity(0.16), radius: 4, y: 2)
                }.buttonStyle(.plain)
                heart(item).padding(7)
            }
            Button { model.open(item.id) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.headline).lineLimit(2)
                    if !item.series.isEmpty { Text(item.series).lineLimit(1).foregroundStyle(.secondary) }
                    Text(detail(item)).foregroundStyle(.secondary).font(.caption)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }

    private func heart(_ item: Chapter) -> some View {
        Button { model.edit(item.id) { $0.favorite.toggle() } } label: {
            Image(systemName: item.favorite ? "heart.fill" : "heart").foregroundStyle(item.favorite ? .pink : .white)
                .frame(width: 28, height: 28).background(.black.opacity(0.58), in: Circle())
        }.buttonStyle(.plain).help(item.favorite ? "Remove from favorites" : "Favorite")
    }

    private func detail(_ item: Chapter) -> String {
        if let count = item.missingPages { return "\(count) unavailable · Retry in Extensions" }
        if item.completed { return "Completed" }
        if item.opened != nil { return "Page \(item.page + 1) of \(item.count)" }
        return "Unread"
    }

    private func row(_ item: Chapter) -> some View {
        HStack(spacing: 14) {
            Button { model.open(item.id) } label: {
                HStack(spacing: 14) {
                    Cover(item: item).frame(width: 55).clipShape(RoundedRectangle(cornerRadius: 4))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.title).font(.headline)
                        Text([item.series, item.author, detail(item)].filter { !$0.isEmpty }.joined(separator: " · "))
                            .foregroundStyle(.secondary)
                        if model.shelf == .history, let date = item.opened { Text(date.formatted()).font(.caption) }
                        if model.shelf == .updates { Text(item.added.formatted()).font(.caption) }
                    }
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if model.shelf == .bookmarks {
                Menu("\(item.bookmarks.count) saved") {
                    ForEach(item.bookmarks.sorted(), id: \.self) { index in
                        Button("Page \(index + 1)") { model.open(item.id, at: index) }
                    }
                }.fixedSize()
            }
            heart(item)
            Menu { menu(item) } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
        }.padding(.vertical, 12)
    }

    @ViewBuilder private func menu(_ item: Chapter) -> some View {
        Button("Read") { model.open(item.id) }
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
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        Button("Remove from Library…", role: .destructive) { removing = item }
    }
}

private actor Covers {
    static let shared = Covers()
    private let cache = NSCache<NSURL, CGImage>()
    init() { cache.totalCostLimit = 48 * 1024 * 1024 }

    func thumbnail(_ url: URL) -> CGImage? {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        guard !Task.isCancelled, let book = try? Documents.load(url, coverOnly: true),
              let cover = book.pages.first?.render(limit: 520) else { return nil }
        cache.setObject(cover, forKey: url as NSURL, cost: cover.bytesPerRow * cover.height)
        return cover
    }
}

private struct Cover: View {
    let item: Chapter
    @State private var bitmap: CGImage?

    var body: some View {
        RoundedRectangle(cornerRadius: 6).fill(.quaternary).aspectRatio(0.7, contentMode: .fit)
            .overlay {
                if let bitmap {
                    GeometryReader { proxy in
                        Image(decorative: bitmap, scale: 1).resizable().scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                    }
                } else { Image(systemName: "book.closed").font(.title).foregroundStyle(.secondary) }
            }
            .accessibilityLabel(item.title)
            .task(id: item.id) { bitmap = await Covers.shared.thumbnail(item.url) }
    }
}
