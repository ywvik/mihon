import SwiftUI
import XCTest
@testable import Mihon

final class ExtensionTests: XCTestCase {
    func testContentFiltersHandleInstalledSourcesAndUnknownLabels() {
        var filter: ContentFilter = [.safe, .filterInstalled]
        XCTAssertTrue(filter.allows("SAFE"))
        XCTAssertFalse(filter.allows("MIXED"))
        XCTAssertFalse(filter.allows("NSFW", installed: true))
        XCTAssertFalse(filter.allows("UNKNOWN"))
        filter.insert(.mixed)
        XCTAssertTrue(filter.allows("MIXED"))
        XCTAssertFalse(filter.allows("NSFW"))
        filter.remove(.filterInstalled)
        XCTAssertTrue(filter.allows("NSFW", installed: true))
        XCTAssertFalse(filter.allows("NSFW"))
        filter = [.adult, .filterInstalled]
        XCTAssertTrue(filter.allows("NSFW"))
        XCTAssertFalse(filter.allows("SAFE", installed: true))
    }

    @MainActor
    func testGlobalSearchKeepsMatchesWhenAnotherSourceFails() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureInventory.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let sources = try await api.inventory(refresh: false).sources.nodes
        var matches = [SourceMatches]()
        await api.search("River", sources: sources) { matches.append($0) }
        XCTAssertEqual(matches.count, 2)
        XCTAssertEqual(matches.flatMap(\.titles).map(\.title), ["Example"])
        XCTAssertEqual(matches.filter { $0.failure != nil }.map(\.id), ["2"])
    }

    func testResolveBackupFallsBackToPopularAndRejectsDifferentLinks() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureInventory.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let sources = try await api.inventory().sources.nodes
        let french = try XCTUnwrap(sources.last)
        let imported = OnlineManga(id: -1, title: "Example", author: nil, description: nil, sourceId: "2", url: "/two")
        let match = try await api.resolve(imported, in: french)
        XCTAssertEqual(match.id, 2)
        let different = OnlineManga(id: -1, title: "Example", author: nil, description: nil, sourceId: "2", url: "/three")
        do {
            _ = try await api.resolve(different, in: french)
            XCTFail("Resolved a different title with the same name")
        } catch { XCTAssertTrue(error.localizedDescription.contains("No exact match")) }
    }

    func testBrowseTabsKeepStoresInTheExtensionsMenu() {
        XCTAssertEqual(ExtensionCenter.Section.tabs, [.sources, .extensions, .migrate])
    }

    @MainActor
    func testStoreCardsRenderAfterReturningFromBrowse() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureInventory.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let folder = try ScratchFolder()
        defer { withExtendedLifetime(folder) {} }
        _ = NSApplication.shared
        let model = LibraryModel(home: folder.url)
        let center = model.extensions
        try await center.reload(api)
        model.openExtensions()
        let host = NSHostingView(rootView: RootView(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 912, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        host.sizingOptions = []
        window.contentView = host
        // AppKit routes mouse events only to ordered windows.
        window.alphaValue = 0
        window.orderBack(nil)
        defer {
            window.orderOut(nil)
            window.contentView = nil
        }

        func click(_ x: CGFloat, _ y: CGFloat) async throws {
            host.layoutSubtreeIfNeeded()
            let location = NSPoint(x: x, y: host.bounds.height - y)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                ))
                NSApp.sendEvent(event)
                await Task.yield()
            }
        }

        center.manageStores()
        try await click(430, 119)
        XCTAssertEqual(center.selectedStore?.name, "First")
        try await click(120, 122)
        XCTAssertEqual(center.section, .stores)
        window.setContentSize(NSSize(width: 760, height: 510))
        try await click(85, 170)
        XCTAssertEqual(center.selectedStore?.name, "Second")
        try await click(223, 78)
        XCTAssertEqual(center.section, .sources)
        try await click(653, 78)
        XCTAssertEqual(center.section, .migrate)
        try await click(425, 78)
        XCTAssertEqual(center.section, .extensions)
        XCTAssertNil(center.selectedStore)
    }

    @MainActor
    func testBrowsingOneStoreDoesNotIncludeOtherRepositories() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureInventory.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let folder = try ScratchFolder()
        let center = ExtensionCenter(home: folder.url)
        try await center.reload(api)
        let first = try XCTUnwrap(center.stores.first)
        center.showExtensions(from: first)
        XCTAssertEqual(center.section, .extensions)
        XCTAssertEqual(center.catalog.map(\.id), ["example.first"])
        center.showExtensions()
        XCTAssertEqual(center.catalog.count, 2)
        center.showExtensions(from: first)
        center.manageStores(address: "mihon://extension-store?url=https%3A%2F%2Fexample.org%2Fone")
        XCTAssertNil(center.selectedStore)
        XCTAssertTrue(center.addingStore)
        XCTAssertTrue(center.duplicateStore(center.storeAddress))
        XCTAssertFalse(center.duplicateStore("https://example.org/three"))
        XCTAssertEqual(first.website?.absoluteString, "https://example.org")
        XCTAssertEqual(first.discord?.absoluteString, "https://discord.gg/example")
        let second = try XCTUnwrap(center.stores.last)
        XCTAssertNil(second.website)
        XCTAssertNil(second.discord)
        center.showExtensions()
        XCTAssertFalse(center.addingStore)
    }

    @MainActor
    func testInstalledPackageOwnsItsLanguagesAndRecoversAfterUnreadableResponse() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureInventory.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let folder = try ScratchFolder()
        let center = ExtensionCenter(home: folder.url)
        try await center.reload(api)
        let installed = try XCTUnwrap(center.packages.first(where: \.isInstalled))
        let other = try XCTUnwrap(center.packages.first { !$0.isInstalled })
        let languages = center.sources(for: installed)
        XCTAssertEqual(languages.map(\.lang), ["en", "fr"])
        XCTAssertTrue(center.sources(for: other).isEmpty)
        let english = try XCTUnwrap(languages.first)
        XCTAssertEqual(english.website?.host, "example.org")
        XCTAssertNil(languages.last?.website)
        try await center.loadTitles(api, source: english)
        XCTAssertTrue(center.sourceFailure?.contains("browser verification") == true)
        XCTAssertTrue(center.results.isEmpty)
        center.search = "Example"
        try await center.loadTitles(api, source: english)
        XCTAssertNil(center.sourceFailure)
        XCTAssertEqual(center.results.map(\.title), ["Example"])
    }

    func testStoreLinks() throws {
        let index = "https://example.org/store/index.min.json"
        XCTAssertEqual(try ExtensionStore.address("  \(index)\n"), index)
        XCTAssertEqual(try ExtensionStore.address("tachiyomi://add-repo?url=\(index)"), index)
        XCTAssertEqual(try ExtensionStore.address("mihon://extension-store?url=https%3A%2F%2Fexample.org%2Findex.pb"),
                       "https://example.org/index.pb")
        for invalid in ["file:///tmp/repo.json", "http://example.org", "https://user:secret@example.org",
                        "mihon://extension-store", "tachiyomi://unknown?url=\(index)"] {
            XCTAssertThrowsError(try ExtensionStore.address(invalid))
        }
    }

    @MainActor
    func testUnverifiedHelperIsNeverExtracted() async throws {
        let temp = try ScratchFolder()
        let runtime = ExtensionRuntime(home: temp.url)
        let invalid = temp.url.appendingPathComponent("unverified.tar.gz")
        try Data("truncated".utf8).write(to: invalid)
        do {
            try await runtime.unpack(invalid)
            XCTFail("Accepted a corrupted archive")
        } catch { XCTAssertTrue(error.localizedDescription.contains("checksum")) }
        XCTAssertFalse(runtime.installed)
    }

    func testStableChapterIdentityAndPath() throws {
        let manga = OnlineManga(id: 1, title: "../../series/", author: nil, description: nil, sourceId: "5", url: "/one")
        let chapter = OnlineChapter(id: 1, index: 5, name: "../chapter", pageCount: 2, scanlator: nil, url: "/a")
        let second = OnlineChapter(id: 99, index: 9, name: "New name", pageCount: 2, scanlator: nil, url: "/a")
        let temp = try ScratchFolder()
        let folder = manga.folder(in: temp.url, chapter: chapter)
        XCTAssertTrue(folder.standardizedFileURL.path.hasPrefix(temp.url.path + "/"))
        XCTAssertEqual(manga.origin(for: chapter), manga.origin(for: second))
        XCTAssertEqual(folder, manga.folder(in: temp.url, chapter: second))
    }

    func testPreferenceTypes() throws {
        let data = Data("""
        [{"type":"SwitchPreference","props":{"currentValue":true}},
         {"type":"ListPreference","props":{"defaultValue":"EN"}},
         {"type":"MultiSelectListPreference","props":{"currentValue":["en","ja"]}}]
        """.utf8)
        let prefs = try JSONDecoder().decode([SourcePreference].self, from: data)
        XCTAssertEqual(prefs.map(\.props.value), ["true", "EN", "[\"en\",\"ja\"]"])
    }

    func testExtensionLogosUseTheHelperAndRejectInvalidPackageNames() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixturePages.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let bytes = try await api.icon("example.first")
        XCTAssertNotNil(NSImage(data: bytes))
        for invalid in ["", "..", "../source/list", "https://example.org/icon"] {
            do {
                _ = try await api.icon(invalid)
                XCTFail("Accepted an invalid package identifier")
            } catch is ReadingError {}
        }
    }

    @MainActor
    func testReadDisplaysResumePageBeforeDownloadFinishes() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixturePages.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        let manga = OnlineManga(id: 2, title: "Series", author: nil, description: nil, sourceId: "3", url: "/series")
        let chapter = OnlineChapter(id: 1, index: 2, name: "One", pageCount: 8, scanlator: nil, url: "/one")
        model.library.importedPages = [manga.origin(for: chapter): 4]
        let saved = try await model.extensions.save(chapter, title: manga, api: api, in: model, open: true) { _ in
            guard model.document?.pages.contains(where: \.pending) == true else { return }
            XCTAssertEqual(model.visible, [4])
            XCTAssertNotNil(model.document?.pages[4].render(limit: 32))
            XCTAssertEqual(model.document?.pages.count, 8)
            model.bookmark(4)
            model.close()
        }
        XCTAssertNil(model.active)
        XCTAssertNil(model.stream)
        XCTAssertNil(saved.missingPages)
        XCTAssertEqual(saved.bookmarks, [4])
        XCTAssertEqual(saved.page, 4)
        XCTAssertEqual(try Documents.load(saved.url).pages.count, 8)
    }

    @MainActor
    func testInterruptedReadPreservesSlotsAndDoesNotMarkTheLastPageRead() throws {
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        let folder = home.url.appendingPathComponent("Chapter", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var chapter = Chapter(url: folder)
        chapter.count = 4
        chapter.onlineSeries = "test"
        let stream = ChapterStream(chapter)
        model.stream = stream
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 20, bitsPerSample: 8,
                                     samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0)
        let file = folder.appendingPathComponent("000003.png")
        try XCTUnwrap(image?.representation(using: .png, properties: [:])).write(to: file)
        stream.receive(try XCTUnwrap(Page.image(file)), at: 2, in: model)
        XCTAssertNil(model.active)
        stream.receive(Page.placeholder(stream.book.pages[0].file), at: 0, in: model)
        XCTAssertEqual(model.active, chapter.id)
        XCTAssertEqual(model.document?.pairs.groups, [[0, 1], [2], [3]])
        model.go(3)
        stream.finish(in: model)
        XCTAssertEqual(model.current?.missingPages, 3)
        XCTAssertEqual(model.current?.completed, false)
        XCTAssertFalse(stream.book.pages.contains(where: \.pending))
        let reopened = try Documents.load(folder, expectedPages: 4)
        XCTAssertEqual(reopened.pages.map(\.isMissing), [true, true, false, true])
        XCTAssertEqual(reopened.pages[2].file.standardizedFileURL, file.standardizedFileURL)
        XCTAssertEqual(reopened.pages.map(\.size), stream.book.pages.map(\.size))
    }

    func testLegacyDownloadFindsItsCoverBySourceAndKeepsItOffline() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixturePages.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let home = try ScratchFolder()
        let title = OnlineManga(id: 9, title: "Series", author: nil, description: nil, sourceId: "5", url: "/one")
        let chapter = OnlineChapter(id: 1, index: 1, name: "First", pageCount: 4, scanlator: nil, url: "/first")
        var item = Chapter(url: title.folder(in: home.url, chapter: chapter), series: title.title)
        XCTAssertNil(item.sourceSeriesKey)
        item.origin = title.origin(for: chapter)
        let key = try XCTUnwrap(item.sourceSeriesKey)
        XCTAssertNil(item.onlineSeries)
        XCTAssertEqual(key, title.seriesKey)
        let match = try await api.storedManga(title: item.series, key: key)
        XCTAssertEqual(match?.id, 9)
        let store = SeriesCovers(home: home.url)
        let cover = await store.image(key: key, title: item.series, manga: nil, api: api, keep: true)
        XCTAssertNotNil(cover)
        let offline = await SeriesCovers(home: home.url).stored(key)
        XCTAssertEqual(offline?.width, 20)
        let unknown = try await api.storedManga(title: item.series, key: String(repeating: "0", count: 64))
        XCTAssertNil(unknown)
        let invalid = await store.stored("../../unknown")
        XCTAssertNil(invalid)
    }

    func testLongStripCoverSelectsArtworkOutsideTheBlankCenter() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 70, height: 800, bitsPerComponent: 8,
                                             bytesPerRow: 70, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 70, height: 800))
        context.setFillColor(gray: 0, alpha: 1)
        for x in stride(from: 0, to: 70, by: 10) {
            context.fill(CGRect(x: x, y: 690, width: 5, height: 100))
        }
        let image = try XCTUnwrap(context.makeImage())
        let cover = image.coverPanel()
        XCTAssertEqual(cover.width, 70)
        XCTAssertEqual(cover.height, 100)
        let sample = try XCTUnwrap(CGContext(data: nil, width: 70, height: 100, bitsPerComponent: 8,
                                             bytesPerRow: 70, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        sample.draw(cover, in: CGRect(x: 0, y: 0, width: 70, height: 100))
        let pixels = try XCTUnwrap(sample.data?.assumingMemoryBound(to: UInt8.self))
        XCTAssertLessThan(pixels[50 * 70 + 2], 30)
        XCTAssertGreaterThan(pixels[50 * 70 + 7], 225)
    }

    func testFollowedCoversSurviveRestartAndStaySeparateFromBrowseResults() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixturePages.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let home = try ScratchFolder()
        let store = SeriesCovers(home: home.url)
        let title = OnlineManga(id: 1, title: "One", author: nil, description: nil, sourceId: "5", url: "/one")
        let other = OnlineManga(id: 1, title: "One", author: nil, description: nil, sourceId: "6", url: "/one")
        let preview = await store.image(for: title, api: api, keep: false)
        XCTAssertNotNil(preview)
        let fresh = SeriesCovers(home: home.url)
        let privateCopy = await fresh.image(for: title, api: nil, keep: false)
        XCTAssertNil(privateCopy)
        _ = await store.image(for: title, api: nil, keep: true)
        let offline = await fresh.image(for: title, api: nil, keep: true)
        XCTAssertEqual(offline?.width, 20)
        XCTAssertEqual(offline?.height, 30)
        let unrelated = await fresh.image(for: other, api: nil, keep: false)
        XCTAssertNil(unrelated)
        await fresh.remove(title)
        let removed = await fresh.image(for: title, api: nil, keep: false)
        XCTAssertNil(removed)
    }

    @MainActor
    func testOlderDownloadRecoversItsNextChapterAndRemembersTheSource() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixturePages.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        try await model.extensions.reload(api)
        let manga = OnlineManga(id: 2, title: "Series", author: nil, description: nil, sourceId: "3", url: "/series")
        let chapters = try await api.chapters(manga.id, onlineFetch: false)
        let first = try XCTUnwrap(chapters.last)
        let latest = try XCTUnwrap(chapters.first)
        let folder = manga.folder(in: model.extensions.downloads, chapter: first)
        var item = Chapter(url: folder, series: manga.title)
        item.origin = manga.origin(for: first)
        item.count = 2
        item.page = 1
        item.completed = true
        model.library.add([item])
        model.active = item.id
        model.document = Document(pages: [Page](repeating: Page.placeholder(folder), count: 2))
        model.downloadedOnly = true
        try await model.restoreReaderSource(for: item)
        XCTAssertNil(model.readerSource)
        XCTAssertNil(model.chapterTransition(for: .next)?.to)
        model.downloadedOnly = false
        try await model.restoreReaderSource(for: item)
        XCTAssertEqual(model.chapterTransition(for: .next)?.to?.id, manga.origin(for: latest))
        let saved = try XCTUnwrap(Library.read(model.library.backup()).chapters.first)
        XCTAssertEqual(saved.onlineSeries, manga.seriesKey)
        XCTAssertEqual(saved.chapterLink, first.url)
        XCTAssertEqual(saved.page, 1)
        XCTAssertTrue(saved.completed)
        model.close()

        let lastFolder = manga.folder(in: model.extensions.downloads, chapter: latest)
        var last = Chapter(url: lastFolder, series: manga.title)
        last.origin = manga.origin(for: latest)
        model.library.add([last])
        model.active = last.id
        model.document = Document(pages: [Page.placeholder(lastFolder)])
        try await model.restoreReaderSource(for: last)
        XCTAssertNil(model.nextAdjacent)
        XCTAssertNil(model.chapterTransition(for: .next)?.to)
        model.close()
    }

    @MainActor
    func testNextChapterPreloadsWithinLastPagesAndTransitionsSeamlessly() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixturePages.self]
        let client = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let manga = OnlineManga(id: 2, title: "Series", author: nil, description: nil, sourceId: "3", url: "/series")
        let first = OnlineChapter(id: 0, index: 1, name: "Zero", pageCount: 2, scanlator: nil, url: "/zero")
        let second = OnlineChapter(id: 1, index: 2, name: "One", pageCount: 8, scanlator: nil, url: "/one")
        for action in ["stay", "advance", "skipTransition", "close"] {
            let home = try ScratchFolder()
            let model = LibraryModel(home: home.url)
            try await model.extensions.reload(client)
            model.library.follow(FollowedSeries(manga: manga, source: "Fixture", chapters: [second, first]))
            var current = Chapter(url: home.url.appendingPathComponent("Zero"), series: manga.title)
            current.count = 2
            current.onlineSeries = manga.seriesKey
            current.origin = manga.origin(for: first)
            current.chapterLink = first.url
            model.library.add([current])
            model.active = current.id
            model.document = Document(pages: [Page](repeating: Page(file: current.id, size: CGSize(width: 10, height: 20)), count: 2))
            model.syncAdjacentChapters()
            model.library.preferences.downloadAhead = 0
            model.go(1)
            XCTAssertNil(model.library.queue)
            XCTAssertTrue(model.chapterTransition(for: .next)?.manualLoad == true)
            model.library.preferences.downloadAhead = nil
            model.preloadNextIfNearEnd()
            model.preloadNextIfNearEnd()
            XCTAssertEqual(model.library.queue?.map(\.id), [manga.origin(for: second)])
            XCTAssertEqual(model.active, current.id)
            if action == "close" {
                model.close()
            } else {
                await model.downloadTask?.value
                for _ in 0..<100 where model.nextAdjacent?.state.isLoaded != true {
                    try await Task.sleep(for: .milliseconds(5))
                }
                XCTAssertTrue(model.nextAdjacent?.state.isLoaded == true)
                if action == "advance" {
                    model.advance(1)
                    XCTAssertEqual(model.viewerTransition, .next)
                    model.advance(1)
                    XCTAssertNil(model.viewerTransition)
                } else if action == "skipTransition" {
                    model.readerSettings.alwaysShowTransition = false
                    model.advance(1)
                    XCTAssertNil(model.viewerTransition)
                }
            }
            await model.downloadTask?.value
            XCTAssertNil(model.error)
            XCTAssertFalse(model.loading)
            XCTAssertEqual(model.library.chapters.count, 2)
            XCTAssertEqual(model.library.queue?.count, 0)
            if action == "advance" || action == "skipTransition" {
                XCTAssertEqual(model.current?.origin, manga.origin(for: second))
                XCTAssertEqual(model.page, 0)
                XCTAssertNotNil(model.document?.pages.first?.render(limit: 32))
                XCTAssertFalse(try XCTUnwrap(model.document).pages.contains(where: \.pending))
            } else {
                XCTAssertEqual(model.active, action == "close" ? nil : current.id)
                XCTAssertNil(model.library.chapters.last?.opened)
            }
            model.close()
        }
    }

    @MainActor
    func testPreviousOnlineChapterPreloadsOnTransitionAndOpensAtLastPage() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixturePages.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        try await model.extensions.reload(api)
        let manga = OnlineManga(id: 2, title: "Series", author: nil, description: nil, sourceId: "3", url: "/series")
        let first = OnlineChapter(id: 1, index: 2, name: "One", pageCount: 8, scanlator: nil, url: "/one")
        let second = OnlineChapter(id: 2, index: 1, name: "Two", pageCount: 2, scanlator: nil, url: "/two")
        model.library.follow(FollowedSeries(manga: manga, source: "Fixture", chapters: [second, first]))
        var current = Chapter(url: home.url)
        current.onlineSeries = manga.seriesKey
        current.origin = manga.origin(for: second)
        current.chapterLink = second.url
        model.library.add([current])
        model.active = current.id
        model.document = Document(pages: [Page](repeating: Page(file: current.id, size: CGSize(width: 10, height: 20)), count: 2))
        model.syncAdjacentChapters()
        model.autoplay = true
        XCTAssertNil(model.library.queue)
        model.turn(-1)
        XCTAssertEqual(model.viewerTransition, .prev)
        XCTAssertEqual(model.chapterTransition(for: .prev)?.to?.id, manga.origin(for: first))
        await model.downloadTask?.value
        for _ in 0..<100 where model.prevAdjacent?.state.isLoaded != true {
            try await Task.sleep(for: .milliseconds(5))
        }
        model.turn(-1)
        XCTAssertNil(model.error)
        XCTAssertFalse(model.autoplay)
        XCTAssertNil(model.viewerTransition)
        XCTAssertEqual(model.current?.origin, manga.origin(for: first))
        XCTAssertEqual(model.page, 7)
        XCTAssertEqual(model.destination(1)?.id, current.id)
        model.close()
    }

    @MainActor
    func testFailedNextChapterKeepsTheReaderOnItsCurrentPage() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixturePages.self]
        let client = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        try await model.extensions.reload(client)
        let manga = OnlineManga(id: 2, title: "Series", author: nil, description: nil, sourceId: "3", url: "/series")
        let stale = OnlineChapter(id: 8, index: 2, name: "Stale", pageCount: 8, scanlator: nil, url: "/stale")
        let job = DownloadJob(manga: manga, chapter: stale)
        var item = Chapter(url: home.url)
        item.record(page: 1, count: 2)
        model.library.add([item])
        model.active = item.id
        model.library.queue = [job]
        model.openChapter(.online(job))
        XCTAssertFalse(model.loading)
        XCTAssertNil(model.downloadTask)
        XCTAssertNotNil(model.error)
        model.error = nil
        model.library.queue = []
        model.openChapter(.online(job))
        await model.downloadTask?.value
        XCTAssertFalse(model.loading)
        XCTAssertNil(model.waitingForChapter)
        XCTAssertNotNil(model.error)
        XCTAssertNotNil(model.library.queue?.first?.failure)
        XCTAssertEqual(model.active, item.id)
        XCTAssertEqual(model.page, 1)

        let currentOnline = OnlineChapter(id: 0, index: 1, name: "Current", pageCount: 2, scanlator: nil, url: "/current")
        model.library.follow(FollowedSeries(manga: manga, source: "Fixture", chapters: [stale, currentOnline]))
        model.edit(item.id) {
            $0.onlineSeries = manga.seriesKey
            $0.chapterLink = currentOnline.url
            $0.origin = manga.origin(for: currentOnline)
        }
        model.document = Document(pages: [Page](repeating: Page(file: item.id, size: CGSize(width: 10, height: 20)), count: 2))
        model.syncAdjacentChapters()
        if case .error = model.chapterTransition(for: .next)?.state {
            // Expected error propagated from failed queue job.
        } else {
            XCTFail("Expected transition error state for failed next chapter")
        }
        model.retryAdjacent(.next)
        await model.downloadTask?.value
        if case .error = model.chapterTransition(for: .next)?.state {
            // Still errored after retrying stale chapter.
        } else {
            XCTFail("Expected transition error state after retrying stale chapter")
        }
    }

    @MainActor
    func testReloadUnfollowedChapterRepairsPagesAndKeepsPosition() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixturePages.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        try await model.extensions.reload(api)
        let manga = OnlineManga(id: 2, title: "Series", author: nil, description: nil, sourceId: "3", url: "/series")
        let chapter = try await api.chapter(manga.id, index: 2)
        let folder = manga.folder(in: model.extensions.downloads, chapter: chapter)
        let failed = try await api.download(chapter, manga: 1, folder: folder) { _ in }
        XCTAssertEqual(failed, 1)
        let existing = folder.appendingPathComponent("000001.png")
        let original = try existing.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        try FileManager.default.removeItem(at: folder.appendingPathComponent("000004.png"))
        var item = Chapter(url: folder, series: manga.title)
        item.onlineSeries = manga.seriesKey
        item.chapterLink = chapter.url
        item.origin = manga.origin(for: chapter)
        item.count = chapter.pageCount
        item.missingPages = 7
        item.bookmarks = [1, 3]
        model.library.add([item])
        model.open(item.id, at: 1)
        while model.loading { try await Task.sleep(for: .milliseconds(5)) }
        model.zoom = 0.9
        model.downloadedOnly = true
        model.reloadChapter()
        await model.reloadTask?.value
        XCTAssertEqual(model.current?.missingPages, 2)
        XCTAssertNotNil(model.error)
        XCTAssertTrue(try XCTUnwrap(model.document).pages[1].isMissing)
        model.downloadedOnly = false
        model.error = nil
        model.edit(item.id) { $0.chapterLink = "/different-release" }
        model.reloadChapter()
        await model.reloadTask?.value
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.current?.missingPages, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("000004.png").path))
        model.edit(item.id) { $0.chapterLink = chapter.url }
        model.error = nil
        model.library.queue = [DownloadJob(manga: manga, chapter: chapter, failure: "Incomplete")]
        model.reloadChapter(startingAt: 1)
        XCTAssertFalse(model.canReloadChapter)
        await model.reloadTask?.value
        XCTAssertNil(model.error)
        XCTAssertTrue(model.canReloadChapter)
        XCTAssertEqual(model.page, 1)
        XCTAssertEqual(model.zoom, 0.9)
        XCTAssertEqual(model.current?.bookmarks, [1, 3])
        XCTAssertNil(model.current?.missingPages)
        XCTAssertTrue(model.library.queue?.isEmpty == true)
        let loaded = try XCTUnwrap(model.document)
        XCTAssertEqual(loaded.pages.count, 8)
        XCTAssertFalse(loaded.pages.contains(where: \.isMissing))
        XCTAssertNotNil(loaded.pages[1].render(limit: 32))
        XCTAssertEqual(try existing.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, original)
        model.close()
    }

    func testDownloadAndRetryPreserveOrder() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixturePages.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let folder = try ScratchFolder()
        let chapter = OnlineChapter(id: 1, index: 2, name: "One", pageCount: 4, scanlator: nil, url: "/one")
        let missing = try await api.download(chapter, manga: 1, folder: folder.url) { _ in }
        XCTAssertEqual(missing, 1)
        let doc = try Documents.load(folder.url)
        XCTAssertEqual(doc.pages.count, 4)
        XCTAssertEqual(doc.pages[1].file.pathExtension, "mihon-missing")
        XCTAssertNotNil(doc.pages[0].render(limit: 32))
        let modified = try doc.pages[0].file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let retried = try await api.download(chapter, manga: 2, folder: folder.url) { _ in }
        XCTAssertEqual(retried, 0)
        let complete = try Documents.load(folder.url)
        XCTAssertEqual(complete.pages.count, 4)
        XCTAssertEqual(complete.pages[1].file.pathExtension, "png")
        XCTAssertEqual(try complete.pages[0].file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, modified)
    }
}

