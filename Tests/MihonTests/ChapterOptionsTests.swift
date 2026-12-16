import SwiftUI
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

    func testOnlineMangaMetadataDecodesOptionalFields() throws {
        let minimal = Data("""
            {"id":1,"title":"Minimal","author":null,"description":null,"sourceId":"1","url":"/m"}
            """.utf8)
        let decodedMinimal = try JSONDecoder().decode(OnlineManga.self, from: minimal)
        XCTAssertNil(decodedMinimal.artist)
        XCTAssertNil(decodedMinimal.statusLabel)
        XCTAssertNil(decodedMinimal.webURL)

        let full = Data("""
            {"id":2,"title":"Full","author":"Writer","artist":"Artist","description":"Summary",
             "status":"ONGOING","genre":["Action","Fantasy"],"realUrl":"https://example.com/full",
             "sourceId":"1","url":"/full"}
            """.utf8)
        let decodedFull = try JSONDecoder().decode(OnlineManga.self, from: full)
        XCTAssertEqual(decodedFull.artist, "Artist")
        XCTAssertEqual(decodedFull.statusLabel, "Ongoing")
        XCTAssertEqual(decodedFull.statusSymbol, "clock")
        XCTAssertEqual(decodedFull.genre, ["Action", "Fantasy"])
        XCTAssertEqual(decodedFull.webURL?.absoluteString, "https://example.com/full")
    }

    @MainActor
    func testMangaChapterPageInteractions() async throws {
        _ = NSApplication.shared
        let scratch = try ScratchFolder()
        let model = LibraryModel(home: scratch.url)
        let series = OnlineManga(
            id: 42,
            title: "Test Series",
            author: "Author",
            description: "First line of a longer story summary.",
            sourceId: "101",
            url: "/series",
            artist: "Artist",
            status: "ONGOING",
            genre: ["Action", "Fantasy"],
            realUrl: "https://example.com/series"
        )
        let items = [chapter(2, number: 2), chapter(1, number: 1)]

        var followed = false
        var refreshed = false
        var webOpened = false
        var searchedTag: String?

        let root = ChapterList(
            model: model,
            manga: series,
            chapters: items,
            sourceName: "Sample Source",
            backLabel: "Sample Source",
            onBack: {},
            onRefresh: { refreshed = true },
            onOpenWeb: { webOpened = true },
            onFollow: { followed.toggle() },
            onTracking: {},
            onTagSearch: { searchedTag = $0 }
        )

        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 820, height: 680),
                              styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: root)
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
            try await Task.sleep(for: .milliseconds(120))
        }

        let rings = findFocusRings(host).map { $0.convert($0.bounds, to: nil) }
        let actionRings = rings.filter { $0.width > 150 && $0.width < 220 && $0.height > 30 && $0.height < 60 }
            .sorted { $0.minX < $1.minX }
        XCTAssertEqual(actionRings.count, 4)
        try await click(NSPoint(x: actionRings[0].midX, y: actionRings[0].midY))
        XCTAssertTrue(followed)
        try await click(NSPoint(x: actionRings[2].midX, y: actionRings[2].midY))
        XCTAssertTrue(webOpened)
        try await click(NSPoint(x: actionRings[3].midX, y: actionRings[3].midY))
        XCTAssertTrue(refreshed)

        let chip = try XCTUnwrap(rings.first { $0.width > 40 && $0.width < 100 && $0.height >= 16 && $0.height <= 26 && $0.minY > 300 && $0.minY < 500 })
        try await click(NSPoint(x: chip.midX, y: chip.midY))
        XCTAssertEqual(searchedTag, "Action")

        let downloadButton = try XCTUnwrap(rings.first { $0.width == 28 && $0.height == 28 && $0.minX > 750 })
        try await click(NSPoint(x: downloadButton.midX, y: downloadButton.midY))
        XCTAssertEqual(model.library.queue?.count, 1)

        let fab = rings.first { $0.minX > 650 && $0.minY < 60 && $0.width >= 70 && $0.height >= 30 }
        XCTAssertNotNil(fab)
    }

    func testLibraryDisplayOptionsAndCategoryManagementPersist() throws {
        var library = Library()
        library.addCategory("Reading")
        library.addCategory("Action")
        library.addCategory("Completed")
        XCTAssertEqual(library.orderedCategories, ["Reading", "Action", "Completed"])

        library.moveCategory("Completed", by: -1)
        XCTAssertEqual(library.orderedCategories, ["Reading", "Completed", "Action"])

        var local = Chapter(url: URL(fileURLWithPath: "/tmp/local-cat-test.cbz"))
        local.categories.insert("Action")
        library.chapters = [local]
        var followed = FollowedSeries(manga: manga, source: "Source", chapters: [chapter(1)])
        followed.categories.insert("Action")
        library.follow(followed)

        library.renameCategory("Action", to: "Shonen")
        XCTAssertEqual(library.orderedCategories, ["Reading", "Completed", "Shonen"])
        XCTAssertEqual(library.chapters[0].categories, ["Shonen"])
        XCTAssertEqual(library.subscriptions?[followed.id]?.categories, ["Shonen"])

        library.displayOptions.displayMode = .compactGrid
        library.displayOptions.sort = .unreadCount
        library.displayOptions.ascending = false
        library.displayOptions.unread = .yes
        library.displayOptions.showDownloadBadge = false
        XCTAssertTrue(library.displayOptions.hasFilters)

        let restored = try Library.read(library.backup())
        XCTAssertEqual(restored.orderedCategories, ["Reading", "Completed", "Shonen"])
        XCTAssertEqual(restored.displayOptions.displayMode, .compactGrid)
        XCTAssertEqual(restored.displayOptions.sort, .unreadCount)
        XCTAssertFalse(restored.displayOptions.ascending)
        XCTAssertEqual(restored.displayOptions.unread, .yes)
        XCTAssertFalse(restored.displayOptions.showDownloadBadge)

        var mutableRestored = restored
        mutableRestored.displayOptions.clearFilters()
        XCTAssertFalse(mutableRestored.displayOptions.hasFilters)
        mutableRestored.deleteCategory("Shonen")
        XCTAssertEqual(mutableRestored.orderedCategories, ["Reading", "Completed"])
        XCTAssertTrue(mutableRestored.chapters[0].categories.isEmpty)
        XCTAssertTrue(mutableRestored.subscriptions?[followed.id]?.categories.isEmpty == true)
    }

    @MainActor
    func testLibraryCategoryTabsDisplayModesAndInlineMangaOpen() async throws {
        _ = NSApplication.shared
        let scratch = try ScratchFolder()
        let model = LibraryModel(home: scratch.url)
        model.library.addCategory("Favorites")
        model.library.addCategory("Action")

        var followed = FollowedSeries(manga: manga, source: "Sample", chapters: [chapter(2, number: 2), chapter(1, number: 1)])
        followed.categories = ["Action"]
        model.library.follow(followed)

        let previousListStyle = UserDefaults.standard.bool(forKey: "listStyle")
        UserDefaults.standard.set(false, forKey: "listStyle")
        defer { UserDefaults.standard.set(previousListStyle, forKey: "listStyle") }

        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1000, height: 700),
                              styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: RootView(model: model))
        host.sizingOptions = []
        window.contentView = host
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        defer { model.close(); window.orderOut(nil); window.contentView = nil }

        // Cycle through all 4 Android display modes to verify layout stability.
        for mode in LibraryDisplayOptions.Mode.allCases {
            model.library.displayOptions.displayMode = mode
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(80))
        }
        model.library.displayOptions.displayMode = .compactGrid
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))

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
            try await Task.sleep(for: .milliseconds(150))
        }

        func ringFrames() -> [NSRect] {
            findFocusRings(host).map { $0.convert($0.bounds, to: nil) }
        }

        // Click the compact grid manga card -> opens inline inside the main window!
        let frames = ringFrames()
        let card = try XCTUnwrap(frames.first { $0.width >= 120 && $0.height >= 160 && $0.minX > 180 })
        try await click(NSPoint(x: card.midX, y: card.midY))
        XCTAssertEqual(model.selectedFollowedKey, followed.id)

        // Switch live across all three interface styles (Floating Glass, Floating Dock, Studio 3-Pane).
        model.selectedFollowedKey = nil
        model.library.displayOptions.interfaceStyle = .floatingDock
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(160))

        // Click a shelf button inside the Floating Dock (near the bottom of the window).
        let dockButtons = ringFrames()
            .filter { $0.minY < 90 && $0.height >= 24 && $0.height <= 46 }
            .sorted { $0.minX < $1.minX }
        XCTAssertGreaterThanOrEqual(dockButtons.count, 3)
        try await click(NSPoint(x: dockButtons[1].midX, y: dockButtons[1].midY))
        XCTAssertNotEqual(model.shelf, .library)

        // Switch to Studio 3-Pane and click the top icon rail button to return to Library.
        model.library.displayOptions.interfaceStyle = .studio
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(160))
        let railButtons = ringFrames()
            .filter { $0.maxX <= 56 && $0.width >= 28 && $0.height >= 28 }
            .sorted { $0.maxY > $1.maxY }
        XCTAssertGreaterThanOrEqual(railButtons.count, 3)
        try await click(NSPoint(x: railButtons[0].midX, y: railButtons[0].midY))
        XCTAssertEqual(model.shelf, .library)

        // Verify InterfaceStyle persistence and legacy decoding fallback.
        let restored = try Library.read(model.library.backup())
        XCTAssertEqual(restored.displayOptions.interfaceStyle, .studio)
        let legacyJSON = Data("{\"sort\":\"Alphabetically\",\"ascending\":true}".utf8)
        let legacyDecoded = try JSONDecoder().decode(LibraryDisplayOptions.self, from: legacyJSON)
        XCTAssertEqual(legacyDecoded.interfaceStyle, .floatingGlass)
    }

    @MainActor
    func testDownloadDeletionAutoDeleteSmartUpdatesDefaultCategoryAndDuplicateMark() async throws {
        let scratch = try ScratchFolder()
        let model = LibraryModel(home: scratch.url)
        model.library.addCategory("Ongoing")
        model.library.preferences.defaultCategory = "Ongoing"

        let ch1A = chapter(1, number: 1)
        let ch1B = chapter(2, number: 1)
        let ch2 = chapter(3, number: 2)
        model.followSeries(manga, source: "Sample", chapters: [ch2, ch1B, ch1A])
        XCTAssertEqual(model.library.subscriptions?[manga.seriesKey]?.categories, ["Ongoing"])

        // Create managed download folders for ch1A and ch2, plus a non-managed local folder.
        let dl1 = manga.folder(in: model.extensions.downloads, chapter: ch1A)
        let dl2 = manga.folder(in: model.extensions.downloads, chapter: ch2)
        let userLocal = scratch.url.appendingPathComponent("UserComic", isDirectory: true)
        for dir in [dl1, dl2, userLocal] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let img = dir.appendingPathComponent("000001.png")
            try Data(repeating: 0xAA, count: 64).write(to: img)
        }
        var saved1 = Chapter(url: dl1, series: manga.title)
        saved1.origin = manga.origin(for: ch1A)
        saved1.onlineSeries = manga.seriesKey
        saved1.chapterLink = ch1A.url
        saved1.opened = Date()
        saved1.completed = true

        var saved2 = Chapter(url: dl2, series: manga.title)
        saved2.origin = manga.origin(for: ch2)
        saved2.onlineSeries = manga.seriesKey
        saved2.chapterLink = ch2.url

        var localChapter = Chapter(url: userLocal, series: "Local")
        localChapter.origin = URL(string: "mihon-source://sample/local")

        model.library.add([saved1, saved2, localChapter])
        XCTAssertGreaterThan(LibraryModel.directoryBytes(model.extensions.downloads), 0)
        XCTAssertTrue(model.existingChapterFiles.contains(saved1.id))
        XCTAssertTrue(model.isManagedDownload(saved1))
        XCTAssertFalse(model.isManagedDownload(localChapter))

        // Delete read downloads removes only completed managed downloads and preserves history + onlineRead.
        let deletedRead = model.deleteReadDownloads()
        XCTAssertEqual(deletedRead, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dl1.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dl2.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: userLocal.path))
        XCTAssertTrue(model.library.onlineRead?.contains(manga.origin(for: ch1A)) == true)
        XCTAssertFalse(model.existingChapterFiles.contains(saved1.id))

        // Auto-delete when manually marked as read removes dl2 and un-opened Chapter record cleanly.
        model.library.preferences.removeAfterMarkedRead = true
        model.markChapters([manga.origin(for: ch2)], read: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dl2.path))
        XCTAssertNil(model.chaptersByOrigin[manga.origin(for: ch2)])

        // Mark duplicate read chapters as read marks ch1B when ch1A finishes.
        model.markDuplicateChaptersRead(for: saved1)
        XCTAssertTrue(model.library.onlineRead?.contains(manga.origin(for: ch1B)) == true)

        // Smart Update restrictions skip completed / unread / not started entries accurately.
        let completedManga = OnlineManga(id: 99, title: "Done Series", author: nil, description: nil,
                                         sourceId: "source", url: "/done", status: "COMPLETED")
        let completedEntry = FollowedSeries(manga: completedManga, source: "Sample", chapters: [ch1A])
        model.library.preferences.skipUpdateCompleted = true
        XCTAssertTrue(model.shouldSkipGlobalUpdate(completedEntry))
        model.library.preferences.skipUpdateCompleted = false
        XCTAssertFalse(model.shouldSkipGlobalUpdate(completedEntry))

        let unreadEntry = FollowedSeries(manga: completedManga, source: "Sample", chapters: [chapter(10, number: 10)])
        model.library.preferences.skipUpdateWithUnread = true
        XCTAssertTrue(model.shouldSkipGlobalUpdate(unreadEntry))
        model.library.preferences.skipUpdateWithUnread = false
        model.library.preferences.skipUpdateNotStarted = true
        XCTAssertTrue(model.shouldSkipGlobalUpdate(unreadEntry))
    }

    @MainActor
    func testCustomCoverQuickSwitcherAndStatisticsView() async throws {
        _ = NSApplication.shared
        let scratch = try ScratchFolder()
        let model = LibraryModel(home: scratch.url)
        let richManga = OnlineManga(
            id: 42, title: "Chronicles", author: "Author", description: "Story",
            sourceId: "src", url: "/chronicles", status: "ONGOING",
            genre: ["Action", "Fantasy"], realUrl: "https://example.com/chronicles"
        )
        var followed = FollowedSeries(manga: richManga, source: "Sample", chapters: [chapter(2, number: 2), chapter(1, number: 1)])
        followed.notes = "Pick up at arc 2"
        model.library.follow(followed)

        // Generate a tiny valid 4x4 PNG and set it as a custom cover.
        let pngURL = scratch.url.appendingPathComponent("cover.png")
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let pngData = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try pngData.write(to: pngURL)

        let applied = await model.seriesCovers.setCustomCover(from: pngURL, for: richManga)
        XCTAssertTrue(applied)
        XCTAssertNotNil(model.seriesCovers.cached(richManga.seriesKey))
        let coverBytes = await model.seriesCovers.diskBytes()
        XCTAssertGreaterThan(coverBytes, 0)
        await model.seriesCovers.clearCache()
        XCTAssertNil(model.seriesCovers.cached(richManga.seriesKey))

        // Verify QuickSwitcherSheet and StatisticsView render cleanly in an NSWindow.
        let switcherHost = NSHostingView(rootView: QuickSwitcherSheet(model: model))
        switcherHost.frame = NSRect(x: 0, y: 0, width: 520, height: 380)
        switcherHost.layoutSubtreeIfNeeded()

        let statsHost = NSHostingView(rootView: StatisticsView(model: model))
        statsHost.frame = NSRect(x: 0, y: 0, width: 460, height: 520)
        statsHost.layoutSubtreeIfNeeded()
    }

    func testChapterGapDetection() {
        XCTAssertNil(ChapterList.chapterGap(between: 10, and: 11))
        XCTAssertNil(ChapterList.chapterGap(between: 11, and: 10))
        XCTAssertNil(ChapterList.chapterGap(between: 10, and: 10.5))
        XCTAssertNil(ChapterList.chapterGap(between: 10.5, and: 11))
        XCTAssertEqual(ChapterList.chapterGap(between: 10, and: 12), 1)
        XCTAssertEqual(ChapterList.chapterGap(between: 15, and: 10), 4)
        XCTAssertNil(ChapterList.chapterGap(between: nil, and: 5))
    }

    @MainActor
    func testOpeningChapterShowsImmediateBlackLoadingScreenAndCancelsCleanly() async throws {
        _ = NSApplication.shared
        let scratch = try ScratchFolder()
        let model = LibraryModel(home: scratch.url)
        let folder = scratch.url.appendingPathComponent("Series/Chapter 1", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 12, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: folder.appendingPathComponent("001.png"))
        let ch = Chapter(url: folder, series: "Series")
        model.library.add([ch])

        // Opening a local chapter sets openingChapter synchronously on frame 0 before loadDocument completes.
        model.open(ch.id)
        XCTAssertEqual(model.openingChapter, OpeningChapter(title: ch.title, series: "Series", canCancelExtension: false))

        // Verify ReaderLoadingView renders cleanly.
        if let opening = model.openingChapter {
            let host = NSHostingView(rootView: ReaderLoadingView(model: model, opening: opening))
            host.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
            host.layoutSubtreeIfNeeded()
        }

        // Wait for async document load to finish and transition seamlessly into the reader.
        for _ in 0..<40 where model.document == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNotNil(model.document)
        XCTAssertNil(model.openingChapter)

        // Closing and cancelling an opening state clears openingChapter cleanly.
        model.close()
        model.openingChapter = OpeningChapter(title: "Chapter 2", series: "Series", canCancelExtension: true)
        model.cancelOpening()
        XCTAssertNil(model.openingChapter)

        // Verify DownloadList renders cleanly with queued jobs.
        model.library.queue = [DownloadJob(manga: manga, chapter: chapter(1, number: 1))]
        let dlHost = NSHostingView(rootView: DownloadList(model: model))
        dlHost.frame = NSRect(x: 0, y: 0, width: 560, height: 420)
        dlHost.layoutSubtreeIfNeeded()
    }
}
