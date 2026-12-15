import AppKit
import class SwiftUI.NSHostingView
import protocol SwiftUI.View
import XCTest
@testable import Mihon

final class ReadingTests: XCTestCase {
    @MainActor
    func testHistoryKeepsLatestMatchingEntryAndClearsOnlyDates() throws {
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        var chapters = ["A/One", "A/Two", "B/Three"].map {
            Chapter(url: home.url.appendingPathComponent($0), series: "Same title")
        }
        for index in chapters.indices {
            chapters[index].record(page: 3, count: 10)
            chapters[index].opened = Date(timeIntervalSince1970: Double(index))
            chapters[index].bookmarks = [3]
        }
        model.library.chapters = chapters
        model.shelf = .history
        XCTAssertEqual(model.history.map(\.title), ["Three", "Two"])
        model.query = "One"
        XCTAssertEqual(model.history.map(\.title), ["One"])
        model.query = ""
        model.library.clearHistory(for: chapters[1])
        XCTAssertEqual(model.history.map(\.title), ["Three", "One"])
        model.library.clearHistory(for: chapters[1], entireSeries: true)
        XCTAssertEqual(model.history.map(\.title), ["Three"])
        model.library.clearHistory()
        XCTAssertTrue(model.history.isEmpty)
        XCTAssertTrue(model.library.chapters.allSatisfy { $0.page == 3 && $0.bookmarks == [3] })
    }

    @MainActor
    func testSidebarFollowsContentsAndRemembersHiddenShelves() throws {
        let temp = try ScratchFolder()
        let model = LibraryModel(home: temp.url)
        XCTAssertTrue(model.inSidebar(.library))
        XCTAssertTrue(model.inSidebar(.updates))
        XCTAssertTrue(model.inSidebar(.extensions))
        let optional = Shelf.collections + [.browse]
        XCTAssertTrue(optional.filter(model.inSidebar).isEmpty)

        var item = Chapter(url: temp.url.appendingPathComponent("One.cbz"))
        item.record(page: 0, count: 8)
        item.bookmarks.insert(0)
        item.favorite = true
        model.library.add([item])
        model.library.catalogs.append(URL(string: "https://example.org/feed")!)
        XCTAssertEqual(optional.filter(model.inSidebar), optional)
        model.shelf = .favorites
        model.query = "no match"
        XCTAssertTrue(model.filtered.isEmpty)
        XCTAssertTrue(model.selectionHasContent)
        model.setSidebar(.favorites, enabled: false)
        XCTAssertEqual(model.shelf, .library)
        model.save()

        let restored = LibraryModel(home: temp.url)
        XCTAssertFalse(restored.inSidebar(.favorites))
        restored.setSidebar(.favorites, enabled: true)
        XCTAssertTrue(restored.inSidebar(.favorites))
        restored.shelf = .favorites
        restored.edit(item.id) { $0.favorite = false }
        XCTAssertFalse(restored.selectionHasContent)
        XCTAssertFalse(restored.inSidebar(.favorites))
        restored.edit(item.id) { $0.completed = true }
        XCTAssertFalse(restored.inSidebar(.current))
        XCTAssertTrue(restored.inSidebar(.history))
    }

    @MainActor
    func testEmptySeriesCanReturnToPopulatedShelf() throws {
        let temp = try ScratchFolder()
        let model = LibraryModel(home: temp.url)
        let first = Chapter(url: temp.url.appendingPathComponent("First/One.cbz"))
        let second = Chapter(url: temp.url.appendingPathComponent("Second/One.cbz"))
        model.library.add([first, second])
        model.selectedSeries = first.url.deletingLastPathComponent()
        model.library.preferences.hideRead = true
        XCTAssertTrue(model.selectionHasContent)
        model.edit(first.id) { $0.completed = true }
        XCTAssertFalse(model.selectionHasContent)
        model.selectedSeries = nil
        XCTAssertTrue(model.selectionHasContent)
        XCTAssertEqual(model.filtered.map(\.id), [second.id])
    }

    func testSinglePageDefaultAndOptionalPairing() {
        let settings = Preferences()
        XCTAssertEqual(settings.layout, .single)
        XCTAssertEqual(settings.scale, .fit)
        XCTAssertTrue(settings.rtl)
        let spreads = Spreads(wide: [false, false, false, true, true, false, false, false],
                              double: true, soloCover: settings.soloCover)
        XCTAssertEqual(spreads.groups, [[0, 1], [2], [3], [4], [5, 6], [7]])
        XCTAssertEqual(spreads.displayed(at: 1, rtl: true), [1, 0])
        XCTAssertEqual(spreads.displayed(at: 1, rtl: false), [0, 1])
        XCTAssertNil(spreads.turn(from: 0, by: -1))
        XCTAssertEqual(spreads.turn(from: 1, by: 1), 2)
        XCTAssertEqual(spreads.turn(from: 7, by: -1), 5)
        XCTAssertNil(spreads.turn(from: 7, by: 1))
    }

