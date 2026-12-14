import XCTest
@testable import Mihon

final class FollowingTests: XCTestCase {
    let manga = OnlineManga(id: 5, title: "River", author: "Kai", description: nil, sourceId: "9", url: "/river")

    func testBrowseFilterMatchesSourceAndURLAndRestoresAfterRestart() throws {
        var library = Library()
        let other = OnlineManga(id: 6, title: manga.title, author: nil, description: nil, sourceId: "8", url: manga.url)
        let entries = [manga, other]
        library.follow(FollowedSeries(manga: manga, source: "Example", chapters: []))
        XCTAssertEqual(library.browseResults(entries).count, 2)
        library.hideFollowed = true
        XCTAssertTrue(library.browseResults([manga]).isEmpty)
        let restored = try Library.read(library.backup())
        XCTAssertEqual(restored.browseResults(entries).map(\.id), [other.id])
        library.hideFollowed = false
        XCTAssertEqual(library.browseResults(entries).count, 2)
    }

    func chapter(_ number: Int) -> OnlineChapter {
        OnlineChapter(id: number, index: number, name: String(number), pageCount: 1, scanlator: nil, url: "/\(number)")
    }

    @MainActor
    func testUpdatesUseChapterLinksAndSurviveRestart() throws {
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        var entry = FollowedSeries(manga: manga, source: "Test", chapters: [chapter(1)])
        entry.notes = "Read next"
        entry.categories = ["Adventure"]
        model.library.follow(entry)
        XCTAssertTrue(model.canCheck)
        XCTAssertFalse(model.inSidebar(.updates))
        model.updateSeries(manga, chapters: [chapter(2), chapter(1)])
        model.updateSeries(manga, chapters: [chapter(1), chapter(2)])
        XCTAssertTrue(model.inSidebar(.updates))
        XCTAssertEqual(model.badge(for: .updates), 1)
        model.save()
        let restored = LibraryModel(home: home.url)
        restored.shelf = .category("Adventure")
        restored.query = "next"
        XCTAssertTrue(restored.selectionHasContent)
        XCTAssertEqual(restored.matchingSeries.first?.pending, ["/2"])
        restored.updateSeries(manga, chapters: [chapter(1)])
        XCTAssertFalse(restored.inSidebar(.updates))
    }

    @MainActor
    func testDownloadedOnlyHidesOnlineEntriesWithoutHidingUpdates() throws {
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        var series = FollowedSeries(manga: manga, source: "Sample", chapters: [chapter(1)])
        series.pending = ["/1"]
        model.library.follow(series)
        let local = Chapter(url: home.url.appendingPathComponent("one"))
        model.library.chapters = [local]
        model.downloadedOnly = true
        XCTAssertTrue(model.matchingSeries.isEmpty)
        XCTAssertEqual(model.filtered.map(\.id), [local.id])
        model.shelf = .updates
        XCTAssertEqual(model.matchingSeries.first?.id, series.id)
        model.shelf = .library
        model.downloadedOnly = false
        XCTAssertEqual(model.matchingSeries.first?.id, series.id)
    }

    @MainActor
    func testAutomaticDownloadsRespectPausedQueueAndIncognito() throws {
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        let chapters = (1...6).reversed().map(chapter)
        let entry = FollowedSeries(manga: manga, source: "Sample", chapters: chapters)
        model.library.follow(entry)
        model.library.queue = [DownloadJob(manga: manga, chapter: chapter(6))]
        var local = Chapter(url: home.url.appendingPathComponent("one"))
        local.onlineSeries = entry.id
        local.chapterLink = chapter(1).url
        model.downloadAhead(after: local)
        XCTAssertEqual(model.library.queue?.count, 1)
        model.library.preferences.downloadAhead = 2
        model.incognito = true
        model.downloadAhead(after: local)
        XCTAssertEqual(model.library.queue?.count, 1)
        model.incognito = false
        model.downloadAhead(after: local)
        model.downloadAhead(after: local)
        XCTAssertEqual(model.library.queue?.map(\.chapter.id), [6, 2, 3])
        XCTAssertNil(model.downloadTask)
    }

    @MainActor
    func testNextChapterUsesSourceOrderBeforeDownloadedChapters() throws {
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        let entries = [chapter(3), chapter(2), chapter(1)]
        model.extensions.title = manga
        model.extensions.chapters = entries
        let saved = try [1, 3].map { number in
            let folder = home.url.appendingPathComponent("Chapter \(number)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var item = Chapter(url: folder)
            item.onlineSeries = manga.seriesKey
            item.chapterLink = chapter(number).url
            item.origin = manga.origin(for: chapter(number))
            return item
        }
        model.library.add(saved)
        model.active = saved[0].id
        let online = manga.origin(for: chapter(2))
        XCTAssertEqual(model.destination(1)?.id, online)
        model.readerSettings.transition = true
        model.chapter(1, fromPage: true)
        XCTAssertEqual(model.proposedChapter?.id, online)
        XCTAssertNil(model.library.queue)
        model.downloadedOnly = true
        XCTAssertEqual(model.destination(1)?.id, saved[1].id)
        model.downloadedOnly = false
        model.library.preferences.skipCompleted = true
        model.library.onlineRead = [online]
        XCTAssertEqual(model.destination(1)?.id, saved[1].id)
        model.active = saved[1].id
        XCTAssertNil(model.destination(1))
    }

    func testChangeSourceTransfersOnlyUnambiguousProgress() throws {
        var library = Library()
        let next = OnlineManga(id: 8, title: "River", author: nil, description: nil, sourceId: "10", url: "/river")
        let entry = FollowedSeries(manga: manga, source: "A", chapters: [chapter(1), chapter(2)],
                                   notes: "note", categories: ["Test"])
        library.follow(entry)
        library.mark(Set(entry.chapters.map(manga.origin)), read: true)
        library.starredChapters = [manga.origin(for: chapter(1))]
        XCTAssertThrowsError(try library.migrate(entry, to: manga, source: "A", chapters: entry.chapters))
        XCTAssertThrowsError(try library.migrate(entry, to: next, source: "B", chapters: []))
        try library.migrate(entry, to: next, source: "B", chapters: [chapter(1), chapter(2), chapter(2)])
        XCTAssertEqual(library.following.first?.notes, "note")
        XCTAssertEqual(library.following.first?.categories, ["Test"])
        XCTAssertTrue(library.starredChapters!.contains(next.origin(for: chapter(1))))
        XCTAssertTrue(library.onlineRead!.contains(next.origin(for: chapter(1))))
        XCTAssertFalse(library.onlineRead!.contains(next.origin(for: chapter(2))))
    }

    func testOnlineActionsMatchDownloadedCopiesAndBackup() throws {
        var library = Library()
        let origin = manga.origin(for: chapter(2))
        var local = Chapter(url: URL(fileURLWithPath: "/Users/Test/2.cbz"))
        local.origin = origin
        local.record(page: 1, count: 5)
        library.add([local])
        library.mark([origin], read: true)
        XCTAssertTrue(library.chapters[0].completed)
        library.starredChapters = [origin]
        library.queue = [DownloadJob(manga: manga, chapter: chapter(1))]
        var copy = try Library.read(library.backup())
        XCTAssertEqual(copy.queue?.first?.id, manga.origin(for: chapter(1)))
        XCTAssertEqual(copy.starredChapters, [origin])
        copy.mark([origin], read: false)
        XCTAssertFalse(copy.chapters[0].completed)
        XCTAssertEqual(copy.chapters[0].page, 0)
        XCTAssertNil(copy.chapters[0].opened)
    }
}
