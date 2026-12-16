import Foundation

extension OnlineChapter {
    var number: Double? {
        guard let chapterNumber, chapterNumber.isFinite, chapterNumber >= 0 else { return nil }
        return chapterNumber
    }

    var uploaded: Date? {
        guard let uploadDate, uploadDate > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(uploadDate) / 1000)
    }

    func title(numberOnly: Bool) -> String {
        guard numberOnly, let number else { return name }
        let label = number.formatted(.number.grouping(.never).precision(.fractionLength(0...6)))
        return "Chapter \(label)"
    }
}

struct ChapterOptions: Codable, Equatable {
    enum Filter: String, Codable {
        case all, yes, no

        func matches(_ value: Bool) -> Bool {
            self == .all || (self == .yes) == value
        }
    }

    enum Sort: String, Codable {
        case source, number, date, title
    }

    var read = Filter.all
    var downloaded = Filter.all
    var bookmarked = Filter.all
    var group = ""
    var sort = Sort.source
    var descending = true
    var numberOnly = false
    var showDates = true
    var showGroups = true
    var showThumbnails = true

    private var filtersStatus: Bool { read != .all || downloaded != .all || bookmarked != .all }
    var hasFilters: Bool { filtersStatus || !group.isEmpty }

    mutating func clearFilters() {
        read = .all
        downloaded = .all
        bookmarked = .all
        group = ""
    }

    var shared: Self {
        var copy = self
        copy.group = ""
        return copy
    }

    func filtered(_ chapters: [OnlineChapter], query: String, manga: OnlineManga,
                  local: [URL: Chapter], completed: Set<URL>, stars: Set<URL>,
                  keeping link: String? = nil, skipRead: Bool = false,
                  onDisk: Set<URL>? = nil) -> [OnlineChapter] {
        chapters.filter { item in
            if item.url == link { return true }
            if !group.isEmpty && item.scanlator != group { return false }
            if !query.isEmpty && !item.name.localizedCaseInsensitiveContains(query)
                && !item.title(numberOnly: true).localizedCaseInsensitiveContains(query) { return false }
            guard filtersStatus || skipRead else { return true }
            let origin = manga.origin(for: item)
            let saved = local[origin]
            let finished = saved?.completed ?? completed.contains(origin)
            guard !(skipRead && finished), read.matches(finished), bookmarked.matches(stars.contains(origin)) else {
                return false
            }
            if downloaded == .all { return true }
            let available = saved.map { onDisk?.contains($0.id) ?? FileManager.default.fileExists(atPath: $0.url.path) } ?? false
            return downloaded.matches(available)
        }
    }

    func readingOrder(_ chapters: [OnlineChapter]) -> [OnlineChapter] {
        var ascending = self
        ascending.descending = false
        return ascending.ordered(chapters)
    }

    func ordered(_ chapters: [OnlineChapter]) -> [OnlineChapter] {
        switch sort {
        case .source: return descending ? chapters : Array(chapters.reversed())
        case .number: return chapters.sorted { precedes($0.number, $1.number) }
        case .date: return chapters.sorted { precedes($0.uploaded, $1.uploaded) }
        case .title:
            let order: ComparisonResult = descending ? .orderedDescending : .orderedAscending
            return chapters.sorted { $0.name.localizedStandardCompare($1.name) == order }
        }
    }

    private func precedes<Value: Comparable>(_ lhs: Value?, _ rhs: Value?) -> Bool {
        guard let lhs else { return false }
        guard let rhs else { return true }
        return descending ? lhs > rhs : lhs < rhs
    }
}

extension Library {
    var chaptersByOrigin: [URL: Chapter] {
        chapters.reduce(into: [:]) { result, item in
            if let origin = item.origin { result[origin] = item }
        }
    }

    func readerOptions(for series: String) -> ChapterOptions {
        var settings = options(for: series)
        if !preferences.reader.skipFiltered { settings.clearFilters() }
        return settings
    }

    func options(for series: String) -> ChapterOptions {
        chapterOptions?[series] ?? defaultChapterOptions ?? ChapterOptions()
    }

    mutating func setOptions(_ options: ChapterOptions, for series: String) {
        if chapterOptions == nil { chapterOptions = [:] }
        chapterOptions?[series] = options
    }
}
