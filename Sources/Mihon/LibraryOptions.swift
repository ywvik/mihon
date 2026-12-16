import Foundation

enum InterfaceStyle: String, Codable, CaseIterable, Identifiable {
    case floatingGlass = "Floating Glass"
    case floatingDock = "Floating Dock"
    case studio = "Studio 3-Pane"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .floatingGlass: "sidebar.left"
        case .floatingDock: "dock.rectangle"
        case .studio: "rectangle.split.3x1"
        }
    }

    var summary: String {
        switch self {
        case .floatingGlass: "Native sidebar with floating glass"
        case .floatingDock: "Full-width with floating dock and 2-column manga page"
        case .studio: "Icon rail, library list, and live chapter pane"
        }
    }
}

struct LibraryDisplayOptions: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable, Identifiable {
        case compactGrid = "Compact grid"
        case comfortableGrid = "Comfortable grid"
        case coverOnlyGrid = "Cover-only grid"
        case list = "List"

        var id: Self { self }
        var isList: Bool { self == .list }
    }

    enum Sort: String, Codable, CaseIterable, Identifiable {
        case alphabetical = "Alphabetically"
        case lastRead = "Last read"
        case unreadCount = "Unread count"
        case totalChapters = "Total chapters"
        case latestChapter = "Latest chapter"
        case dateAdded = "Date added"
        case random = "Random"

        var id: Self { self }
    }

    var interfaceStyle: InterfaceStyle = .floatingGlass
    var downloaded: ChapterOptions.Filter = .all
    var unread: ChapterOptions.Filter = .all
    var started: ChapterOptions.Filter = .all
    var bookmarked: ChapterOptions.Filter = .all
    var completed: ChapterOptions.Filter = .all
    var sort: Sort = .alphabetical
    var ascending = true
    var displayMode: Mode = .comfortableGrid
    var showDownloadBadge = true
    var showUnreadBadge = true
    var showLocalBadge = true
    var showContinueButton = true
    var showCategoryTabs = true
    var showCategoryCounts = true

    enum CodingKeys: String, CodingKey {
        case interfaceStyle, downloaded, unread, started, bookmarked, completed
        case sort, ascending, displayMode
        case showDownloadBadge, showUnreadBadge, showLocalBadge
        case showContinueButton, showCategoryTabs, showCategoryCounts
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        interfaceStyle = try c.decodeIfPresent(InterfaceStyle.self, forKey: .interfaceStyle) ?? .floatingGlass
        downloaded = try c.decodeIfPresent(ChapterOptions.Filter.self, forKey: .downloaded) ?? .all
        unread = try c.decodeIfPresent(ChapterOptions.Filter.self, forKey: .unread) ?? .all
        started = try c.decodeIfPresent(ChapterOptions.Filter.self, forKey: .started) ?? .all
        bookmarked = try c.decodeIfPresent(ChapterOptions.Filter.self, forKey: .bookmarked) ?? .all
        completed = try c.decodeIfPresent(ChapterOptions.Filter.self, forKey: .completed) ?? .all
        sort = try c.decodeIfPresent(Sort.self, forKey: .sort) ?? .alphabetical
        ascending = try c.decodeIfPresent(Bool.self, forKey: .ascending) ?? true
        displayMode = try c.decodeIfPresent(Mode.self, forKey: .displayMode) ?? .comfortableGrid
        showDownloadBadge = try c.decodeIfPresent(Bool.self, forKey: .showDownloadBadge) ?? true
        showUnreadBadge = try c.decodeIfPresent(Bool.self, forKey: .showUnreadBadge) ?? true
        showLocalBadge = try c.decodeIfPresent(Bool.self, forKey: .showLocalBadge) ?? true
        showContinueButton = try c.decodeIfPresent(Bool.self, forKey: .showContinueButton) ?? true
        showCategoryTabs = try c.decodeIfPresent(Bool.self, forKey: .showCategoryTabs) ?? true
        showCategoryCounts = try c.decodeIfPresent(Bool.self, forKey: .showCategoryCounts) ?? true
    }

    var hasFilters: Bool {
        downloaded != .all || unread != .all || started != .all || bookmarked != .all || completed != .all
    }

    mutating func clearFilters() {
        downloaded = .all
        unread = .all
        started = .all
        bookmarked = .all
        completed = .all
    }
}

extension Library {
    var displayOptions: LibraryDisplayOptions {
        get { libraryDisplay ?? LibraryDisplayOptions() }
        set { libraryDisplay = newValue }
    }

    var orderedCategories: [String] {
        var result = [String]()
        var seen = Set<String>()
        for name in categoryOrder ?? [] {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && seen.insert(trimmed).inserted { result.append(trimmed) }
        }
        let used = Set(chapters.flatMap(\.categories) + following.flatMap(\.categories))
        for name in used.sorted() where seen.insert(name).inserted { result.append(name) }
        return result
    }

    mutating func addCategory(_ raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var list = orderedCategories
        guard !list.contains(name) else { return }
        list.append(name)
        categoryOrder = list
    }

    mutating func renameCategory(_ old: String, to raw: String) {
        let new = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty, old != new else { return }
        var list = orderedCategories
        if let index = list.firstIndex(of: old) {
            if list.contains(new) { list.remove(at: index) } else { list[index] = new }
        } else if !list.contains(new) {
            list.append(new)
        }
        categoryOrder = list
        for index in chapters.indices where chapters[index].categories.remove(old) != nil {
            chapters[index].categories.insert(new)
        }
        if var subs = subscriptions {
            for key in subs.keys where subs[key]?.categories.remove(old) != nil {
                subs[key]?.categories.insert(new)
            }
            subscriptions = subs
        }
    }

    mutating func deleteCategory(_ name: String) {
        var list = orderedCategories
        list.removeAll { $0 == name }
        categoryOrder = list.isEmpty ? nil : list
        for index in chapters.indices { chapters[index].categories.remove(name) }
        if var subs = subscriptions {
            for key in subs.keys { subs[key]?.categories.remove(name) }
            subscriptions = subs
        }
    }

    mutating func moveCategory(_ name: String, by offset: Int) {
        var list = orderedCategories
        guard let index = list.firstIndex(of: name), list.indices.contains(index + offset) else { return }
        list.swapAt(index, index + offset)
        categoryOrder = list
    }
}
