import Foundation

enum Layout: String, Codable, CaseIterable, Identifiable {
    case double = "Two Pages", single = "Single Page", strip = "Continuous"
    case vertical = "Paged (vertical)", gapped = "Long strip with gaps"

    var id: Self { self }
    var isStrip: Bool { self == .strip || self == .gapped }
    var isHorizontal: Bool { self == .double || self == .single }
    var title: String { self == .strip ? "Long strip" : rawValue }
    var icon: String {
        switch self {
        case .double: "book"
        case .single: "doc"
        case .strip: "rectangle.portrait"
        case .vertical: "arrow.up.and.down.square"
        case .gapped: "rectangle.split.1x2"
        }
    }
}

enum ReadingMode: String, Codable, CaseIterable {
    case leftToRight = "Paged (left to right)"
    case rightToLeft = "Paged (right to left)"
    case vertical = "Paged (vertical)"
    case strip = "Long strip"
    case gapped = "Long strip with gaps"
}

enum Scale: String, Codable, CaseIterable, Identifiable {
    case fit = "Fit Page", width = "Fit Width", height = "Fit Height", actual = "Actual Size"
    case stretch = "Stretch", smart = "Smart Fit"
    var id: Self { self }
}

enum Appearance: String, Codable, CaseIterable, Identifiable {
    case system = "System", dark = "Dark", light = "Light"
    var id: Self { self }
}

struct Preferences: Codable {
    var hiddenShelves: Set<Shelf>?
    var layout = Layout.single
    var singlePageDefaultApplied: Bool? = true
    var rtl = true
    var soloCover = false
    var scale = Scale.fit
    var appearance = Appearance.system
    var paper = false
    var readerSettings: ReaderSettings?
    var reader: ReaderSettings {
        get { readerSettings ?? ReaderSettings(background: paper ? .white : .black) }
        set { readerSettings = newValue }
    }
    var paired: Bool?
    var defaultLayout: SeriesLayout {
        get { SeriesLayout(self) }
        set {
            layout = newValue.layout
            rtl = newValue.rtl
            soloCover = newValue.soloCover
            scale = newValue.scale
            paired = newValue.paired
        }
    }
    var grayscale: Bool?
    var invert: Bool?
    var brightness: Double?
    var skipCompleted: Bool?
    var downloadAhead: Int?
    var removeAfterRead: Bool?
    var removeAfterMarkedRead: Bool?
    var skipUpdateWithUnread: Bool?
    var skipUpdateNotStarted: Bool?
    var skipUpdateCompleted: Bool?
    var defaultCategory: String?
    var hideRead = false
    var hideLibraryEntries: Bool?
    var dailyBackups: Bool?
    var checkHours = 0
    var seconds = 10
    var gap = 0
}

struct SeriesLayout: Codable, Equatable {
    var layout: Layout
    var rtl: Bool
    var soloCover: Bool
    var scale: Scale
    var paired: Bool?

    var reversed: Bool { layout.isHorizontal && rtl }
    var mode: ReadingMode {
        get {
            switch layout {
            case .single, .double: rtl ? .rightToLeft : .leftToRight
            case .vertical: .vertical
            case .strip: .strip
            case .gapped: .gapped
            }
        }
        set {
            if layout.isHorizontal { paired = layout == .double }
            switch newValue {
            case .leftToRight, .rightToLeft:
                rtl = newValue == .rightToLeft
                layout = paired == true ? .double : .single
            case .vertical: layout = .vertical
            case .strip: layout = .strip
            case .gapped: layout = .gapped
            }
        }
    }

    mutating func select(_ choice: Layout) {
        if layout.isHorizontal { paired = layout == .double }
        layout = choice
    }

    init(_ preferences: Preferences) {
        layout = preferences.layout
        rtl = preferences.rtl
        soloCover = preferences.soloCover
        scale = preferences.scale
        paired = preferences.paired
    }
}

struct Spreads {
    let groups: [[Int]]
    private let groupForPage: [Int]