private final class FixturePages: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let fail = url.path == "/api/v1/manga/1/chapter/2/page/1"
        let response = HTTPURLResponse(url: url, statusCode: fail ? 500 : 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if url.path == "/api/graphql" {
            let responseBody = """
            {"data":{
                "extensionStores":{"nodes":[]},"sources":{"nodes":[]},"extensions":{"nodes":[]},
                "mangas":{"nodes":[
                    {"id":3,"sourceId":"2","title":"Series","url":"/one"},
                    {"id":9,"sourceId":"5","title":"Series","url":"/one"},
                    {"id":2,"sourceId":"3","title":"Series","url":"/series"}
                ]}
            }}
            """
            client?.urlProtocol(self, didLoad: Data(responseBody.utf8))
        } else if url.path == "/api/v1/manga/2/chapters" {
            let stored = OnlineChapter(id: 1, index: 2, name: "One", pageCount: -1, scanlator: nil, url: "/one")
            let first = OnlineChapter(id: 0, index: 1, name: "Zero", pageCount: 2, scanlator: nil, url: "/zero")
            client?.urlProtocol(self, didLoad: try! JSONEncoder().encode([stored, first]))
        } else if url.path == "/api/v1/manga/2/chapter/2" {
            let chapter = OnlineChapter(id: 1, index: 2, name: "One", pageCount: 8, scanlator: nil, url: "/one")
            client?.urlProtocol(self, didLoad: try! JSONEncoder().encode(chapter))
        } else if !fail {
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 20, pixelsHigh: 30, bitsPerSample: 8,
                                          samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                          bytesPerRow: 0, bitsPerPixel: 0)!
            client?.urlProtocol(self, didLoad: bitmap.representation(using: .png, properties: [:])!)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class FixtureInventory: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let body = """
        {"data":{
          "extensionStores":{"nodes":[
            {"name":"First","indexUrl":"https://example.org/one","signingKey":"abc",
             "contactWebsite":"https://example.org","contactDiscord":"https://discord.gg/example"},
            {"name":"Second","indexUrl":"https://example.org/two","signingKey":"def",
             "contactWebsite":"file:///private","contactDiscord":"https://user@example.org"}
          ]},
          "extensions":{"nodes":[
            {"name":"Example","pkgName":"example.first","versionName":"1","lang":"en","contentWarning":"SAFE",
             "storeIndexUrl":"https://example.org/one","isInstalled":true,"hasUpdate":false,"isObsolete":false},
            {"name":"Example","pkgName":"example.second","versionName":"1","lang":"en","contentWarning":"SAFE",
             "storeIndexUrl":"https://example.org/two","isInstalled":false,"hasUpdate":false,"isObsolete":false}
          ]},
          "sources":{"nodes":[
            {"id":"1","name":"Example","lang":"en","supportsLatest":false,"isConfigurable":true,
             "contentWarning":"SAFE","homeUrl":"https://example.org","package":{"pkgName":"example.first"}},
            {"id":"2","name":"Example","lang":"fr","supportsLatest":true,"isConfigurable":false,
             "contentWarning":"SAFE","homeUrl":"file:///tmp/example","package":{"pkgName":"example.first"}}
          ]}
        }}
        """
        let status: Int
        let data: String
        switch url.path {
        case "/api/graphql":
            status = 200
            data = body
        case "/api/v1/source/2/popular/1":
            status = 200
            data = #"{"mangaList":[{"id":2,"title":"Example","sourceId":"2","url":"/two"}],"hasNextPage":false}"#
        case "/api/v1/source/1/search":
            status = 200
            data = #"{"mangaList":[{"id":1,"title":"Example","sourceId":"1","url":"/one"}],"hasNextPage":false}"#
        default:
            status = 500
            data = "Expected start of the object '{', but had 'EOF' instead at path: $"
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(data.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
