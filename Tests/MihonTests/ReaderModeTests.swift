import SwiftUI
import XCTest
@testable import Mihon

private final class NaturalScrollEvent: NSEvent {
    var movement = CGPoint.zero
    override var timestamp: TimeInterval { ProcessInfo.processInfo.systemUptime }
    override var cgEvent: CGEvent? {
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                wheel1: Int32(movement.y), wheel2: Int32(movement.x), wheel3: 0)
    }
    override var scrollingDeltaX: CGFloat { movement.x }
    override var scrollingDeltaY: CGFloat { movement.y }
    override var phase: NSEvent.Phase { .began }
    override var momentumPhase: NSEvent.Phase { [] }
    override var hasPreciseScrollingDeltas: Bool { true }
    override var isDirectionInvertedFromDevice: Bool { true }
}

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
    func testChapterTransitionSkipsMatchingTitlesAndCalculatesGaps() throws {
        let home = try ScratchFolder()
        let model = LibraryModel(home: home.url)
        var chapters = (1...3).map { Chapter(url: home.url.appendingPathComponent("\($0).cbz")) }
        chapters[1].title = chapters[0].title
        model.library.chapters = chapters
        model.active = chapters[0].id
        model.document = Document(pages: [Page.placeholder(chapters[0].url)])
        XCTAssertTrue(model.readerSettings.alwaysShowTransition)
        model.readerSettings.skipDuplicates = true
        model.turn(1)
        XCTAssertEqual(model.viewerTransition, .next)
        XCTAssertEqual(model.chapterTransition(for: .next)?.to?.id, chapters[2].id)
        XCTAssertEqual(model.active, chapters[0].id)
        model.readerSettings.skipDuplicates = false
        model.syncAdjacentChapters()
        XCTAssertEqual(model.chapterTransition(for: .next)?.to?.id, chapters[1].id)
        model.close()
        XCTAssertNil(model.viewerTransition)

        XCTAssertEqual(ChapterTransition.chapterGap(higher: 2, lower: 1), 0)
        XCTAssertEqual(ChapterTransition.chapterGap(higher: 2.5, lower: 1.5), 0)
        XCTAssertEqual(ChapterTransition.chapterGap(higher: 4, lower: 1), 2)
        XCTAssertEqual(ChapterTransition.chapterGap(higher: 1, lower: 4), 0)
        XCTAssertEqual(ChapterTransition.chapterGap(higher: nil, lower: 1), 0)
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
    func testReaderInvertsBothAxesForPagesAndPanning() async throws {
        _ = NSApplication.shared
        let home = try ScratchFolder()
        defer { withExtendedLifetime(home) {} }
        let model = LibraryModel(home: home.url)
        let chapter = Chapter(url: home.url)
        let page = Page(file: home.url, size: CGSize(width: 600, height: 800))
        let book = Document(pages: Array(repeating: page, count: 6))
        model.library.chapters = [chapter]
        model.active = chapter.id
        model.document = book
        model.readerSettings.animate = false
        let size = CGSize(width: 600, height: 400)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let viewport = ReaderScrollView(model: model, chapterID: chapter.id, document: book)
        model.readerViewport = viewport
        window.contentView = viewport
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.orderOut(nil); window.contentView = nil }

        func show(_ mode: ReadingMode, zoom: Double = 1) {
            model.readerLayout.mode = mode
            let info = model.chapterInfo(for: chapter)
            let snapshot = ReaderSnapshot(
                currentID: chapter.id,
                currentBook: book,
                prevChapter: nil,
                nextChapter: nil,
                prevTransition: .prev(from: info, to: nil, state: .wait),
                nextTransition: .next(from: info, to: nil, state: .wait),
                viewerTransition: model.viewerTransition,
                turnDirection: model.lastTurnDirection,
                size: size,
                layout: model.readerLayout,
                settings: model.readerSettings,
                gap: 0,
                zoom: zoom,
                visible: model.visible,
                secondHalf: false
            )
            viewport.update(snapshot: snapshot)
            viewport.layoutSubtreeIfNeeded()
        }

        func scroll(x: Int32 = 0, y: Int32 = 0, units: CGScrollEventUnit = .pixel,
                    phase: CGScrollPhase = .began) throws {
            let source = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 2,
                                               wheel1: y, wheel2: x, wheel3: 0))
            source.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            source.timestamp = DispatchTime.now().uptimeNanoseconds
            let input = try XCTUnwrap(NSEvent(cgEvent: source))
            XCTAssertFalse(input.isDirectionInvertedFromDevice)
            viewport.scrollWheel(with: input)
            XCTAssertEqual(input.scrollingDeltaX, CGFloat(x))
            XCTAssertEqual(input.scrollingDeltaY, CGFloat(y))
        }

        show(.vertical)
        try scroll(y: 20)
        XCTAssertEqual(model.page, 0)
        try scroll(y: 20, phase: .changed)
        XCTAssertEqual(model.page, 1)
        try scroll(y: 60, phase: .changed)
        XCTAssertEqual(model.page, 1)
        try scroll(y: -60)
        XCTAssertEqual(model.page, 0)
        try scroll(y: 3, units: .line)
        XCTAssertEqual(model.page, 1)
        try scroll(y: -3, units: .line)
        XCTAssertEqual(model.page, 0)
        show(.leftToRight)
        try scroll(x: 45)
        XCTAssertEqual(model.page, 1)
        try scroll(x: -45)
        XCTAssertEqual(model.page, 0)
        show(.rightToLeft)
        try scroll(x: -45)
        XCTAssertEqual(model.page, 1)
        try scroll(x: 45)
        XCTAssertEqual(model.page, 0)
        try scroll(y: 45)
        XCTAssertEqual(model.page, 1)
        try scroll(y: -45)
        XCTAssertEqual(model.page, 0)

        let natural = NaturalScrollEvent()
        show(.vertical)
        natural.movement = CGPoint(x: 0, y: -60)
        viewport.scrollWheel(with: natural)
        XCTAssertEqual(model.page, 1)
        natural.movement = CGPoint(x: 0, y: 60)
        viewport.scrollWheel(with: natural)
        XCTAssertEqual(model.page, 0)
        show(.leftToRight)
        natural.movement = CGPoint(x: -60, y: 0)
        viewport.scrollWheel(with: natural)
        XCTAssertEqual(model.page, 1)
        natural.movement = CGPoint(x: 60, y: 0)
        viewport.scrollWheel(with: natural)
        XCTAssertEqual(model.page, 0)

        func pan(x: Int32 = 0, y: Int32 = 0, to target: CGPoint) async throws {
            try scroll(x: x, y: y)
            try scroll(x: x, y: y, phase: .changed)
            for _ in 0..<100 where viewport.contentView.bounds.origin != target {
                try await Task.sleep(for: .milliseconds(5))
            }
            XCTAssertEqual(viewport.contentView.bounds.origin, target)
        }

        for mode in [ReadingMode.strip, .gapped] {
            show(mode)
            let originY = viewport.contentView.bounds.minY
            try await pan(y: 70, to: CGPoint(x: 0, y: originY + 140))
            try await pan(y: -70, to: CGPoint(x: 0, y: originY))
        }
        show(.leftToRight, zoom: 3)
        try await pan(x: 60, to: CGPoint(x: 120, y: 0))
        try await pan(x: -60, to: .zero)
        XCTAssertEqual(model.page, 0)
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
        let host = NSHostingView(rootView: ReaderCanvas(model: model, item: chapter, document: book, size: size))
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
        try wheel(3)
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
        let transitionHeight = ChapterTransition.prev(from: model.chapterInfo(for: chapter), to: nil, state: .wait).estimatedStripHeight
        XCTAssertEqual(viewport.contentView.bounds.minY, transitionHeight + 1680, accuracy: 1)
        model.advance(1)
        XCTAssertEqual(viewport.contentView.bounds.minY, transitionHeight + 2055, accuracy: 1)
        XCTAssertEqual(model.page, 2)
        model.readerLayout.mode = .gapped
        model.readerSettings.stripGap = 20
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(viewport.contentView.bounds.minY, transitionHeight + 1720, accuracy: 1)
        model.readerSettings.sidePadding = 10
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(viewport.contentView.bounds.minY, transitionHeight + 1384, accuracy: 1)
        model.go(0)
        XCTAssertEqual(viewport.contentView.bounds.minY, transitionHeight, accuracy: 1)
        model.readerSettings.strip.wide = .split
        model.readerSettings.disableZoomOut = true
        model.magnify(0.5)
        XCTAssertEqual(model.zoom, 1)
        host.layoutSubtreeIfNeeded()
        model.go(2)
        XCTAssertEqual(viewport.contentView.bounds.minY, transitionHeight + 960 + 2 * 768 + 3 * 20, accuracy: 1)
        model.incognito = true
        viewport.contentView.scroll(to: CGPoint(x: 0, y: transitionHeight + 4500))
        viewport.reflectScrolledClipView(viewport.contentView)
        XCTAssertEqual(model.page, 3)
        XCTAssertEqual(model.library.chapters.first?.page, 2)
        XCTAssertLessThan(try XCTUnwrap(viewport.documentView).subviews.count, book.pages.count)
    }

    @MainActor
    func testInteractiveSwipeCommitCancelAndAllTransitionAnimations() async throws {
        _ = NSApplication.shared
        let home = try ScratchFolder()
        defer { withExtendedLifetime(home) {} }
        let model = LibraryModel(home: home.url)
        let chapter = Chapter(url: home.url)
        let page = Page(file: home.url, size: CGSize(width: 600, height: 800))
        let book = Document(pages: Array(repeating: page, count: 4))
        model.library.chapters = [chapter]
        model.active = chapter.id
        model.document = book
        model.readerLayout.mode = .leftToRight
        model.readerSettings.animate = true
        model.readerSettings.transitionAnimation = .basic

        XCTAssertEqual(model.pagerSlide(offset: 0), .spread(chapterID: chapter.id, pages: [0], secondHalf: false))
        XCTAssertEqual(model.pagerSlide(offset: 1), .spread(chapterID: chapter.id, pages: [1], secondHalf: false))
        XCTAssertEqual(model.pagerSlide(offset: -1), .transition(.prev, fromID: chapter.id, toID: nil))

        let size = CGSize(width: 600, height: 400)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let viewport = ReaderScrollView(model: model, chapterID: chapter.id, document: book)
        model.readerViewport = viewport
        window.contentView = viewport
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.orderOut(nil); window.contentView = nil }

        let info = model.chapterInfo(for: chapter)
        viewport.update(snapshot: ReaderSnapshot(
            currentID: chapter.id, currentBook: book, prevChapter: nil, nextChapter: nil,
            prevTransition: .prev(from: info, to: nil, state: .wait),
            nextTransition: .next(from: info, to: nil, state: .wait),
            viewerTransition: nil, turnDirection: 1, size: size, layout: model.readerLayout,
            settings: model.readerSettings, gap: 0, zoom: 1, visible: [0], secondHalf: false
        ))
        viewport.layoutSubtreeIfNeeded()

        // Small swipe cancelled -> springs back and stays on page 0.
        viewport.updateInteractiveTurn(direction: 1, progress: 0.08)
        XCTAssertTrue(viewport.isInteractiveTransitionActive)
        viewport.endInteractiveTurn(velocity: 0, cancelled: false)
        for _ in 0..<50 where viewport.isInteractiveTransitionActive {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(model.page, 0)

        // Larger swipe committed -> advances to page 1.
        viewport.updateInteractiveTurn(direction: 1, progress: 0.35)
        viewport.endInteractiveTurn(velocity: 200, cancelled: false)
        for _ in 0..<50 where model.page != 1 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(model.page, 1)

        // Verify all 13 Android transition animations compute valid finite layer transforms.
        let outLayer = CALayer()
        let inLayer = CALayer()
        let bgLayer = CALayer()
        for anim in PageTransitionAnimation.allCases {
            for mode in [ReadingMode.leftToRight, .rightToLeft, .vertical] {
                var layout = SeriesLayout(Preferences())
                layout.mode = mode
                for progress in [CGFloat(0), 0.25, 0.5, 0.75, 1.0] {
                    PageTransitionMath.apply(
                        animation: anim, outgoing: outLayer, incoming: inLayer, backdrop: bgLayer,
                        background: .black, size: size, progress: progress, forward: true, layout: layout
                    )
                    XCTAssertTrue(outLayer.opacity.isFinite && inLayer.opacity.isFinite)
                    XCTAssertTrue(outLayer.position.x.isFinite && inLayer.position.x.isFinite)
                }
            }
        }
    }
}