    func testPairingNeverDropsOrRepeatsPages() {
        for count in 0...24 {
            for cover in [true, false] {
                for double in [true, false] {
                    let wide = (0..<count).map { $0 % 7 == 4 }
                    let spreads = Spreads(wide: wide, double: double, soloCover: cover)
                    XCTAssertEqual(spreads.groups.flatMap { $0 }, Array(0..<count))
                    for group in spreads.groups where group.count == 2 {
                        XCTAssertTrue(double)
                        XCTAssertFalse(cover && group.contains(0))
                        XCTAssertFalse(group.contains { wide[$0] })
                    }
                }
            }
        }
    }

    func testBackupRestoresProgressAndRejectsInvalidData() throws {
        let url = URL(fileURLWithPath: "/tmp/One.cbz")
        var chapter = Chapter(url: url)
        chapter.record(page: 3, count: 8)
        chapter.categories = ["Classics"]
        chapter.bookmarks = [2, 6]
        var library = Library()
        library.add([chapter, Chapter(url: url)])
        library.preferences.layout = .strip
        let copy = try Library.read(library.backup())
        XCTAssertEqual(copy.chapters.count, 1)
        XCTAssertEqual(copy.chapters.first?.page, 3)
        XCTAssertEqual(copy.chapters.first?.bookmarks, [2, 6])
        XCTAssertEqual(copy.chapters.first?.categories, ["Classics"])
        XCTAssertEqual(copy.preferences.layout, .strip)
        library.chapters[0].bookmarks.insert(8)
        XCTAssertThrowsError(try Library.read(library.backup()))
        XCTAssertThrowsError(try Library.read(Data("{}".utf8)))
    }

    func testCatalogUsesHTTPSAndResolvesRelativeBookLinks() throws {
        let xml = """
        <feed xmlns="http://www.w3.org/2005/Atom">
        <entry><title>First</title><link type="application/vnd.comicbook+zip" href="1"/></entry>
        <entry><title>Second</title><link href="books/2.pdf"/></entry>
        <entry><title>Insecure</title><link href="http://example.org/test.cbz"/></entry>
        <entry><title>Local</title><link href="file:///tmp/local.pdf"/></entry>
        <link rel="next" href="next"/>
        </feed>
        """
        let entries = try CatalogEntry.parse(Data(xml.utf8), base: URL(string: "https://example.org/opds/start")!)
        XCTAssertEqual(entries.map(\.title), ["First", "Second", "Next catalog page"])
        XCTAssertEqual(entries.map(\.format), ["cbz", "pdf", nil])
        XCTAssertEqual(entries[1].url.absoluteString, "https://example.org/opds/books/2.pdf")
    }

