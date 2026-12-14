import SwiftUI
import XCTest
@testable import Mihon

final class ReaderModeTests: XCTestCase {
    func testModeSwitchPreservesHorizontalPairingAndOldLibraries() throws {
        var library = Library()
        library.preferences.paper = true
        library.preferences.layout = .strip
        let previous = try Library.read(library.backup())
        XCTAssertEqual(previous.preferences.reader.background, .white)
        XCTAssertEqual(previous.preferences.defaultLayout.mode, .strip)
        var layout = SeriesLayout(Preferences())
        XCTAssertEqual(layout.mode, .rightToLeft)
        XCTAssertEqual(layout.layout, .single)
        layout.select(.double)
        layout.mode = .vertical
        XCTAssertFalse(layout.reversed)
        layout.mode = .leftToRight
        XCTAssertEqual(layout.layout, .double)
        layout.select(.single)
        layout.mode = .gapped
        layout.mode = .rightToLeft
        XCTAssertEqual(layout.layout, .single)
        library.preferences.defaultLayout = layout
        library.preferences.reader.strip.wide = .rotate
        library.preferences.reader.paged.wide = .split
        library.preferences.reader.navigatorModes = [.vertical, .gapped]
        let copy = try Library.read(library.backup())
        XCTAssertEqual(copy.preferences.defaultLayout, layout)
        XCTAssertEqual(copy.preferences.reader, library.preferences.reader)
    }

    func testTapZonesAndInversion() {
        var layout = SeriesLayout(Preferences())
        let left = CGPoint(x: 0.14, y: 0.48)
        let top = CGPoint(x: 0.49, y: 0.1)
        let right = CGPoint(x: 0.81, y: 0.46)
        let middle = CGPoint(x: 0.5, y: 0.5)
        XCTAssertEqual(TapZones.standard.turn(at: left, layout: layout, invert: .none), 1)
        XCTAssertEqual(TapZones.sides.turn(at: right, layout: layout, invert: .horizontal), 1)
        layout.mode = .vertical
        XCTAssertEqual(TapZones.standard.turn(at: top, layout: layout, invert: .none), -1)
        XCTAssertEqual(TapZones.l.turn(at: top, layout: layout, invert: .vertical), 1)
        XCTAssertEqual(TapZones.edge.turn(at: left, layout: layout, invert: .none), 1)
        XCTAssertEqual(TapZones.edge.turn(at: top, layout: layout, invert: .both), -1)
        XCTAssertEqual(TapZones.kindlish.turn(at: middle, layout: layout, invert: .none), 1)
        XCTAssertEqual(TapZones.disabled.turn(at: right, layout: layout, invert: .none), 0)
        for mode in ReadingMode.allCases {
            layout.mode = mode
            XCTAssertEqual(TapZones.standard.turn(at: middle, layout: layout, invert: .none), 0)
        }
    }

    func testCropRotateAndSplitOddWidth() throws {
        let size = CGSize(width: 101, height: 60)
        let context = try XCTUnwrap(CGContext(data: nil, width: 101, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let blank = try XCTUnwrap(context.makeImage())
        XCTAssertEqual(blank.trimmingBorders().width, 101)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 6, y: 4, width: 84, height: 48))
        let image = try XCTUnwrap(context.makeImage())
        let cropped = image.trimmingBorders()
        XCTAssertEqual(cropped.width, 84)
        XCTAssertEqual(cropped.height, 48)
        XCTAssertEqual(PagePart.left.render(image)?.width, 50)
        XCTAssertEqual(PagePart.right.render(image)?.width, 51)
        XCTAssertEqual(PagePart.clockwise.render(image)?.width, 60)
        XCTAssertEqual(PagePart.counterclockwise.render(image)?.height, 101)
        var options = PageOptions(wide: .split)
        XCTAssertEqual(PagePart.parts(size: size, options: options, reversed: true), [.right, .left])
        options.invertSplit = true
        XCTAssertEqual(PagePart.parts(size: size, options: options, reversed: true), [.left, .right])
        options.wide = .rotate
        options.flipRotation = true
        XCTAssertEqual(PagePart.parts(size: size, options: options, reversed: false), [.counterclockwise])
    }

