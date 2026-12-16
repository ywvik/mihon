import SwiftUI

extension LibraryModel {
    func navigate(to shelf: Shelf) {
        if shelf == .extensions {
            extensions.backToSources()
            extensions.section = .sources
        }
        self.shelf = shelf
        selectedSeries = nil
        selectedFollowedKey = nil
    }

    var primaryShelves: [Shelf] {
        var items: [Shelf] = [.library]
        if inSidebar(.updates) { items.append(.updates) }
        if inSidebar(.history) { items.append(.history) }
        items.append(.extensions)
        if inSidebar(.browse) { items.append(.browse) }
        items.append(.more)
        return items
    }
}

struct LibraryNavigation: View {
    @Bindable var model: LibraryModel

    var body: some View {
        let collections = [Shelf.current, .updates, .history, .favorites, .bookmarks].filter(model.inSidebar)
        let libraryShelves = [Shelf.library] + collections
        let discoverShelves: [Shelf] = [.extensions] + (model.inSidebar(.browse) ? [.browse] : []) + [.more]
        List(selection: Binding(get: { model.shelf }, set: { model.navigate(to: $0) })) {
            Section("Library") {
                ForEach(libraryShelves, id: \.self, content: sidebarRow)
            }
            if !model.categories.isEmpty {
                Section("Categories") {
                    ForEach(model.categories, id: \.self) { sidebarRow(.category($0)) }
                }
            }
            Section("Discover") {
                ForEach(discoverShelves, id: \.self, content: sidebarRow)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            if model.incognito || model.downloadedOnly {
                HStack(spacing: 8) {
                    if model.incognito { Label("Incognito", systemImage: "eyeglasses") }
                    if model.downloadedOnly { Label("Offline", systemImage: "arrow.down.circle") }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .liquidGlass(in: Capsule())
                .padding(.bottom, 10)
            }
        }
    }

    private func sidebarRow(_ shelf: Shelf) -> some View {
        Label(shelf.title, systemImage: shelf.icon)
            .badge(model.badge(for: shelf))
            .tag(shelf)
    }
}

struct FloatingNavigationDock: View {
    @Bindable var model: LibraryModel

    var body: some View {
        HStack(spacing: 4) {
            ForEach(model.primaryShelves, id: \.self) { shelf in
                let active = model.shelf == shelf
                let count = model.badge(for: shelf)
                Button { model.navigate(to: shelf) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: shelf.icon).font(.system(size: 13, weight: .semibold))
                        Text(shelf.title).font(.callout.weight(active ? .semibold : .medium))
                        if count > 0 {
                            Text("\(count)")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(active ? Color.white.opacity(0.24) : Color.accentColor, in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                    .foregroundStyle(active ? .white : .primary)
                    .padding(.horizontal, 11).padding(.vertical, 7)
                    .background(active ? Color.accentColor : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(shelf.title)
            }
        }
        .padding(5)
        .liquidGlass(in: Capsule())
        .contentShape(Capsule())
    }
}

struct StudioIconRail: View {
    @Bindable var model: LibraryModel

    var body: some View {
        let topShelves = model.primaryShelves.filter { $0 != .more }
        VStack(spacing: 8) {
            ForEach(topShelves, id: \.self) { railButton($0) }
            Spacer(minLength: 0)
            if model.incognito {
                Image(systemName: "eyeglasses").font(.caption).foregroundStyle(.secondary).help("Incognito mode")
            }
            if model.downloadedOnly {
                Image(systemName: "arrow.down.circle").font(.caption).foregroundStyle(.secondary).help("Downloaded only")
            }
            railButton(.more)
        }
        .padding(.vertical, 12)
        .frame(width: 52)
        .background(.ultraThinMaterial)
    }

    private func railButton(_ shelf: Shelf) -> some View {
        let active = model.shelf == shelf
        let count = model.badge(for: shelf)
        return Button { model.navigate(to: shelf) } label: {
            Image(systemName: shelf.icon)
                .font(.system(size: 16, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? .white : .secondary)
                .frame(width: 36, height: 36)
                .background(active ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if count > 0 && !active {
                        Circle().fill(Color.accentColor).frame(width: 7, height: 7).offset(x: -4, y: 4)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(count > 0 ? "\(shelf.title) (\(count))" : shelf.title)
    }
}

struct MoreView: View {
    @Bindable var model: LibraryModel

    var body: some View {
        Form {
            Section {
                Picker("Interface style", selection: $model.library.displayOptions.interfaceStyle) {
                    ForEach(InterfaceStyle.allCases) { style in
                        Label(style.rawValue, systemImage: style.symbol).tag(style)
                    }
                }
                Toggle(isOn: $model.downloadedOnly) {
                    Label("Downloaded only", systemImage: "arrow.down.circle")
                    Text("Show local chapters in the library")
                }
                Toggle(isOn: $model.incognito) {
                    Label("Incognito mode", systemImage: "eyeglasses")
                    Text("Pause reading history and progress")
                }
            }
            Section {
                Button { model.showDownloads = true } label: {
                    Label("Download queue", systemImage: "tray.and.arrow.down")
                }.disabled(model.library.queue?.isEmpty != false)
                Button { model.showCategories = true } label: {
                    Label("Categories", systemImage: "tag")
                }
                Button { model.showStatistics = true } label: { Label("Statistics", systemImage: "chart.bar") }
                Menu {
                    Button("Back Up Library…") { model.backup() }
                    Button("Restore Library…") { model.restore() }
                    Button("Import Android Backup…") { model.importAndroidBackup() }.disabled(model.importing)
                    Divider()
                    Button("Manage Storage & Cache…") { model.showStorage = true }
                } label: { Label("Data and storage", systemImage: "externaldrive") }
            }
            Section {
                SettingsLink { Label("Settings", systemImage: "gearshape") }
                Button {
                    model.extensions.manageStores()
                    model.shelf = .extensions
                } label: { Label("Extension stores", systemImage: "puzzlepiece.extension") }
                Button { model.shelf = .browse } label: { Label("Catalogs", systemImage: "globe") }
                Button { model.showHelp = true } label: { Label("Keyboard shortcuts", systemImage: "keyboard") }
                Menu {
                    ForEach(Shelf.collections + [.browse, .updates], id: \.self) { shelf in
                        Toggle(shelf.title, isOn: Binding(
                            get: { model.library.preferences.hiddenShelves?.contains(shelf) != true },
                            set: { model.setSidebar(shelf, enabled: $0) }
                        ))
                    }
                } label: { Label("Show collections", systemImage: "sidebar.left") }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

struct StorageSheet: View {
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var downloadsBytes: Int64?
    @State private var coversBytes: Int64?
    @State private var message: String?

    private func format(_ bytes: Int64?) -> String {
        guard let bytes else { return "Calculating…" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func refreshSizes() async {
        let downloadsRoot = model.extensions.downloads
        async let dlSize = Task.detached(priority: .utility) { LibraryModel.directoryBytes(downloadsRoot) }.value
        async let coverSize = model.seriesCovers.diskBytes()
        downloadsBytes = await dlSize
        coversBytes = await coverSize
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Storage & Cache").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Form {
                Section("Disk Usage") {
                    LabeledContent("Downloaded chapters", value: format(downloadsBytes))
                    LabeledContent("Cover cache", value: format(coversBytes))
                }
                Section("Cleanup") {
                    Button("Delete Read Downloads") {
                        let count = model.deleteReadDownloads()
                        message = count == 0
                            ? "No completed downloads to delete."
                            : "Deleted \(count) completed " + (count == 1 ? "download." : "downloads.")
                        Task { await refreshSizes() }
                    }
                    Button("Clear Cover Cache") {
                        Task {
                            await model.seriesCovers.clearCache()
                            message = "Cover cache cleared."
                            await refreshSizes()
                        }
                    }
                    if FileManager.default.fileExists(atPath: model.extensions.downloads.path) {
                        Button("Show Downloads in Finder") {
                            NSWorkspace.shared.open(model.extensions.downloads)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            if let message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(width: 440, height: 340)
        .task { await refreshSizes() }
    }
}
