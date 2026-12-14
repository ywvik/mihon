import XCTest
@testable import Mihon

final class ChapterOptionsTests: XCTestCase {
    private let manga = OnlineManga(id: 1, title: "Test", author: nil, description: nil, sourceId: "1", url: "/test")

    private func chapter(_ id: Int, number: Double? = nil, date: Int64? = nil) -> OnlineChapter {
        OnlineChapter(id: id, index: id, name: "Issue \(id)", pageCount: 3,
                      scanlator: id.isMultiple(of: 2) ? "Team" : nil, url: "/\(id)",
                      chapterNumber: number, uploadDate: date)
    }

    func testChapterSettingsUseExistingSeriesAndChapterKeys() {
        XCTAssertEqual(manga.seriesKey, "997d29063fcdf19ef98903efa347d854f830dd0499306bfb02a4b3c07ee88a67")
        let origin = manga.origin(for: chapter(1))
        XCTAssertEqual(origin.lastPathComponent, "ecd9c7bab408acfa25c78e4723e0002f28382fa7420ec7ed5107f19ec329c07d")
    }

    func testSortPreservesTiesAndKeepsUnknownValuesLast() {
        let items = [chapter(9), chapter(10, number: 2.5, date: 5000),
                     chapter(2, number: 2, date: 9000), chapter(1, number: 2, date: 0)]
        var options = ChapterOptions()
        XCTAssertEqual(options.ordered(items).map(\.id), [9, 10, 2, 1])
        options.descending = false
        XCTAssertEqual(options.ordered(items).map(\.id), [1, 2, 10, 9])
        options.sort = .number
        XCTAssertEqual(options.ordered(items).map(\.id), [2, 1, 10, 9])
        options.descending = true
        XCTAssertEqual(options.ordered(items).map(\.id), [10, 2, 1, 9])
        options.sort = .date
        XCTAssertEqual(options.ordered(items).map(\.id), [2, 10, 9, 1])
        options.descending = false
        XCTAssertEqual(options.ordered(items).map(\.id), [10, 2, 9, 1])
        options.sort = .title
        XCTAssertEqual(options.ordered(items).map(\.id), [1, 2, 9, 10])
        XCTAssertEqual(chapter(9, number: -1).title(numberOnly: true), "Issue 9")
        XCTAssertEqual(chapter(9, number: 0).title(numberOnly: true), "Chapter 0")
    }

    func testStatusFiltersCombineWithGroupSearchAndOfflineAvailability() throws {
        let home = try ScratchFolder()
        defer { withExtendedLifetime(home) {} }
        let items = [chapter(3), chapter(2, number: 12), chapter(1)]
        let origins = items.map(manga.origin)
        var options = ChapterOptions()
        let local = [origins[1]: Chapter(url: home.url, series: "Test"),
                     origins[2]: Chapter(url: home.url.appendingPathComponent("gone"), series: "Test")]
        func result(_ query: String = "") -> [Int] {
            options.filtered(items, query: query, manga: manga, local: local,
                             completed: [origins[0], origins[1]], stars: [origins[1]]).map(\.id)
        }
        options.read = .yes
        XCTAssertEqual(result(), [3])
        options.read = .no
        options.downloaded = .no
        options.bookmarked = .no
        XCTAssertEqual(result(), [1])
        options.downloaded = .yes
        XCTAssertTrue(result().isEmpty)
        options.bookmarked = .yes
        options.group = "Team"
        XCTAssertEqual(result("Chapter 12"), [2])
        XCTAssertEqual(result("issue 2"), [2])
        options.sort = .date
        options.clearFilters()
        XCTAssertEqual(result(), [3, 2, 1])
        XCTAssertEqual(options.sort, .date)
    }

    func testSettingsSurviveBackupAndMigrationWithoutSharingTranslationGroups() throws {
        var library = try Library.read(Library().backup())
        let options = ChapterOptions(read: .no, group: "A", sort: .number, numberOnly: true, showDates: false)
        library.setOptions(options, for: manga.seriesKey)
        library.defaultChapterOptions = options.shared
        let entry = FollowedSeries(manga: manga, source: "First", chapters: [chapter(1)])
        library.follow(entry)
        var saved = try Library.read(library.backup())
        XCTAssertEqual(saved.options(for: manga.seriesKey), options)
        XCTAssertEqual(saved.options(for: "other").group, "")
        XCTAssertTrue(saved.options(for: "other").numberOnly)
        XCTAssertNil(saved.following.first?.chapters.first?.number)
        let target = OnlineManga(id: 2, title: "Test", author: nil, description: nil, sourceId: "2", url: "/new")
        try saved.migrate(entry, to: target, source: "Second", chapters: [chapter(1)])
        XCTAssertEqual(saved.chapterOptions?[target.seriesKey], options.shared)
        saved.chapterOptions?.removeValue(forKey: manga.seriesKey)
        XCTAssertEqual(saved.options(for: manga.seriesKey), options.shared)
    }

    @MainActor
    func testDownloadsCountOnlyEligibleChaptersInReadingOrder() throws {
        let home = try ScratchFolder()
        defer { withExtendedLifetime(home) {} }
        let model = LibraryModel(home: home.url)
        let items = (1...32).map { chapter($0) }
        let origins = items.map(manga.origin)
        model.library.queue = [DownloadJob(manga: manga, chapter: items[1])]
        model.library.onlineRead = [origins[0]]
        model.library.starredChapters = [origins[0], origins[2], origins[3]]
        var complete = Chapter(url: home.url)
        complete.origin = origins[2]
        var lost = Chapter(url: home.url.appendingPathComponent("gone"))
        lost.origin = origins[3]
        var partial = Chapter(url: home.url)
        partial.origin = origins[4]
        partial.missingPages = 1
        model.library.chapters = [complete, lost, partial]
        let source = Array((items + [items[4]]).reversed())
        func targets(_ choice: ChapterDownload) -> [OnlineChapter] {
            model.downloadCandidates(manga, chapters: source, choice: choice)
        }
        for count in [1, 5, 10, 25] {
            XCTAssertEqual(targets(.unread(count)).map(\.id), Array(4..<(4 + count)))
        }
        XCTAssertEqual(targets(.unread(nil)).count, 29)
        XCTAssertEqual(targets(.bookmarked).map(\.id), [1, 4])
        XCTAssertEqual(targets(.all).count, 30)
        model.library.chapters[1].completed = true
        XCTAssertEqual(targets(.unread(1)).first?.id, 5)
        model.library.chapters[1].completed = false
        model.enqueue(manga, chapters: targets(.unread(5)))
        XCTAssertEqual(model.library.queue?.map(\.chapter.id), [2, 4, 5, 6, 7, 8])
        XCTAssertNil(model.downloadTask)
        XCTAssertTrue(model.downloadCandidates(manga, chapters: [items[1]], choice: .all).isEmpty)
    }
}