    @MainActor
    func testChapterTransitionSkipsMatchingTitles() throws {
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        var chapters = (1...3).map { Chapter(url: home.url.appendingPathComponent("\($0).cbz")) }
        chapters[1].title = chapters[0].title
        model.library.chapters = chapters
        model.active = chapters[0].id
        model.readerSettings.transition = true
        model.readerSettings.skipDuplicates = true
        model.chapter(1, fromPage: true)
        XCTAssertEqual(model.proposedChapter?.id, chapters[2].id)
        XCTAssertEqual(model.active, chapters[0].id)
        model.readerSettings.skipDuplicates = false
        model.chapter(1, fromPage: true)
        XCTAssertEqual(model.proposedChapter?.id, chapters[1].id)
        model.close()
        XCTAssertNil(model.proposedChapter)
    }

    @MainActor
    func testOldPairDefaultChangesOnceAndPreservesCustomLayouts() throws {
        let home = try ScratchFolder()
        var library = Library()
        library.preferences.singlePageDefaultApplied = nil
        library.preferences.layout = .double
        library.seriesLayouts = ["custom": SeriesLayout(library.preferences)]
        try library.backup().write(to: home.url.appendingPathComponent("Library.json"))
        let model = LibraryModel(home: home.url)
        XCTAssertEqual(model.library.preferences.layout, .single)
        XCTAssertEqual(model.library.seriesLayouts?["custom"]?.layout, .double)
        model.library.preferences.layout = .double
        model.save()
        XCTAssertEqual(LibraryModel(home: home.url).library.preferences.layout, .double)
    }

    @MainActor
    func testPagedAndStripNavigationInWindow() async throws {
        _ = NSApplication.shared
        let home = try ScratchFolder()
        defer { withExtendedLifetime(home) {} }
        let model = LibraryModel(home: home.url)
        let url = home.url.appendingPathComponent("Series")
        let book = Document(pages: [1200, 480, 2400, 1200, 1200].map { height in
            Page(file: url, size: CGSize(width: 800, height: height))
        })
        var chapter = Chapter(url: url)
        chapter.count = book.pages.count
        model.library.chapters = [chapter]
        model.active = chapter.id
        model.document = book
        model.readerSettings.animate = false
        model.readerLayout.mode = .vertical
        model.readerSettings.paged.wide = .split
        let size = CGSize(width: 800, height: 500)
        let host = NSHostingView(rootView: ReaderCanvas(model: model, document: book, size: size))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        host.sizingOptions = []
        window.contentView = host
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.orderOut(nil); window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        let viewport = try XCTUnwrap(model.readerViewport)
        func wheel(_ delta: Int32) throws {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                              wheel1: delta, wheel2: 0, wheel3: 0))
            viewport.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)))
            host.layoutSubtreeIfNeeded()
        }
        try wheel(-3)
        XCTAssertEqual(model.page, 1)
        model.advance(1)
        XCTAssertTrue(model.secondHalf)
        XCTAssertEqual(model.page, 1)
        model.advance(1)
        XCTAssertEqual(model.page, 2)
        model.advance(-1)
        XCTAssertEqual(model.page, 1)
        XCTAssertTrue(model.secondHalf)
        model.advance(-1)
        XCTAssertFalse(model.secondHalf)
        model.go(2)
        model.readerLayout.mode = .strip
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(viewport.contentView.bounds.minY, 1680, accuracy: 1)
        model.advance(1)
        XCTAssertEqual(viewport.contentView.bounds.minY, 2055, accuracy: 1)
        XCTAssertEqual(model.page, 2)
        model.readerLayout.mode = .gapped
        model.readerSettings.stripGap = 20
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(viewport.contentView.bounds.minY, 1720, accuracy: 1)
        model.readerSettings.sidePadding = 10
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(viewport.contentView.bounds.minY, 1384, accuracy: 1)
        model.go(0)
        XCTAssertEqual(viewport.contentView.bounds.minY, 0, accuracy: 1)
        model.readerSettings.strip.wide = .split
        model.readerSettings.disableZoomOut = true
        model.magnify(0.5)
        XCTAssertEqual(model.zoom, 1)
        host.layoutSubtreeIfNeeded()
        model.go(2)
        XCTAssertEqual(viewport.contentView.bounds.minY, 960 + 2 * 768 + 3 * 20, accuracy: 1)
        model.incognito = true
        viewport.contentView.scroll(to: CGPoint(x: 0, y: 4500))
        viewport.reflectScrolledClipView(viewport.contentView)
        XCTAssertEqual(model.page, 3)
        XCTAssertEqual(model.library.chapters.first?.page, 2)
        XCTAssertLessThan(try XCTUnwrap(viewport.documentView).subviews.count, book.pages.count)
    }
}
