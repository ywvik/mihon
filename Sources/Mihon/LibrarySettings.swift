import SwiftUI

struct LibrarySettingsPopover: View {
    @Bindable var model: LibraryModel
    @Binding var coverSize: Double
    @Environment(\.dismiss) private var dismiss
    @State private var tab = Tab.filter

    private enum Tab { case filter, sort, display }

    var body: some View {
        let options = $model.library.displayOptions
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Library Settings").font(.headline)
                Spacer()
                if tab == .filter && options.wrappedValue.hasFilters {
                    Button("Clear") { model.library.displayOptions.clearFilters() }
                        .buttonStyle(.borderless)
                }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Picker("Tab", selection: $tab) {
                Text("Filter").tag(Tab.filter)
                Text("Sort").tag(Tab.sort)
                Text("Display").tag(Tab.display)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 10) {
                switch tab {
                case .filter:
                    filterRow("Downloaded", "Downloaded", "Not Downloaded",
                              model.downloadedOnly ? .constant(.yes) : options.downloaded)
                        .disabled(model.downloadedOnly)
                    filterRow("Unread", "Unread", "Read", options.unread)
                    filterRow("Started", "Started", "Not Started", options.started)
                    filterRow("Bookmarked", "Bookmarked", "Not Bookmarked", options.bookmarked)
                    filterRow("Completed", "Completed", "Ongoing", options.completed)
                case .sort:
                    ForEach(LibraryDisplayOptions.Sort.allCases) { sort in
                        let selected = options.wrappedValue.sort == sort
                        Button {
                            if sort == .random {
                                model.library.displayOptions.sort = .random
                                model.randomSeed &+= 1
                            } else if selected {
                                model.library.displayOptions.ascending.toggle()
                            } else {
                                model.library.displayOptions.sort = sort
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: sortIcon(for: sort, selected: selected, ascending: options.wrappedValue.ascending))
                                    .frame(width: 18)
                                    .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear))
                                Text(sort.rawValue)
                                    .foregroundStyle(.primary)
                                Spacer()
                            }
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                case .display:
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Interface style").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Picker("Interface style", selection: options.interfaceStyle) {
                            ForEach(InterfaceStyle.allCases) { style in
                                Text(style.rawValue).tag(style)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)

                        Divider()
                        Text("Display mode").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Picker("Display mode", selection: options.displayMode) {
                            ForEach(LibraryDisplayOptions.Mode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.radioGroup)

                        if !options.wrappedValue.displayMode.isList {
                            HStack {
                                Text("Cover size")
                                Slider(value: $coverSize, in: 110...240, step: 10)
                            }
                        }

                        Divider()
                        Text("Badges").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Toggle("Downloaded chapters", isOn: options.showDownloadBadge)
                        Toggle("Unread chapters", isOn: options.showUnreadBadge)
                        Toggle("Local source", isOn: options.showLocalBadge)
                        Toggle("Continue reading button", isOn: options.showContinueButton)

                        Divider()
                        Text("Tabs").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Toggle("Show category tabs", isOn: options.showCategoryTabs)
                        Toggle("Show number of items", isOn: options.showCategoryCounts)
                            .disabled(!options.wrappedValue.showCategoryTabs)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 165, alignment: .topLeading)
        }
        .padding(18)
        .frame(width: 390)
    }

    private func sortIcon(for sort: LibraryDisplayOptions.Sort, selected: Bool, ascending: Bool) -> String {
        if sort == .random { return "arrow.clockwise" }
        return ascending ? "arrow.up" : "arrow.down"
    }

    private func filterRow(_ label: String, _ yes: String, _ no: String,
                           _ value: Binding<ChapterOptions.Filter>) -> some View {
        Picker(selection: value) {
            Text("All").tag(ChapterOptions.Filter.all)
            Text(yes).tag(ChapterOptions.Filter.yes)
            Text(no).tag(ChapterOptions.Filter.no)
        } label: {
            Text(label).frame(width: 110, alignment: .leading)
        }
    }
}

struct CategoriesSheet: View {
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var renaming: String?
    @State private var renameText = ""

    var body: some View {
        let categories = model.categories
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Categories").font(.title3.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            HStack(spacing: 8) {
                TextField("New category name", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(createCategory)
                Button("Add", action: createCategory)
                    .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if categories.isEmpty {
                ContentUnavailableView {
                    Label("No categories yet", systemImage: "tag")
                } description: {
                    Text("Create categories to organize your library into tabs.")
                }
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                List {
                    ForEach(Array(categories.enumerated()), id: \.element) { index, name in
                        HStack(spacing: 10) {
                            Image(systemName: "tag").foregroundStyle(.secondary)
                            Text(name).font(.body)
                            Spacer()
                            Button { model.library.moveCategory(name, by: -1) } label: {
                                Image(systemName: "arrow.up")
                            }
                            .buttonStyle(.borderless)
                            .disabled(index == 0)
                            .help("Move up")
                            Button { model.library.moveCategory(name, by: 1) } label: {
                                Image(systemName: "arrow.down")
                            }
                            .buttonStyle(.borderless)
                            .disabled(index == categories.count - 1)
                            .help("Move down")
                            Button {
                                renaming = name
                                renameText = name
                            } label: {
                                Image(systemName: "pencil")
                            }
                            .buttonStyle(.borderless)
                            .help("Rename")
                            Button(role: .destructive) {
                                if model.activeCategory == name { model.activeCategory = nil }
                                if model.shelf == .category(name) { model.shelf = .library }
                                model.library.deleteCategory(name)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Delete category")
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset)
                .frame(minHeight: 200)
            }
        }
        .padding(20)
        .frame(width: 440, height: 380)
        .alert("Rename Category", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
               presenting: renaming) { old in
            TextField("Category name", text: $renameText)
            Button("Rename") {
                let updated = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !updated.isEmpty {
                    model.library.renameCategory(old, to: updated)
                    if model.activeCategory == old { model.activeCategory = updated }
                    if model.shelf == .category(old) { model.shelf = .category(updated) }
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    private func createCategory() {
        model.library.addCategory(newName)
        newName = ""
    }
}
