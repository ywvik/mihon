import SwiftUI

struct LibraryNavigation: View {
    @Bindable var model: LibraryModel

    private var selection: Binding<Shelf> {
        Binding(
            get: { model.shelf },
            set: { select($0) }
        )
    }

    private func select(_ shelf: Shelf) {
        if shelf == .extensions {
            model.extensions.backToSources()
            model.extensions.section = .sources
        }
        model.shelf = shelf
        model.selectedSeries = nil
    }

    var body: some View {
        let collections = [Shelf.current, .updates, .history, .favorites, .bookmarks].filter(model.inSidebar)
        let libraryShelves = [Shelf.library] + collections
        let discoverShelves: [Shelf] = [.extensions] + (model.inSidebar(.browse) ? [.browse] : []) + [.more]
        List(selection: selection) {
            Section("Library") {
                ForEach(libraryShelves, id: \.self) { shelf in
                    sidebarRow(shelf)
                }
            }

            if !model.categories.isEmpty {
                Section("Categories") {
                    ForEach(model.categories, id: \.self) { name in
                        sidebarRow(.category(name))
                    }
                }
            }

            Section("Discover") {
                ForEach(discoverShelves, id: \.self) { shelf in
                    sidebarRow(shelf)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            if model.incognito || model.downloadedOnly {
                HStack(spacing: 8) {
                    if model.incognito {
                        Label("Incognito", systemImage: "eyeglasses")
                    }
                    if model.downloadedOnly {
                        Label("Offline", systemImage: "arrow.down.circle")
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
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

struct MoreView: View {
    @Bindable var model: LibraryModel

    var body: some View {
        Form {
            Section {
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
                Menu {
                    ForEach(model.categories, id: \.self) { name in
                        Button(name) { model.shelf = .category(name) }
                    }
                } label: { Label("Categories", systemImage: "tag") }.disabled(model.categories.isEmpty)
                Button { model.showStatistics = true } label: { Label("Statistics", systemImage: "chart.bar") }
                Menu {
                    Button("Back Up Library…") { model.backup() }
                    Button("Restore Library…") { model.restore() }
                    Button("Import Android Backup…") { model.importAndroidBackup() }.disabled(model.importing)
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
