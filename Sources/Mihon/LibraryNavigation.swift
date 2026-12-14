import SwiftUI

struct LibraryNavigation: View {
    @Bindable var model: LibraryModel

    var body: some View {
        VStack(spacing: 8) {
            Spacer()
            ForEach([Shelf.library, .updates, .history, .extensions, .more], id: \.self) { shelf in
                let selected = model.shelf == shelf || (shelf == .extensions && model.shelf == .browse)
                let count = model.badge(for: shelf)
                Button {
                    if shelf == .extensions {
                        model.extensions.backToSources()
                        model.extensions.section = .sources
                    }
                    model.shelf = shelf
                    model.selectedSeries = nil
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: shelf.icon).font(.system(size: 18, weight: .medium))
                            .frame(width: 54, height: 31)
                            .background(selected ? Color.accentColor.opacity(0.23) : .clear, in: Capsule())
                            .overlay(alignment: .topTrailing) {
                                if count > 0 {
                                    Text(count.formatted()).font(.caption2.bold()).foregroundStyle(.white)
                                        .padding(.horizontal, 5).frame(minHeight: 15)
                                        .background(.red, in: Capsule()).offset(x: 5, y: -4)
                                }
                            }
                        Text(shelf.title).font(.callout.weight(selected ? .semibold : .regular))
                    }.frame(width: 88, height: 55).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .disabled(!model.inSidebar(shelf))
            }
            Spacer()
        }.frame(width: 94).background(.bar)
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
        }.formStyle(.grouped)
    }
}
