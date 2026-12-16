import SwiftUI

struct QuickSwitcherSheet: View {
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var searchFocused: Bool

    struct ActionItem: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let symbol: String
        var manga: OnlineManga? = nil
        var chapter: Chapter? = nil
        let perform: () -> Void
    }

    private var items: [ActionItem] {
        var list = [ActionItem]()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)

        func matches(_ texts: String...) -> Bool {
            q.isEmpty || texts.contains { $0.localizedCaseInsensitiveContains(q) }
        }

        // 1. Continue Reading
        for chapter in model.recentSeries.prefix(q.isEmpty ? 3 : 8) {
            let title = chapter.series.isEmpty ? chapter.title : chapter.series
            let subtitle = "Continue · \(chapter.title) · Page \(chapter.page + 1) of \(max(1, chapter.count))"
            if matches(title, chapter.title, "continue") {
                list.append(ActionItem(id: "resume:\(chapter.id.absoluteString)", title: title, subtitle: subtitle, symbol: "play.fill", chapter: chapter) {
                    model.open(chapter.id)
                })
            }
        }

        // 2. Followed Library Manga
        for entry in model.library.following {
            if matches(entry.manga.title, entry.source, entry.manga.author ?? "", entry.notes) {
                let count = entry.chapters.count
                let subtitle = "\(entry.source) · \(count) " + (count == 1 ? "chapter" : "chapters")
                list.append(ActionItem(id: "follow:\(entry.id)", title: entry.manga.title, subtitle: subtitle, symbol: "book.closed", manga: entry.manga) {
                    model.close()
                    model.shelf = .library
                    model.selectedSeries = nil
                    model.selectedFollowedKey = entry.id
                })
            }
        }

        // 3. Local Series Folders
        let localFolders = Dictionary(grouping: model.library.chapters.filter { $0.origin?.scheme != "mihon-source" && !$0.series.isEmpty }) {
            $0.url.deletingLastPathComponent()
        }
        for (folder, chapters) in localFolders.sorted(by: { $0.key.lastPathComponent < $1.key.lastPathComponent }) {
            let name = chapters.first?.series ?? folder.lastPathComponent
            if matches(name, "local") {
                list.append(ActionItem(id: "local:\(folder.absoluteString)", title: name,
                                       subtitle: "Local · \(chapters.count) chapters", symbol: "folder", chapter: chapters.first) {
                    model.close()
                    model.shelf = .library
                    model.selectedFollowedKey = nil
                    model.selectedSeries = folder
                })
            }
        }

        // 4. Shelves & Quick Commands
        let commands: [(String, String, String, () -> Void)] = [
            ("Library", "Go to Library", "books.vertical", { model.close(); model.navigate(to: .library) }),
            ("Updates", "Check newly released chapters", "sparkles", { model.close(); model.navigate(to: .updates) }),
            ("History", "Go to reading history", "clock", { model.close(); model.navigate(to: .history) }),
            ("Browse", "Open sources & extensions", "safari", { model.close(); model.navigate(to: .extensions) }),
            ("Check for New Chapters", "Refresh library updates", "arrow.clockwise", { model.checkUpdates() }),
            ("Manage Categories", "Create, rename, or reorder categories", "tag", { model.showCategories = true }),
            ("Storage & Cache", "Inspect disk usage and clear cache", "externaldrive", { model.showStorage = true }),
            ("Reading Statistics", "View library and reading stats", "chart.bar", { model.showStatistics = true }),
            (model.incognito ? "Disable Incognito Mode" : "Enable Incognito Mode", "Pause history and progress", "eyeglasses", { model.incognito.toggle() }),
        ]
        for (title, subtitle, symbol, action) in commands where matches(title, subtitle) {
            list.append(ActionItem(id: "cmd:\(title)", title: title, subtitle: subtitle, symbol: symbol, perform: action))
        }

        for style in InterfaceStyle.allCases where matches(style.rawValue, "interface style", "layout") {
            let current = model.library.displayOptions.interfaceStyle == style
            list.append(ActionItem(
                id: "style:\(style.rawValue)",
                title: "Style: \(style.rawValue)",
                subtitle: current ? "Active interface style" : style.summary,
                symbol: style.symbol
            ) {
                model.library.displayOptions.interfaceStyle = style
            })
        }

        return Array(list.prefix(24))
    }

    private func runSelected(_ list: [ActionItem]) {
        guard list.indices.contains(selectedIndex) else { return }
        let action = list[selectedIndex].perform
        dismiss()
        action()
    }

    var body: some View {
        let list = items
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Jump to manga, shelf, or command…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($searchFocused)
                    .onSubmit { runSelected(list) }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 14)

            Divider()

            if list.isEmpty {
                ContentUnavailableView.search(text: query)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(list.enumerated()), id: \.element.id) { index, item in
                                let active = index == selectedIndex
                                Button {
                                    dismiss()
                                    item.perform()
                                } label: {
                                    HStack(spacing: 12) {
                                        if let manga = item.manga {
                                            MangaCover(model: model, manga: manga).frame(width: 24, height: 34)
                                        } else if let chapter = item.chapter {
                                            MangaCover(model: model, item: chapter).frame(width: 24, height: 34)
                                        } else {
                                            Image(systemName: item.symbol)
                                                .font(.system(size: 14, weight: .medium))
                                                .foregroundStyle(active ? .white : .secondary)
                                                .frame(width: 24)
                                        }
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(item.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                            Text(item.subtitle).font(.caption)
                                                .foregroundStyle(active ? Color.white.opacity(0.82) : Color.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .foregroundStyle(active ? .white : .primary)
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(active ? Color.accentColor : Color.clear,
                                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .id(index)
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: selectedIndex) { proxy.scrollTo(selectedIndex, anchor: .center) }
                }
            }
        }
        .frame(width: 520, height: 380)
        .onAppear { searchFocused = true }
        .onChange(of: query) { selectedIndex = 0 }
        .onKeyPress(.downArrow) {
            if !list.isEmpty { selectedIndex = min(list.count - 1, selectedIndex + 1) }
            return .handled
        }
        .onKeyPress(.upArrow) {
            if !list.isEmpty { selectedIndex = max(0, selectedIndex - 1) }
            return .handled
        }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
    }
}