    init(wide: [Bool], double: Bool, soloCover: Bool) {
        var pairs = [[Int]]()
        var index = 0
        while index < wide.count {
            let pair = double && !(index == 0 && soloCover) && !wide[index]
                && index + 1 < wide.count && !wide[index + 1]
            pairs.append(pair ? [index, index + 1] : [index])
            index += pair ? 2 : 1
        }
        groups = pairs
        groupForPage = pairs.indices.flatMap { Array(repeating: $0, count: pairs[$0].count) }
    }

    func index(of page: Int) -> Int {
        groupForPage.indices.contains(page) ? groupForPage[page] : 0
    }

    func displayed(at page: Int, rtl: Bool) -> [Int] {
        guard !groups.isEmpty else { return [] }
        let pages = groups[index(of: page)]
        return rtl ? pages.reversed() : pages
    }

    func turn(from page: Int, by delta: Int) -> Int? {
        let next = index(of: page) + delta
        return groups.indices.contains(next) ? groups[next].first : nil
    }
}

struct Chapter: Identifiable, Codable {
    let url: URL
    var id: URL { url }
    var title: String
    var series: String
    var author = ""
    var added = Date()
    var opened: Date?
    var page = 0
    var count = 0
    var completed = false
    var favorite = false
    var categories = Set<String>()
    var bookmarks = Set<Int>()
    var origin: URL?
    var onlineSeries: String?
    var chapterLink: String?
    var missingPages: Int?
    var coverPage: Int?
    var readingSeconds: Int?

    init(url: URL, series: String = "") {
        self.url = url.standardizedFileURL
        self.series = series
        title = url.hasDirectoryPath ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
    }

    var sourceSeriesKey: String? {
        if let onlineSeries { return onlineSeries }
        // Older downloads only recorded the series hash in their folder path.
        guard origin?.scheme == "mihon-source" else { return nil }
        let key = url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
        return key.count == 64 && key.allSatisfy(\.isHexDigit) ? key : nil
    }

    var progress: Double {
        if completed { return 1 }
        return count == 0 ? 0 : Double(page + 1) / Double(count)
    }

    mutating func record(page index: Int, count total: Int) {
        count = total
        page = min(max(0, index), max(0, total - 1))
        opened = Date()
        if page == total - 1 && missingPages == nil { completed = true }
    }
}

struct Library: Codable {
    var chapters = [Chapter]()
    var folders = [URL]()
    var catalogs = [URL]()
    var preferences = Preferences()
    var lastCheck: Date?
    var seriesLayouts: [String: SeriesLayout]?
    var subscriptions: [String: FollowedSeries]?
    var chapterOptions: [String: ChapterOptions]?
    var defaultChapterOptions: ChapterOptions?
    var libraryDisplay: LibraryDisplayOptions?
    var categoryOrder: [String]?
    var importedPages: [URL: Int]?
    var onlineRead: Set<URL>?
    var starredChapters: Set<URL>?
    var pinnedSources: Set<String>?
    var lastUsedSource: String?
    var queue: [DownloadJob]?

    mutating func add(_ sources: [Chapter]) {
        var paths = Set(chapters.map(\.url))
        for item in sources where paths.insert(item.url).inserted {
            chapters.append(item)
        }
    }

    func backup() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    static func read(_ data: Data) throws -> Library {
        let library = try JSONDecoder().decode(Library.self, from: data)
        let urls = library.chapters.map(\.url)
        guard Set(urls).count == urls.count, urls.allSatisfy(\.isFileURL),
              library.folders.allSatisfy(\.isFileURL), library.catalogs.allSatisfy({ $0.scheme == "https" }),
              (2...120).contains(library.preferences.seconds),
              (0...40).contains(library.preferences.gap),
              library.chapters.allSatisfy({ chapter in
                  chapter.page >= 0 && chapter.page < max(1, chapter.count)
                      && chapter.bookmarks.allSatisfy { (0..<chapter.count).contains($0) }
              }) else { throw CocoaError(.fileReadCorruptFile) }
        return library
    }
}