    private func makePages(in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for index in [10, 2, 1] {
            let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: index * 10, pixelsHigh: 64,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            try image.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("\(index).png"))
        }
        try Data("<ComicInfo><Series>Series</Series><Writer>Artist</Writer></ComicInfo>".utf8)
            .write(to: directory.appendingPathComponent("ComicInfo.xml"))
    }

    @MainActor
    func testReloadLocalChapterRescansAndIgnoresLateResults() async throws {
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        let first = home.url.appendingPathComponent("First", isDirectory: true)
        let second = home.url.appendingPathComponent("Second", isDirectory: true)
        try makePages(in: first)
        try makePages(in: second)
        model.library.add([Chapter(url: first), Chapter(url: second)])
        model.incognito = true
        model.open(first, at: 1)
        while model.loading { try await Task.sleep(for: .milliseconds(5)) }
        let extra = first.appendingPathComponent("11.png")
        try FileManager.default.copyItem(at: first.appendingPathComponent("2.png"), to: extra)
        model.reloadChapter()
        await model.reloadTask?.value
        XCTAssertEqual(model.document?.pages.count, 4)
        XCTAssertEqual(model.page, 1)
        XCTAssertEqual(model.library.chapters[0].page, 0)
        model.go(3)
        try FileManager.default.removeItem(at: extra)
        model.reloadChapter()
        await model.reloadTask?.value
        XCTAssertEqual(model.page, 2)
        XCTAssertEqual(model.current?.count, 3)
        let revision = model.document?.revision
        try FileManager.default.removeItem(at: first)
        model.reloadChapter()
        await model.reloadTask?.value
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.document?.revision, revision)
        model.error = nil
        model.reloadChapter()
        let pending = model.reloadTask
        model.open(second)
        await pending?.value
        while model.loading { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNil(model.error)
        XCTAssertEqual(model.active, second)
        XCTAssertNil(model.reloadTask)
        model.close()
    }

    func testNaturalPageOrderMetadataAndArchiveCleanup() throws {
        let temp = try ScratchFolder()
        let dir = temp.url.appendingPathComponent("Chapter 2", isDirectory: true)
        try makePages(in: dir)
        let archive = temp.url.appendingPathComponent("Chapter 10.cbz")
        let zip = Process()
        zip.currentDirectoryURL = dir
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", archive.path, "10.png", "2.png", "1.png", "ComicInfo.xml"]
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        XCTAssertEqual(try Documents.discover(temp.url).map(\.title), ["Chapter 2", "Chapter 10"])
        for url in [archive, dir] {
            let doc = try Documents.load(url)
            XCTAssertEqual(doc.pages.map { $0.size.width }, [10, 20, 100])
            XCTAssertEqual(doc.metadata["Writer"], "Artist")
            XCTAssertEqual(doc.pages.first?.render(limit: 32)?.height, 32)
            let thumb = try Documents.load(url, coverOnly: true)
            XCTAssertEqual(thumb.pages.map { $0.size.width }, [10])
        }
        var book: Document? = try Documents.load(archive)
        let path = try XCTUnwrap(book?.scratch?.url.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        book = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testPDFAndInvalidInputs() throws {
        let folder = try ScratchFolder()
        XCTAssertThrowsError(try Documents.load(folder.url))
        let invalid = folder.url.appendingPathComponent("bad.cbz")
        try Data("corrupt".utf8).write(to: invalid)
        XCTAssertThrowsError(try Documents.load(invalid))
        let file = folder.url.appendingPathComponent("pages.pdf")
        var box = CGRect(x: 0, y: 0, width: 300, height: 500)
        let context = try XCTUnwrap(CGContext(file as CFURL, mediaBox: &box, nil))
        for _ in 1...3 {
            context.beginPDFPage(nil)
            context.fill(box)
            context.endPDFPage()
        }
        context.closePDF()
        let doc = try Documents.load(file)
        XCTAssertEqual(doc.pages.count, 3)
        XCTAssertEqual(doc.pages[1].render(limit: 200)?.width, 120)
    }

    @MainActor
    func testLibraryNavigationAndPersistence() async throws {
        let temp = try ScratchFolder()
        let dir = temp.url.appendingPathComponent("Chapter", isDirectory: true)
        try makePages(in: dir)
        let model = LibraryModel(home: temp.url)
        model.add([dir])
        for _ in 0..<100 where model.loading || model.importing {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNotNil(model.document)
        XCTAssertEqual(model.visible, [0])
        model.bookmark(0)
        model.edit(dir) { $0.favorite = true }
        model.turn(1)
        XCTAssertEqual(model.visible, [1])
        model.turn(1)
        XCTAssertEqual(model.page, 2)
        XCTAssertEqual(model.current?.completed, true)
        model.close()
        model.save()
        let restored = LibraryModel(home: temp.url)
        restored.shelf = .favorites
        XCTAssertEqual(restored.filtered.first?.page, 2)
        restored.shelf = .bookmarks
        XCTAssertEqual(restored.filtered.first?.bookmarks, [0])
        restored.shelf = .history
        restored.query = "artist"
        XCTAssertEqual(restored.filtered.count, 1)
        restored.shelf = .current
        XCTAssertTrue(restored.filtered.isEmpty)
    }

    func testExportOnlyIncludesDownloadedPages() throws {
        let home = try ScratchFolder()
        let directory = home.url.appendingPathComponent("book", isDirectory: true)
        try makePages(in: directory)
        let files = try Documents.contents(directory).filter { $0.pathExtension == "png" }
        for (index, file) in files.enumerated() {
            let name = String(format: "%06d.png", index + 1)
            try FileManager.default.moveItem(at: file, to: directory.appendingPathComponent(name))
        }
        try Data("Unrelated".utf8).write(to: directory.appendingPathComponent("notes.txt"))
        var chapter = Chapter(url: directory)
        chapter.count = 3
        let exported = home.url.appendingPathComponent("book.cbz")
        try chapter.exportArchive(to: exported)
        let document = try Documents.load(exported)
        XCTAssertEqual(document.pages.count, 3)
        XCTAssertTrue(document.pages.allSatisfy { $0.render(limit: 180) != nil })
        chapter.missingPages = 1
        XCTAssertThrowsError(try chapter.exportArchive(to: exported))
        chapter.missingPages = nil
        chapter.count = 4
        XCTAssertThrowsError(try chapter.exportArchive(to: exported))
    }

    @MainActor
    func testSeriesLayoutsFollowChaptersAndRestoreDefaults() throws {
        let temp = try ScratchFolder()
        let model = LibraryModel(home: temp.url)
        model.library.preferences.layout = .double
        let first = Chapter(url: temp.url.appendingPathComponent("book/1.cbz"), series: "Book")
        let next = Chapter(url: temp.url.appendingPathComponent("book/2.cbz"), series: "Book")
        let other = Chapter(url: temp.url.appendingPathComponent("different/1.cbz"), series: "Book")
        model.library.add([first, next, other])
        model.active = first.id
        model.usesSeriesLayout = true
        model.readerLayout.layout = .strip
        model.readerLayout.rtl = false
        model.readerLayout.scale = .width
        XCTAssertEqual(model.library.preferences.layout, .double)
        XCTAssertTrue(model.library.preferences.rtl)
        model.active = other.id
        XCTAssertEqual(model.readerLayout.layout, .double)
        XCTAssertTrue(model.readerLayout.rtl)
        model.save()
        let restored = LibraryModel(home: temp.url)
        restored.active = next.id
        XCTAssertEqual(restored.readerLayout.layout, .strip)
        XCTAssertEqual(restored.readerLayout.scale, .width)
        XCTAssertFalse(restored.readerLayout.rtl)
        restored.usesSeriesLayout = false
        XCTAssertEqual(restored.readerLayout.layout, .double)
        restored.readerLayout.soloCover = true
        XCTAssertTrue(restored.library.preferences.soloCover)
        restored.close()
        restored.readerLayout.layout = .single
        XCTAssertEqual(restored.library.preferences.layout, .double)
    }

    @MainActor
    func testDailyBackupsKeepSevenDatesAndLeaveOtherFilesAlone() throws {
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        let first = Date(timeIntervalSince1970: 1700000000)
        model.library.add([Chapter(url: home.url.appendingPathComponent("book.cbz"))])
        model.backupIfDue(now: first)
        XCTAssertFalse(FileManager.default.fileExists(atPath: model.backups.path))
        model.library.preferences.dailyBackups = true
        model.incognito = true
        model.backupIfDue(now: first)
        XCTAssertFalse(FileManager.default.fileExists(atPath: model.backups.path))
        model.incognito = false
        model.backupIfDue(now: first)
        let file = try XCTUnwrap(Documents.contents(model.backups).first)
        model.library.chapters[0].title = "Changed"
        model.backupIfDue(now: first)
        XCTAssertEqual(try Library.read(Data(contentsOf: file)).chapters[0].title, "book")
        let unrelated = model.backups.appendingPathComponent("Personal.json")
        try Data().write(to: unrelated)
        for day in 1...8 { model.backupIfDue(now: first.addingTimeInterval(Double(day) * 86400)) }
        XCTAssertNil(model.error)
        let remaining = try Documents.contents(model.backups)
        XCTAssertEqual(remaining.count, 8)
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    @MainActor
    func testIncognitoDoesNotRecordProgressOrTime() async throws {
        let temp = try ScratchFolder()
        let series = temp.url.appendingPathComponent("Series", isDirectory: true)
        for name in ["1", "2", "3"] {
            try makePages(in: series.appendingPathComponent(name, isDirectory: true))
        }
        let model = LibraryModel(home: temp.url)
        model.library.add(try Documents.discover(series))
        let items = model.filtered
        model.edit(items[1].id) { $0.completed = true }
        model.library.preferences.skipCompleted = true
        model.incognito = true
        model.open(items[0].id)
        while model.loading { try await Task.sleep(for: .milliseconds(20)) }
        model.go(2)
        model.recordReadingTime(10)
        XCTAssertEqual(model.page, 2)
        XCTAssertNil(model.library.chapters.first { $0.id == items[0].id }?.readingSeconds)
        XCTAssertNil(model.current?.opened)
        XCTAssertEqual(model.current?.completed, false)
        model.chapter(1)
        while model.loading { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(model.active, items[2].id)
        model.close()
        let saved = try Library.read(model.library.backup())
        XCTAssertTrue(saved.chapters.allSatisfy { $0.opened == nil && $0.page == 0 })
        model.incognito = false
        model.open(items[0].id)
        while model.loading { try await Task.sleep(for: .milliseconds(20)) }
        model.recordReadingTime(10)
        XCTAssertEqual(model.current?.readingSeconds, 10)
        XCTAssertNotNil(model.current?.opened)
    }

    @MainActor
    func testDirectionalKeysAndChapterBoundaries() async throws {
        let temp = try ScratchFolder()
        let root = temp.url.appendingPathComponent("Series", isDirectory: true)
        let first = root.appendingPathComponent("Chapter 1", isDirectory: true)
        let second = root.appendingPathComponent("Chapter 2", isDirectory: true)
        try makePages(in: first)
        try makePages(in: second)
        let model = LibraryModel(home: temp.url)
        model.library.preferences.layout = .double
        model.library.add(try Documents.discover(root))
        func loaded() async throws {
            for _ in 0..<100 where model.loading {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertFalse(model.loading)
            XCTAssertNil(model.error)
        }
        model.open(first)
        try await loaded()
        model.arrow(right: false, skipChapter: false)
        XCTAssertEqual(model.visible, [2])
        model.arrow(right: true, skipChapter: false)
        XCTAssertEqual(model.visible, [1, 0])
        model.library.preferences.rtl = false
        XCTAssertEqual(model.visible, [0, 1])
        model.arrow(right: true, skipChapter: false)
        XCTAssertEqual(model.page, 2)
        for _ in 0..<100 where model.nextAdjacent?.state.isLoaded != true {
            try await Task.sleep(for: .milliseconds(5))
        }
        model.turn(1)
        XCTAssertEqual(model.viewerTransition, .next)
        XCTAssertEqual(model.active, first)
        model.turn(1)
        XCTAssertNil(model.viewerTransition)
        XCTAssertEqual(model.active, second)
        XCTAssertEqual(model.page, 0)
        model.library.preferences.soloCover = true
        XCTAssertEqual(model.visible, [0])
        model.library.preferences.layout = .single
        model.turn(1)
        XCTAssertEqual(model.visible, [1])
        model.library.preferences.layout = .strip
        model.go(2)
        XCTAssertEqual(model.page, 2)
        model.magnify(100)
        XCTAssertEqual(model.zoom, 5)
        model.arrow(right: false, skipChapter: true)
        try await loaded()
        XCTAssertEqual(model.active, first)
        XCTAssertEqual(model.page, 0)
        XCTAssertEqual(model.zoom, 1)
    }

    @MainActor
    func testPagedTransitionShowsCardByDefaultAndSkipsWhenDisabled() async throws {
        let home = try ScratchFolder()
        let one = home.url.appendingPathComponent("Chapter 1", isDirectory: true)
        let two = home.url.appendingPathComponent("Chapter 2", isDirectory: true)
        try makePages(in: one)
        try makePages(in: two)
        let model = LibraryModel(home: home.url)
        model.library.add(try Documents.discover(home.url))
        model.open(one)
        while model.loading { try await Task.sleep(for: .milliseconds(5)) }
        let session = model.readerSession
        for _ in 0..<100 where model.nextAdjacent?.state.isLoaded != true {
            try await Task.sleep(for: .milliseconds(5))
        }
        let preloadedBook = try XCTUnwrap(model.nextAdjacent?.state.document)
        XCTAssertNotNil(PageCache.shared.preview(for: preloadedBook.pages[0]))
        XCTAssertEqual(model.active, one)
        XCTAssertNil(model.library.chapters.last?.opened)

        // Wide split on last page must finish second half before transition.
        model.readerSettings.paged.wide = .split
        model.go(2)
        model.advance(1)
        XCTAssertTrue(model.secondHalf)
        XCTAssertNil(model.viewerTransition)

        // With default alwaysShowTransition = true, next turn shows Next transition card.
        model.autoplay = true
        model.advance(1)
        XCTAssertEqual(model.viewerTransition, .next)
        XCTAssertEqual(model.active, one)
        XCTAssertEqual(model.chapterTransition(for: .next)?.to?.id, two)

        // Turning back returns to the last half of Chapter 1.
        model.advance(-1)
        XCTAssertNil(model.viewerTransition)
        XCTAssertTrue(model.secondHalf)

        // Advancing through the transition activates Chapter 2 seamlessly without resetting session.
        model.advance(1)
        XCTAssertEqual(model.viewerTransition, .next)
        model.advance(1)
        XCTAssertNil(model.viewerTransition)
        XCTAssertEqual(model.active, two)
        XCTAssertEqual(model.page, 0)
        XCTAssertEqual(model.readerSession, session)
        XCTAssertEqual(model.document?.revision, preloadedBook.revision)
        XCTAssertTrue(model.autoplay)
        XCTAssertEqual(model.prevAdjacent?.state.chapter?.id, one)

        // Turning backward past page 0 crosses Prev transition to the last half of Chapter 1.
        model.advance(-1)
        XCTAssertEqual(model.viewerTransition, .prev)
        model.advance(-1)
        XCTAssertNil(model.viewerTransition)
        XCTAssertEqual(model.active, one)
        XCTAssertEqual(model.page, 2)
        XCTAssertTrue(model.secondHalf)
        XCTAssertFalse(model.autoplay)

        // With alwaysShowTransition = false and Chapter 2 already loaded, turning forward skips transition.
        model.readerSettings.alwaysShowTransition = false
        model.advance(1)
        XCTAssertNil(model.viewerTransition)
        XCTAssertEqual(model.active, two)
        XCTAssertEqual(model.page, 0)

        // Reaching end of last chapter shows "no next chapter", reveals controls and stops autoplay.
        model.immersive = true
        model.autoplay = true
        model.go(2, second: true)
        model.advance(1)
        XCTAssertEqual(model.viewerTransition, .next)
        XCTAssertNil(model.chapterTransition(for: .next)?.to)
        XCTAssertFalse(model.immersive)
        XCTAssertFalse(model.autoplay)
        XCTAssertEqual(model.active, two)
        model.close()
    }

    @MainActor
    func testLongStripScrollsSeamlesslyAcrossChaptersAndBack() async throws {
        _ = NSApplication.shared
        let home = try ScratchFolder()
        let first = home.url.appendingPathComponent("Chapter 1", isDirectory: true)
        let second = home.url.appendingPathComponent("Chapter 2", isDirectory: true)
        try makePages(in: first)
        try makePages(in: second)
        let model = LibraryModel(home: home.url)
        model.library.add(try Documents.discover(home.url))
        model.library.preferences.layout = .strip
        model.open(first, at: 0)
        while model.loading { try await Task.sleep(for: .milliseconds(5)) }
        for _ in 0..<100 where model.nextAdjacent?.state.isLoaded != true {
            try await Task.sleep(for: .milliseconds(5))
        }
        let session = model.readerSession
        let host = NSHostingView(rootView: RootView(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 440),
                              styleMask: [.titled], backing: .buffered, defer: false)
        host.sizingOptions = []
        window.contentView = host
        window.alphaValue = 0
        window.orderBack(nil)
        defer { model.close(); window.orderOut(nil); window.contentView = nil }
        host.layoutSubtreeIfNeeded()

        let viewport = try XCTUnwrap(model.readerViewport)
        let initialStartY = viewport.contentView.bounds.minY
        // Prev transition sits above Chapter 1 page 0, so initial scroll starts below y = 0.
        XCTAssertGreaterThan(initialStartY, 0)
        let totalHeight = try XCTUnwrap(viewport.documentView).frame.height
        model.zoom = 1.25
        host.layoutSubtreeIfNeeded()

        // Scroll smoothly down past Chapter 1 and its transition card into Chapter 2.
        let zoomedHeight = try XCTUnwrap(viewport.documentView).frame.height
        XCTAssertGreaterThan(zoomedHeight, totalHeight)
        viewport.contentView.scroll(to: CGPoint(x: 0, y: zoomedHeight - viewport.contentView.bounds.height - 600))
        viewport.reflectScrolledClipView(viewport.contentView)
        host.layoutSubtreeIfNeeded()

        XCTAssertEqual(model.active, second)
        XCTAssertEqual(model.readerSession, session)
        XCTAssertTrue(model.readerViewport === viewport)
        XCTAssertEqual(model.zoom, 1.25)
        XCTAssertTrue(model.library.chapters.first { $0.id == first }?.completed == true)
        XCTAssertEqual(model.prevAdjacent?.state.chapter?.id, first)

        // Scroll back up into Chapter 1 seamlessly.
        viewport.contentView.scroll(to: CGPoint(x: 0, y: 200))
        viewport.reflectScrolledClipView(viewport.contentView)
        host.layoutSubtreeIfNeeded()

        XCTAssertEqual(model.active, first)
        XCTAssertEqual(model.readerSession, session)
        XCTAssertTrue(model.readerViewport === viewport)
        XCTAssertEqual(model.nextAdjacent?.state.chapter?.id, second)

        // Turning off alwaysShowTransition removes the transition card between adjacent loaded chapters.
        let heightWithTransition = try XCTUnwrap(viewport.documentView).frame.height
        model.readerSettings.alwaysShowTransition = false
        host.layoutSubtreeIfNeeded()
        let heightWithoutTransition = try XCTUnwrap(viewport.documentView).frame.height
        XCTAssertLessThan(heightWithoutTransition, heightWithTransition)
    }

    @MainActor
    func testLongStripPreloadsPreviousChapterWhenScrollingUpWithoutJump() async throws {
        _ = NSApplication.shared
        let home = try ScratchFolder()
        let first = home.url.appendingPathComponent("Chapter 1", isDirectory: true)
        let second = home.url.appendingPathComponent("Chapter 2", isDirectory: true)
        try makePages(in: first)
        try makePages(in: second)
        let model = LibraryModel(home: home.url)
        model.library.add(try Documents.discover(home.url))
        model.library.preferences.layout = .strip
        model.open(second, at: 0)
        while model.loading { try await Task.sleep(for: .milliseconds(5)) }
        // Previous chapter starts unloaded (Wait), just like Android Mihon.
        XCTAssertEqual(model.prevAdjacent?.state, .wait)

        let host = NSHostingView(rootView: RootView(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 440),
                              styleMask: [.titled], backing: .buffered, defer: false)
        host.sizingOptions = []
        window.contentView = host
        window.alphaValue = 0
        window.orderBack(nil)
        defer { model.close(); window.orderOut(nil); window.contentView = nil }
        host.layoutSubtreeIfNeeded()

        let viewport = try XCTUnwrap(model.readerViewport)
        let startY = viewport.contentView.bounds.minY
        let heightBefore = try XCTUnwrap(viewport.documentView).frame.height
        XCTAssertGreaterThan(startY, 0)
        // Scroll up slightly to reveal the Previous chapter transition card.
        viewport.contentView.scroll(to: CGPoint(x: 0, y: startY - 120))
        viewport.reflectScrolledClipView(viewport.contentView)
        for _ in 0..<100 where model.prevAdjacent?.state.isLoaded != true {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(model.prevAdjacent?.state.isLoaded == true)
        host.layoutSubtreeIfNeeded()
        let heightAfter = try XCTUnwrap(viewport.documentView).frame.height
        let insertedHeight = heightAfter - heightBefore
        XCTAssertGreaterThan(insertedHeight, 100)
        // Scroll origin must shift by the exact inserted height so screen pixels do not jump.
        XCTAssertEqual(viewport.contentView.bounds.minY, (startY - 120) + insertedHeight, accuracy: 1)

        // Keep scrolling up into Chapter 1's last page to switch active chapter seamlessly.
        viewport.contentView.scroll(to: CGPoint(x: 0, y: insertedHeight - 300))
        viewport.reflectScrolledClipView(viewport.contentView)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(model.active, first)
        XCTAssertEqual(model.nextAdjacent?.state.chapter?.id, second)
    }

    @MainActor
    func testRescanAddsOnlyNewChapters() async throws {
        let temp = try ScratchFolder()
        let root = temp.url.appendingPathComponent("Series", isDirectory: true)
        let first = root.appendingPathComponent("Chapter 1", isDirectory: true)
        try makePages(in: first)
        let model = LibraryModel(home: temp.url)
        model.library.add(try Documents.discover(root))
        model.edit(first) { $0.favorite = true }
        try makePages(in: root.appendingPathComponent("Chapter 2", isDirectory: true))
        model.add([root], refresh: true)
        for _ in 0..<100 where model.importing {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(model.library.chapters.count, 2)
        XCTAssertEqual(model.library.chapters.first?.favorite, true)
        XCTAssertNil(model.active)
        XCTAssertNotNil(model.library.lastCheck)
    }

    @MainActor
    func testRecentShelfAndSidebarCounts() throws {
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        let items = (1...4).map { number in
            var chapter = Chapter(url: home.url.appendingPathComponent("Chapter-\(number).cbz"),
                                  series: number < 3 ? "Series" : "")
            chapter.opened = Date(timeIntervalSince1970: Double(number))
            chapter.completed = number == 4
            chapter.favorite = number % 2 == 0
            chapter.bookmarks = [0, 1]
            chapter.count = 8
            return chapter
        }
        model.library.add(items)
        XCTAssertEqual(model.recentSeries.map(\.id), [items[2].id, items[1].id])
        XCTAssertEqual(model.badge(for: .bookmarks), 8)
        XCTAssertEqual(model.badge(for: .favorites), 2)
        model.edit(items[1].id) { $0.completed = true }
        XCTAssertEqual(model.recentSeries.last?.id, items[0].id)
    }

    @MainActor
    func testSidebarSelectionAndReaderButtons() async throws {
        _ = NSApplication.shared
        let temp = try ScratchFolder()
        let first = temp.url.appendingPathComponent("Series/Chapter 1", isDirectory: true)
        try makePages(in: first)
        let model = LibraryModel(home: temp.url)
        model.library.add(try Documents.discover(temp.url.appendingPathComponent("Series", isDirectory: true)))
        model.edit(first) {
            $0.categories.insert("Action")
            $0.opened = Date()
            $0.favorite = true
        }

        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1000, height: 700),
                              styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: RootView(model: model))
        host.sizingOptions = []
        window.contentView = host
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        defer { model.close(); window.orderOut(nil); window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))

        func findOutline(_ view: NSView) -> NSOutlineView? {
            if let outline = view as? NSOutlineView { return outline }
            for subview in view.subviews { if let found = findOutline(subview) { return found } }
            return nil
        }

        func findFocusRings(_ view: NSView) -> [NSView] {
            var rings = [NSView]()
            if String(describing: type(of: view)).contains("FocusRingView") { rings.append(view) }
            for subview in view.subviews { rings += findFocusRings(subview) }
            return rings
        }

        func click(_ point: NSPoint) async throws {
            let now = ProcessInfo.processInfo.systemUptime
            let down = try XCTUnwrap(NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: now,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            ))
            let up = try XCTUnwrap(NSEvent.mouseEvent(
                with: .leftMouseUp, location: point, modifierFlags: [], timestamp: now + 0.02,
                windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0
            ))
            NSApp.postEvent(up, atStart: false)
            window.sendEvent(down)
            if let leftover = NSApp.nextEvent(matching: .leftMouseUp, until: Date().addingTimeInterval(0.01),
                                              inMode: .default, dequeue: true) {
                window.sendEvent(leftover)
            }
            try await Task.sleep(for: .milliseconds(120))
        }

        let outline = try XCTUnwrap(findOutline(host))
        XCTAssertEqual(outline.selectedRow, 1)
        var selectableRows = [Int]()
        for row in 0..<outline.numberOfRows {
            let item = outline.item(atRow: row) as Any
            let isGroup = outline.delegate?.outlineView?(outline, isGroupItem: item) ?? false
            let canSelect = outline.delegate?.outlineView?(outline, shouldSelectItem: item) ?? true
            if !isGroup {
                XCTAssertTrue(canSelect, "Sidebar row \(row) should be selectable")
                selectableRows.append(row)
            }
        }
        var visited = [Shelf]()
        for row in selectableRows.reversed() {
            outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            try await Task.sleep(for: .milliseconds(50))
            visited.append(model.shelf)
        }
        XCTAssertTrue(visited.contains(.library))
        XCTAssertTrue(visited.contains(.updates))
        XCTAssertTrue(visited.contains(.history))
        XCTAssertTrue(visited.contains(.favorites))
        XCTAssertTrue(visited.contains(.category("Action")))
        XCTAssertTrue(visited.contains(.extensions))
        XCTAssertTrue(visited.contains(.more))

        model.open(first)
        try await Task.sleep(for: .milliseconds(300))
        let footerRings = findFocusRings(host)
            .map { $0.convert($0.bounds, to: nil) }
            .filter { $0.midY < 80 }
            .sorted { $0.minX < $1.minX }
        XCTAssertGreaterThanOrEqual(footerRings.count, 9)
        XCTAssertGreaterThanOrEqual(footerRings[1].width, 28)
        XCTAssertGreaterThanOrEqual(footerRings[1].height, 30)
        try await click(NSPoint(x: footerRings[1].midX, y: footerRings[1].midY + 10))
        XCTAssertEqual(model.page, 1)
        try await click(NSPoint(x: footerRings[8].midX, y: footerRings[8].midY - 10))
        XCTAssertTrue(model.immersive)
    }

    @MainActor
    func testLibraryGroupsChaptersInListViewAndOpensLocalSeriesPage() async throws {
        _ = NSApplication.shared
        let temp = try ScratchFolder()
        let seriesA = temp.url.appendingPathComponent("Nano Machine", isDirectory: true)
        let seriesB = temp.url.appendingPathComponent("Overgeared", isDirectory: true)
        for index in 1...3 {
            try makePages(in: seriesA.appendingPathComponent("Chapter \(index)", isDirectory: true))
            try makePages(in: seriesB.appendingPathComponent("Chapter \(349 + index)", isDirectory: true))
        }

        let model = LibraryModel(home: temp.url)
        model.library.add(try Documents.discover(seriesA))
        model.library.add(try Documents.discover(seriesB))
        for chapter in model.library.chapters {
            model.edit(chapter.id) { item in
                if item.series == "Overgeared" || item.title != "Chapter 3" {
                    item.completed = true
                    item.opened = Date(timeIntervalSince1970: 100)
                } else {
                    item.page = 1
                    item.opened = Date(timeIntervalSince1970: 200)
                }
            }
        }

        let previousListStyle = UserDefaults.standard.bool(forKey: "listStyle")
        UserDefaults.standard.set(true, forKey: "listStyle")
        defer { UserDefaults.standard.set(previousListStyle, forKey: "listStyle") }

        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1000, height: 700),
                              styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: RootView(model: model))
        host.sizingOptions = []
        window.contentView = host
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        defer { model.close(); window.orderOut(nil); window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))

        func findFocusRings(_ view: NSView) -> [NSView] {
            var rings = [NSView]()
            if String(describing: type(of: view)).contains("FocusRingView") { rings.append(view) }
            for subview in view.subviews { rings += findFocusRings(subview) }
            return rings
        }

        func click(_ point: NSPoint) async throws {
            let now = ProcessInfo.processInfo.systemUptime
            let down = try XCTUnwrap(NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: now,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            ))
            let up = try XCTUnwrap(NSEvent.mouseEvent(
                with: .leftMouseUp, location: point, modifierFlags: [], timestamp: now + 0.02,
                windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0
            ))
            NSApp.postEvent(up, atStart: false)
            window.sendEvent(down)
            if let leftover = NSApp.nextEvent(matching: .leftMouseUp, until: Date().addingTimeInterval(0.01),
                                              inMode: .default, dequeue: true) {
                window.sendEvent(leftover)
            }
            try await Task.sleep(for: .milliseconds(150))
        }

        // Only 2 grouped manga rows (Nano Machine and Overgeared), not 6 chapter rows.
        let allFrames: [NSRect] = findFocusRings(host).map { $0.convert($0.bounds, to: nil) }
        let mangaRows = allFrames
            .filter { $0.width > 400 && $0.height >= 50 && $0.height <= 90 }
            .sorted { $0.midY > $1.midY }
        XCTAssertEqual(mangaRows.count, 2)

        // Clicking Nano Machine opens its Android-style LocalSeriesView chapter page.
        try await click(NSPoint(x: mangaRows[0].midX, y: mangaRows[0].midY))
        XCTAssertEqual(model.selectedSeries?.lastPathComponent, "Nano Machine")

        try await Task.sleep(for: .milliseconds(200))
        let seriesRings = findFocusRings(host).map { $0.convert($0.bounds, to: nil) }
        // Floating Resume FAB sits at bottom-right of LocalSeriesView.
        let fab = try XCTUnwrap(seriesRings.first { $0.minX > 800 && $0.minY < 60 && $0.width >= 70 })
        try await click(NSPoint(x: fab.midX, y: fab.midY))
        XCTAssertEqual(model.current?.title, "Chapter 3")
    }
}
