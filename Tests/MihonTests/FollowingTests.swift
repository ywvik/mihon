import SwiftUI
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
        OnlineChapter(id: number, index: number, name: String(number), pageCount: 1, scanlator: nil, url: "/\(number)",
                      chapterNumber: Double(number))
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
        XCTAssertTrue(model.inSidebar(.updates))
        XCTAssertEqual(model.badge(for: .updates), 0)
        XCTAssertTrue(model.pendingUpdates.isEmpty)
        model.updateSeries(manga, chapters: [chapter(2), chapter(1)])
        model.updateSeries(manga, chapters: [chapter(1), chapter(2)])
        XCTAssertEqual(model.badge(for: .updates), 1)
        XCTAssertEqual(model.pendingUpdates.map(\.chapter.url), ["/2"])
        model.save()
        let restored = LibraryModel(home: home.url)
        restored.shelf = .category("Adventure")
        restored.query = "next"
        XCTAssertTrue(restored.selectionHasContent)
        XCTAssertEqual(restored.matchingSeries.first?.pending, ["/2"])
        restored.updateSeries(manga, chapters: [chapter(1)])
        XCTAssertEqual(restored.badge(for: .updates), 0)
        XCTAssertTrue(restored.pendingUpdates.isEmpty)
    }

    @MainActor
    func testLibraryExcludesUnfollowedOnlineHistoryAndUpdatesOnlyShowNewChapters() throws {
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        let ch1 = chapter(1)
        let ch2 = chapter(2)
        let ch3 = chapter(3)

        // Online chapter read from Browse (not added to library) belongs in History, not Library or Updates.
        var onlineRead = Chapter(url: home.url.appendingPathComponent("Online/Chapter 1"), series: manga.title)
        onlineRead.origin = manga.origin(for: ch1)
        onlineRead.onlineSeries = manga.seriesKey
        onlineRead.chapterLink = ch1.url
        onlineRead.record(page: 1, count: 10)
        // Local file imported from disk belongs in Library, never in Updates.
        let localComic = Chapter(url: home.url.appendingPathComponent("Local.cbz"))
        model.library.add([onlineRead, localComic])

        model.shelf = .library
        XCTAssertEqual(model.filtered.map(\.id), [localComic.id])
        XCTAssertFalse(model.isInLibrary(onlineRead))
        XCTAssertTrue(model.isInLibrary(localComic))

        model.shelf = .history
        XCTAssertEqual(model.history.map(\.id), [onlineRead.id])

        model.shelf = .updates
        XCTAssertTrue(model.filtered.isEmpty)
        XCTAssertTrue(model.pendingUpdates.isEmpty)
        XCTAssertEqual(model.badge(for: .updates), 0)

        // Adding the series to Library via Browse/History makes it appear in Library with 0 pending updates.
        model.extensions.title = manga
        model.extensions.chapters = [ch2, ch1]
        model.addToLibrary(from: onlineRead)
        XCTAssertTrue(model.isInLibrary(onlineRead))
        XCTAssertEqual(model.library.following.map(\.id), [manga.seriesKey])
        XCTAssertTrue(model.pendingUpdates.isEmpty)

        // When Chapter 3 releases later, ONLY Chapter 3 appears in Updates (never already-loaded Ch 1 & 2).
        model.updateSeries(manga, chapters: [ch3, ch2, ch1])
        XCTAssertEqual(model.pendingUpdates.map(\.chapter.url), [ch3.url])
        XCTAssertEqual(model.badge(for: .updates), 1)

        // Marking Chapter 3 as read clears it from Updates.
        model.library.mark([manga.origin(for: ch3)], read: true)
        XCTAssertTrue(model.pendingUpdates.isEmpty)
        XCTAssertEqual(model.badge(for: .updates), 0)
    }

    @MainActor
    func testUpdatesViewAndHistoryAddToLibraryButton() async throws {
        _ = NSApplication.shared
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        let ch1 = chapter(1)
        let ch2 = chapter(2)
        var online = Chapter(url: home.url.appendingPathComponent("Online/Chapter 1"), series: manga.title)
        online.origin = manga.origin(for: ch1)
        online.onlineSeries = manga.seriesKey
        online.chapterLink = ch1.url
        online.record(page: 0, count: 5)
        model.library.add([online])
        model.extensions.title = manga
        model.extensions.chapters = [ch1]

        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1000, height: 700),
                              styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: RootView(model: model))
        host.sizingOptions = []
        window.contentView = host
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        defer { model.close(); window.orderOut(nil); window.contentView = nil }

        func findFocusRings(_ view: NSView) -> [NSView] {
            var rings = [NSView]()
            if String(describing: type(of: view)).contains("FocusRingView") { rings.append(view) }
            for sub in view.subviews { rings += findFocusRings(sub) }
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

        // Open History in List mode and click the "Add to library" button.
        let prevList = UserDefaults.standard.bool(forKey: "listStyle")
        UserDefaults.standard.set(true, forKey: "listStyle")
        defer { UserDefaults.standard.set(prevList, forKey: "listStyle") }

        model.shelf = .history
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))

        let historyFrames: [NSRect] = findFocusRings(host).map { $0.convert($0.bounds, to: nil) }
        let addFrame = try XCTUnwrap(historyFrames.first { $0.width >= 80 && $0.width <= 150 && $0.height >= 18 && $0.height <= 32 && $0.minX > 700 })
        try await click(NSPoint(x: addFrame.midX, y: addFrame.midY))
        XCTAssertTrue(model.isInLibrary(online))

        // Switch to Updates: should show empty state initially, then show Chapter 2 after updateSeries.
        model.shelf = .updates
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(model.pendingUpdates.isEmpty)

        model.updateSeries(manga, chapters: [ch2, ch1])
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(model.pendingUpdates.map(\.chapter.url), [ch2.url])

        // Click the 28x28 download indicator in UpdatesView and verify it queues ch2.
        let updateFrames: [NSRect] = findFocusRings(host).map { $0.convert($0.bounds, to: nil) }
        let dlFrame = try XCTUnwrap(updateFrames.first { $0.width == 28 && $0.height == 28 && $0.minX > 900 })
        try await click(NSPoint(x: dlFrame.midX, y: dlFrame.midY))
        XCTAssertEqual(model.library.queue?.map(\.chapter.id), [ch2.id])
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
        model.document = Document(pages: [Page.placeholder(saved[0].url)])
        model.syncAdjacentChapters()
        let online = manga.origin(for: chapter(2))
        XCTAssertEqual(model.destination(1)?.id, online)
        model.library.preferences.downloadAhead = 0
        model.turn(1)
        XCTAssertEqual(model.viewerTransition, .next)
        XCTAssertEqual(model.chapterTransition(for: .next)?.to?.id, online)
        XCTAssertEqual(model.chapterTransition(for: .next)?.gap, 0)
        XCTAssertNil(model.library.queue)
        model.downloadedOnly = true
        model.syncAdjacentChapters()
        XCTAssertEqual(model.destination(1)?.id, saved[1].id)
        XCTAssertEqual(model.chapterTransition(for: .next)?.gap, 1)
        model.downloadedOnly = false
        model.library.preferences.skipCompleted = true
        model.library.onlineRead = [online]
        XCTAssertEqual(model.destination(1)?.id, saved[1].id)
        model.active = saved[1].id
        XCTAssertNil(model.destination(1))
    }

    @MainActor
    func testReaderKeepsCurrentChapterAndFollowsSavedFiltersBothWays() throws {
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        let chapters = (1...5).reversed().map(chapter)
        let entry = FollowedSeries(manga: manga, source: "Sample", chapters: chapters)
        model.library.follow(entry)
        var current = Chapter(url: home.url)
        current.onlineSeries = entry.id
        current.origin = manga.origin(for: chapter(3))
        current.chapterLink = chapter(3).url
        current.completed = true
        model.library.add([current])
        model.active = current.id
        let first = manga.origin(for: chapter(1))
        let last = manga.origin(for: chapter(5))
        model.library.toggleChapterBookmark(first)
        model.library.toggleChapterBookmark(last)
        model.library.setOptions(ChapterOptions(bookmarked: .yes), for: entry.id)
        XCTAssertTrue(model.readerSettings.skipFiltered)
        XCTAssertEqual(model.readerChapters(for: current).map(\.id), [first, current.id, last])
        XCTAssertEqual(model.destination(-1)?.id, first)
        XCTAssertEqual(model.destination(1)?.id, last)
        model.library.toggleChapterBookmark(last)
        XCTAssertNil(model.destination(1))
        model.readerSettings.skipFiltered = false
        model.library.preferences.skipCompleted = true
        model.library.mark([manga.origin(for: chapter(2))], read: true)
        XCTAssertEqual(model.destination(-1)?.id, first)
        XCTAssertEqual(model.destination(1)?.id, manga.origin(for: chapter(4)))
        model.save()
        let restored = LibraryModel(home: home.url)
        XCTAssertFalse(restored.readerSettings.skipFiltered)
        XCTAssertEqual(restored.library.starredChapters, [first])
        XCTAssertEqual(restored.library.options(for: entry.id).bookmarked, .yes)
        model.downloadedOnly = true
        XCTAssertEqual(model.readerChapters(for: current).map(\.id), [current.id])
    }

    @MainActor
    func testReaderPrefersMatchingTranslationsAndDownloadsInReadingOrder() throws {
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        func release(_ id: Int, _ number: Double, _ group: String) -> OnlineChapter {
            OnlineChapter(id: id, index: id, name: "Release \(id)", pageCount: 4,
                          scanlator: group, url: "/\(id)", chapterNumber: number)
        }
        let selected = release(3, 1, "A")
        let preferred = release(4, 1.5, "A")
        let alternate = release(2, 1.5, "B")
        let last = release(5, 2, "B")
        let chapters = [selected, release(1, 1, "B"), last, alternate, preferred, preferred]
        let entry = FollowedSeries(manga: manga, source: "Sample", chapters: chapters)
        model.library.follow(entry)
        var current = Chapter(url: home.url)
        current.onlineSeries = entry.id
        current.origin = manga.origin(for: selected)
        current.chapterLink = selected.url
        model.library.add([current])
        model.active = current.id
        model.readerSettings.skipDuplicates = true
        model.library.setOptions(ChapterOptions(sort: .number), for: entry.id)
        let expected = [current.id, manga.origin(for: preferred), manga.origin(for: last)]
        XCTAssertEqual(model.readerChapters(for: current).map(\.id), expected)
        model.library.preferences.downloadAhead = 2
        model.library.queue = [DownloadJob(manga: manga, chapter: selected)]
        model.downloadAhead(after: current)
        XCTAssertEqual(model.library.queue?.map(\.chapter.id), [3, 4, 5])
        model.readerSettings.skipDuplicates = false
        XCTAssertEqual(model.readerChapters(for: current).count, 5)
        model.library.setOptions(ChapterOptions(group: "B", sort: .number, descending: false), for: entry.id)
        XCTAssertEqual(model.destination(1)?.id, manga.origin(for: release(1, 1, "B")))
        model.readerSettings.skipDuplicates = true
        XCTAssertEqual(model.destination(1)?.id, manga.origin(for: alternate))
        model.readerSettings.skipDuplicates = false
        model.library.setOptions(ChapterOptions(downloaded: .no, sort: .number), for: entry.id)
        model.library.queue = []
        model.downloadAhead(after: current)
        XCTAssertTrue(model.library.queue?.isEmpty == true)
        XCTAssertEqual(model.destination(1)?.id, manga.origin(for: release(1, 1, "B")))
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
