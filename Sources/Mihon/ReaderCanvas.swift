import SwiftUI

struct ReaderSnapshot {
    let currentID: URL
    let currentBook: Document
    let prevChapter: (id: URL, book: Document)?
    let nextChapter: (id: URL, book: Document)?
    let prevTransition: ChapterTransition
    let nextTransition: ChapterTransition
    let viewerTransition: TransitionKind?
    let turnDirection: Int
    let size: CGSize
    let layout: SeriesLayout
    let settings: ReaderSettings
    let gap: Int
    let zoom: Double
    let visible: [Int]
    let secondHalf: Bool
}

struct ReaderCanvas: NSViewRepresentable {
    let model: LibraryModel
    let item: Chapter
    let document: Document
    let size: CGSize

    func makeNSView(context: Context) -> ReaderScrollView {
        ReaderScrollView(model: model, chapterID: item.id, document: document)
    }

    func updateNSView(_ view: ReaderScrollView, context: Context) {
        // SwiftUI can update an outgoing canvas after opening another chapter.
        guard model.active == item.id, model.document?.revision == document.revision else { return }
        model.readerViewport = view
        let prevLoaded: (URL, Document)? = if let slot = model.prevAdjacent,
                                              case .loaded(let chapter, let book) = slot.state {
            (chapter.id, book)
        } else { nil }
        let nextLoaded: (URL, Document)? = if let slot = model.nextAdjacent,
                                              case .loaded(let chapter, let book) = slot.state {
            (chapter.id, book)
        } else { nil }
        let currentInfo = model.chapterInfo(for: item)
        let prevTransition = model.chapterTransition(for: .prev)
            ?? .prev(from: currentInfo, to: nil, state: .wait)
        let nextTransition = model.chapterTransition(for: .next)
            ?? .next(from: currentInfo, to: nil, state: .wait)
        let snapshot = ReaderSnapshot(
            currentID: item.id,
            currentBook: document,
            prevChapter: prevLoaded,
            nextChapter: nextLoaded,
            prevTransition: prevTransition,
            nextTransition: nextTransition,
            viewerTransition: model.viewerTransition,
            turnDirection: model.lastTurnDirection,
            size: size,
            layout: model.readerLayout,
            settings: model.readerSettings,
            gap: model.library.preferences.gap,
            zoom: model.zoom,
            visible: model.visible,
            secondHalf: model.secondHalf
        )
        view.update(snapshot: snapshot)
    }
}

private final class PageStack: NSView {
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    weak var reader: ReaderScrollView?
    private var singleClick: Task<Void, Never>?

    // Page buttons and context menus take priority over the reader’s tap zones.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if hit is NSButton { return hit }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.type == .rightMouseUp ||
            event?.modifierFlags.contains(.control) == true { return hit }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        singleClick?.cancel()
    }

    override func mouseUp(with event: NSEvent) {
        guard let reader else { return }
        if event.clickCount == 2 {
            reader.doubleTap()
        } else if event.clickCount == 1 {
            let position = convert(event.locationInWindow, from: nil)
            let area = reader.contentView.bounds
            let point = CGPoint(x: (position.x - area.minX) / area.width, y: (position.y - area.minY) / area.height)
            singleClick = Task { [weak reader] in
                try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
                if !Task.isCancelled { reader?.tap(point) }
            }
        }
    }
}

private enum CanvasItem: Hashable {
    case page(chapterID: URL, index: Int, part: PagePart)
    case transition(TransitionKind, fromID: URL, toID: URL?)
}

private struct CanvasItemView: View {
    enum Content {
        case page(PageView)
        case transition(ChapterTransitionView)
    }

    let content: Content

    var body: some View {
        switch content {
        case .page(let view): view
        case .transition(let view): view
        }
    }
}

private extension NSEvent {
    var readerScrollEvent: NSEvent {
        // Natural Scrolling already supplies the inverse of the device movement.
        guard !isDirectionInvertedFromDevice, let original = cgEvent, let adjusted = original.copy() else {
            return self
        }
        // Adjust the event itself so AppKit panning and page turns use the same direction.
        for field in [CGEventField.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2,
                      .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2,
                      .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2] {
            adjusted.setDoubleValueField(field, value: -original.getDoubleValueField(field))
        }
        return NSEvent(cgEvent: adjusted) ?? self
    }
}

final class ReaderScrollView: NSScrollView {
    private let model: LibraryModel
    private var currentChapterID: URL
    private var books: [URL: Document]
    private var prevTransition: ChapterTransition?
    private var nextTransition: ChapterTransition?
    private let stack = PageStack()
    private var items = [CanvasItem]()
    private var frames = [CGRect]()
    private var hosts = [CanvasItem: NSHostingView<CanvasItemView>]()
    private var cropped = [CanvasItem: CGSize]()
    private var activeStripItem: CanvasItem?
    private var lastScrollY: CGFloat = 0
    private var viewport = CGSize.zero
    private var mode = SeriesLayout(Preferences())
    private var settings = ReaderSettings()
    private var gap = 0
    private var zoom = 1.0
    private var changing = false
    private var wheelDistance: CGFloat = 0
    private var wheelTurned = false
    private var wheelPanning = false
    private var lastWheel = -Double.infinity
    private var options: PageOptions { settings.options(for: mode.layout) }

    init(model: LibraryModel, chapterID: URL, document: Document) {
        self.model = model
        currentChapterID = chapterID
        books = [chapterID: document]
        super.init(frame: .zero)
        drawsBackground = false
        automaticallyAdjustsContentInsets = false
        stack.reader = self
        stack.wantsLayer = true
        documentView = stack
    }

    required init?(coder: NSCoder) { nil }

    func update(snapshot: ReaderSnapshot) {
        guard snapshot.size.width > 1, snapshot.size.height > 1 else { return }

        var newBooks: [URL: Document] = [snapshot.currentID: snapshot.currentBook]
        if let prev = snapshot.prevChapter { newBooks[prev.id] = prev.book }
        if let next = snapshot.nextChapter { newBooks[next.id] = next.book }

        var pagesChanged = false
        for (item, host) in hosts {
            guard case .page(let chapterID, let index, _) = item else { continue }
            guard let book = newBooks[chapterID], book.pages.indices.contains(index) else {
                pagesChanged = true
                host.removeFromSuperview()
                hosts.removeValue(forKey: item)
                cropped.removeValue(forKey: item)
                continue
            }
            if case .page(let pageView) = host.rootView.content, pageView.page != book.pages[index] {
                pagesChanged = true
                host.removeFromSuperview()
                hosts.removeValue(forKey: item)
                cropped.removeValue(forKey: item)
            }
        }

        let transitionsChanged = prevTransition != snapshot.prevTransition || nextTransition != snapshot.nextTransition
        let chapterChanged = currentChapterID != snapshot.currentID
        let revisionsChanged = books.count != newBooks.count || newBooks.contains { id, book in
            books[id]?.revision != book.revision
        }
        books = newBooks
        currentChapterID = snapshot.currentID
        prevTransition = snapshot.prevTransition
        nextTransition = snapshot.nextTransition

        let newOptions = snapshot.settings.options(for: snapshot.layout.layout)
        let changedMode = mode != snapshot.layout || options.wide != newOptions.wide ||
            options.flipRotation != newOptions.flipRotation || options.invertSplit != newOptions.invertSplit
        let reset = changedMode || options.crop != newOptions.crop
        let resize = viewport != snapshot.size || self.zoom != snapshot.zoom ||
            self.gap != snapshot.gap || self.settings != snapshot.settings

        if !snapshot.layout.layout.isStrip { activeStripItem = nil }
        let nextItems = buildItems(snapshot: snapshot, options: newOptions)
        let itemsChanged = nextItems != items

        guard pagesChanged || revisionsChanged || transitionsChanged || chapterChanged || reset || resize || itemsChanged else {
            return
        }

        if options.crop != newOptions.crop {
            hosts.values.forEach { $0.removeFromSuperview() }
            hosts.removeAll()
        }

        let restart = items.isEmpty || reset || (!snapshot.layout.layout.isStrip && itemsChanged) ||
            snapshot.settings.zoomStart != self.settings.zoomStart
        let animateTurn = !changedMode && itemsChanged && !items.isEmpty && !snapshot.layout.layout.isStrip &&
            snapshot.settings.animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animateTurn {
            let transition = CATransition()
            let forward = snapshot.turnDirection > 0
            transition.type = .push
            if snapshot.layout.layout == .vertical {
                transition.subtype = forward ? .fromBottom : .fromTop
            } else {
                transition.subtype = forward == snapshot.layout.reversed ? .fromLeft : .fromRight
            }
            transition.duration = 0.21
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            stack.layer?.add(transition, forKey: "page")
        }

        let oldItems = items
        let oldFrames = frames
        mode = snapshot.layout
        self.settings = snapshot.settings
        self.gap = snapshot.gap
        self.zoom = snapshot.zoom
        viewport = snapshot.size
        items = nextItems
        arrange(restart: restart, oldItems: oldItems, oldFrames: oldFrames, refreshTransitions: transitionsChanged || resize)
    }

    private func buildItems(snapshot: ReaderSnapshot, options: PageOptions) -> [CanvasItem] {
        if snapshot.layout.layout.isStrip {
            let viewingTransition: Bool
            if case .transition = activeStripItem { viewingTransition = true } else { viewingTransition = false }
            let forceTransition = snapshot.settings.alwaysShowTransition || viewingTransition

            var list = [CanvasItem]()
            if let prev = snapshot.prevChapter {
                appendStripPanels(chapterID: prev.id, book: prev.book, options: options,
                                  reversed: snapshot.layout.reversed, to: &list)
            }
            if snapshot.prevTransition.gap > 0 || forceTransition || snapshot.prevChapter == nil {
                list.append(.transition(.prev, fromID: snapshot.prevTransition.from.id,
                                        toID: snapshot.prevTransition.to?.id))
            }
            appendStripPanels(chapterID: snapshot.currentID, book: snapshot.currentBook, options: options,
                              reversed: snapshot.layout.reversed, to: &list)
            if snapshot.nextTransition.gap > 0 || forceTransition || snapshot.nextChapter == nil {
                list.append(.transition(.next, fromID: snapshot.nextTransition.from.id,
                                        toID: snapshot.nextTransition.to?.id))
            }
            if let next = snapshot.nextChapter {
                appendStripPanels(chapterID: next.id, book: next.book, options: options,
                                  reversed: snapshot.layout.reversed, to: &list)
            }
            return list
        }

        if let kind = snapshot.viewerTransition {
            let transition = kind == .prev ? snapshot.prevTransition : snapshot.nextTransition
            return [.transition(kind, fromID: transition.from.id, toID: transition.to?.id)]
        }

        return snapshot.visible.compactMap { index -> CanvasItem? in
            guard snapshot.currentBook.pages.indices.contains(index) else { return nil }
            let parts = PagePart.parts(size: snapshot.currentBook.pages[index].size, options: options,
                                       reversed: snapshot.layout.reversed)
            return .page(chapterID: snapshot.currentID, index: index,
                         part: parts[snapshot.secondHalf ? parts.count - 1 : 0])
        }
    }

    private func appendStripPanels(chapterID: URL, book: Document, options: PageOptions, reversed: Bool,
                                   to list: inout [CanvasItem]) {
        for index in book.pages.indices {
            let parts = PagePart.parts(size: book.pages[index].size, options: options, reversed: reversed)
            for part in parts {
                list.append(.page(chapterID: chapterID, index: index, part: part))
            }
        }
    }

    private func matchingRow(for oldItem: CanvasItem, in newItems: [CanvasItem]) -> Int? {
        if let exact = newItems.firstIndex(of: oldItem) { return exact }
        if case .transition(let kind, let fromID, let toID) = oldItem, let toID {
            let swapped: TransitionKind = kind == .next ? .prev : .next
            return newItems.firstIndex(of: .transition(swapped, fromID: toID, toID: fromID))
        }
        return nil
    }

    private func anchorForStrip(oldBounds: CGRect, oldItems: [CanvasItem], oldFrames: [CGRect]) -> (oldRow: Int, newRow: Int)? {
        guard let first = oldFrames.firstIndex(where: { $0.maxY > oldBounds.minY }) else { return nil }
        if let match = matchingRow(for: oldItems[first], in: items) {
            return (first, match)
        }
        var row = first + 1
        while row < oldFrames.count && oldFrames[row].minY < oldBounds.maxY {
            if let match = matchingRow(for: oldItems[row], in: items) {
                return (row, match)
            }
            row += 1
        }
        return nil
    }

    private func transitionData(for kind: TransitionKind) -> ChapterTransition? {
        kind == .prev ? prevTransition : nextTransition
    }

    private func pageSize(for item: CanvasItem) -> CGSize {
        if options.crop, let size = cropped[item] { return size }
        guard case .page(let chapterID, let index, let part) = item,
              let book = books[chapterID], book.pages.indices.contains(index) else {
            return CGSize(width: 2, height: 3)
        }
        return part.size(book.pages[index].size)
    }

    private func arrange(restart: Bool, oldItems: [CanvasItem]? = nil, oldFrames: [CGRect]? = nil,
                         refreshTransitions: Bool = false) {
        guard !items.isEmpty else { return }
        changing = true
        defer { changing = false }

        let old = contentView.bounds
        let oldWidth = stack.frame.width
        let anchorItems = oldItems ?? items
        let anchorFrames = oldFrames ?? frames
        let stripAnchor = !restart && mode.layout.isStrip
            ? anchorForStrip(oldBounds: old, oldItems: anchorItems, oldFrames: anchorFrames)
            : nil

        let width = viewport.width
        let height = viewport.height

        if mode.layout.isStrip {
            let fraction = 1 - CGFloat(min(25, max(0, settings.sidePadding))) / 50
            let stripWidth = max(1, width * fraction * zoom)
            let contentWidth = max(width, stripWidth)
            let spacing = mode.layout == .strip ? 0 : max(1, settings.stripGap)
            var top: CGFloat = 0
            frames = items.enumerated().map { idx, item in
                switch item {
                case .page:
                    let size = pageSize(for: item)
                    let ratio = max(0.01, size.width / max(1, size.height))
                    let frame = CGRect(x: max(0, (contentWidth - stripWidth) / 2), y: top,
                                       width: stripWidth, height: stripWidth / ratio)
                    let nextIsTransition: Bool
                    if items.indices.contains(idx + 1), case .transition = items[idx + 1] {
                        nextIsTransition = true
                    } else {
                        nextIsTransition = false
                    }
                    top = frame.maxY + (nextIsTransition ? 0 : CGFloat(spacing))
                    return frame
                case .transition(let kind, _, _):
                    let transitionHeight = transitionData(for: kind)?.estimatedStripHeight ?? 420
                    let frame = CGRect(x: 0, y: top, width: contentWidth, height: transitionHeight)
                    top = frame.maxY
                    return frame
                }
            }
        } else if items.count == 1, case .transition = items[0] {
            frames = [CGRect(origin: .zero, size: viewport)]
        } else {
            let dimensions = items.map(pageSize(for:))
            let ratios = dimensions.map { $0.width / max(1, $0.height) }
            let spacing = items.count == 1 ? 0 : CGFloat(gap)
            let fitWidth = max(1, width - spacing) / ratios.reduce(0, +)
            let fit = min(height, fitWidth)
            let wide = ratios.count == 1 && ratios[0] > 1
            let pageHeight: CGFloat = switch mode.scale {
            case .fit: settings.zoomWide && wide && height > width ? height : fit
            case .width: fitWidth
            case .height, .stretch: height
            case .actual: (dimensions.map(\.height).max() ?? 1) / (window?.backingScaleFactor ?? 1)
            case .smart: (width > height) == (ratios.reduce(0, +) > 1) ? fit : max(height, fitWidth)
            }
            let scaled = max(1, pageHeight * zoom)
            let widths = ratios.map {
                mode.scale == .stretch ? max(1, width - spacing) * zoom / CGFloat(items.count) : scaled * $0
            }
            var x = max(0, (width - widths.reduce(0, +) - spacing) / 2)
            frames = widths.map { pageWidth in
                let frame = CGRect(x: x, y: max(0, (height - scaled) / 2), width: pageWidth, height: scaled)
                x = frame.maxX + spacing
                return frame
            }
        }

        guard let extent = frames.last else { return }
        let totalWidth = max(width, frames.map(\.maxX).max() ?? extent.maxX)
        stack.setFrameSize(CGSize(width: totalWidth, height: max(height, extent.maxY)))

        let excess = max(0, stack.frame.width - width)
        let start: CGFloat = switch settings.zoomStart {
        case .right: excess
        case .left: 0
        case .center: excess / 2
        case .automatic: mode.reversed ? excess : 0
        }

        let currentRow = items.firstIndex { item in
            if case .page(let chapterID, let index, _) = item {
                return chapterID == currentChapterID && index == model.page
            }
            return false
        } ?? 0

        var target = CGPoint(
            x: mode.layout.isStrip ? excess / 2 : start,
            y: mode.layout.isStrip ? frames[currentRow].minY : 0
        )

        if let (oldRow, newRow) = stripAnchor {
            let oldFrame = anchorFrames[oldRow]
            let newFrame = frames[newRow]
            if abs(oldFrame.height - newFrame.height) < 0.5 {
                target.y = newFrame.minY + (old.minY - oldFrame.minY)
            } else {
                let offset = (old.minY - oldFrame.minY) / max(1, oldFrame.height)
                target.y = newFrame.minY + offset * newFrame.height
            }
            if oldWidth > old.width, excess > 0 {
                target.x = old.midX * stack.frame.width / oldWidth - width / 2
            }
        } else if !restart && !mode.layout.isStrip, let anchor = anchorFrames.firstIndex(where: { $0.maxY > old.minY }),
                  frames.indices.contains(anchor) {
            let offset = (old.minY - anchorFrames[anchor].minY) / max(1, anchorFrames[anchor].height)
            target.y = frames[anchor].minY + offset * frames[anchor].height
            if oldWidth > old.width, excess > 0 {
                target.x = old.midX * stack.frame.width / oldWidth - width / 2
            }
        }

        position(target)
        lastScrollY = contentView.bounds.minY
        if restart && mode.layout.isStrip && items.indices.contains(currentRow) {
            activeStripItem = items[currentRow]
        }
        refreshPages(forceTransitions: refreshTransitions)
    }

    private func position(_ target: CGPoint) {
        let x = min(max(0, target.x), max(0, stack.frame.width - viewport.width))
        let y = min(max(0, target.y), max(0, stack.frame.height - viewport.height))
        contentView.scroll(to: CGPoint(x: x, y: y))
    }

    func jump(to index: Int) {
        guard mode.layout.isStrip,
              let row = items.firstIndex(where: { item in
                  if case .page(let chapterID, let pageIndex, _) = item {
                      return chapterID == currentChapterID && pageIndex == index
                  }
                  return false
              }) else { return }
        changing = true
        position(CGPoint(x: contentView.bounds.minX, y: frames[row].minY))
        lastScrollY = contentView.bounds.minY
        activeStripItem = items[row]
        changing = false
        refreshPages()
    }

    private func firstRow(endingAfter y: CGFloat) -> Int {
        var low = 0
        var high = frames.count
        while low < high {
            let middle = (low + high) / 2
            if frames[middle].maxY <= y { low = middle + 1 }
            else { high = middle }
        }
        return low
    }

    private func refreshPages(forceTransitions: Bool = false) {
        let visible = CGRect(origin: contentView.bounds.origin, size: viewport).insetBy(dx: 0, dy: -viewport.height / 2)
        let rows: Range<Int>
        if mode.layout.isStrip {
            let first = firstRow(endingAfter: visible.minY)
            var end = first
            while end < frames.count && frames[end].minY < visible.maxY { end += 1 }
            rows = first..<end
        } else {
            rows = frames.indices
        }

        let needed = Set(rows.map { items[$0] })
        for (item, host) in hosts where !needed.contains(item) {
            host.removeFromSuperview()
            hosts.removeValue(forKey: item)
        }

        for row in rows {
            let item = items[row]
            let frame = frames[row]
            switch item {
            case .page(let chapterID, let index, let part):
                if hosts[item]?.frame == frame { continue }
                guard let book = books[chapterID], book.pages.indices.contains(index) else { continue }
                let pageView = PageView(
                    model: model,
                    chapterID: chapterID,
                    page: book.pages[index],
                    index: index,
                    frame: frame.size,
                    part: part,
                    crop: options.crop
                ) { [weak self] size in
                    guard let self, self.options.crop, self.cropped[item] == nil else { return }
                    self.cropped[item] = size
                    self.arrange(restart: false)
                }
                let root = CanvasItemView(content: .page(pageView))
                if let host = hosts[item] {
                    host.rootView = root
                    host.frame = frame
                } else {
                    let host = NSHostingView(rootView: root)
                    host.sizingOptions = []
                    host.frame = frame
                    stack.addSubview(host)
                    hosts[item] = host
                }
            case .transition(let kind, _, _):
                if !forceTransitions, hosts[item]?.frame == frame { continue }
                guard let transition = transitionData(for: kind) else { continue }
                let transitionView = ChapterTransitionView(
                    transition: transition,
                    background: settings.background,
                    paddedHorizontally: mode.layout.isStrip ? 32 : 64
                ) { [weak model] in
                    model?.retryAdjacent(kind)
                }
                let root = CanvasItemView(content: .transition(transitionView))
                if let host = hosts[item] {
                    host.rootView = root
                    host.frame = frame
                } else {
                    let host = NSHostingView(rootView: root)
                    host.sizingOptions = []
                    host.frame = frame
                    stack.addSubview(host)
                    hosts[item] = host
                }
            }
        }
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        guard !changing, !frames.isEmpty, clipView.bounds.size == viewport else { return }
        refreshPages()
        guard mode.layout.isStrip, model.readerViewport === self else { return }

        let bounds = clipView.bounds
        let dy = bounds.minY - lastScrollY
        lastScrollY = bounds.minY

        if dy < 0 {
            let first = firstRow(endingAfter: bounds.minY + 0.5)
            if items.indices.contains(first),
               case .transition(.prev, _, let toID) = items[first], toID != nil {
                model.preloadAdjacent(.prev)
            }
        }

        // Matches Android WebtoonLayoutManager.findLastEndVisibleItemPosition().
        let bottom = firstRow(endingAfter: bounds.maxY + 0.5)
        let tall = frames.indices.contains(bottom) && frames[bottom].minY <= bounds.minY + 0.5
        let activeRow = tall ? bottom : max(0, bottom - 1)
        guard items.indices.contains(activeRow) else { return }
        let item = items[activeRow]
        let changedItem = activeStripItem != item
        activeStripItem = item

        switch item {
        case .page(let chapterID, let index, _):
            if chapterID == model.active {
                if model.page != index { model.recordPage(index) }
            } else if chapterID == model.nextAdjacent?.state.chapter?.id, dy >= 0 {
                model.activateAdjacentFromStrip(chapterID: chapterID, page: index)
            } else if chapterID == model.prevAdjacent?.state.chapter?.id, dy <= 0 {
                model.activateAdjacentFromStrip(chapterID: chapterID, page: index)
            }
        case .transition(let kind, _, _):
            if changedItem {
                model.onTransitionViewed(kind)
            }
        }
    }

    func tap(_ point: CGPoint) {
        let delta = options.zones.turn(at: point, layout: mode, invert: options.inversion)
        if delta == 0 { model.immersive.toggle() }
        else { model.advance(delta) }
    }

    func doubleTap() {
        guard !mode.layout.isStrip || settings.doubleTap else { return }
        model.zoom = model.zoom == 1 ? 1.7 : 1
    }

    func pan(_ delta: Int) -> Bool {
        guard mode.layout.isStrip || settings.pan else { return false }
        let current = contentView.bounds.origin
        let maxY = stack.frame.height - viewport.height
        let maxX = stack.frame.width - viewport.width
        var target = current
        let step = CGFloat(delta) * 0.75
        target.y = min(maxY, max(0, current.y + viewport.height * step))
        if abs(target.y - current.y) < 1, !mode.layout.isStrip {
            target.x = min(maxX, max(0, current.x + viewport.width * step * (mode.reversed ? -1 : 1)))
        }
        guard abs(target.y - current.y) >= 1 || abs(target.x - current.x) >= 1 else { return false }
        if settings.animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                contentView.animator().setBoundsOrigin(target)
            }
        } else { position(target) }
        return true
    }

    override func scrollWheel(with input: NSEvent) {
        let event = input.readerScrollEvent
        if mode.layout.isStrip {
            super.scrollWheel(with: event)
            return
        }
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        let horizontal = abs(dx) > abs(dy)
        let delta = horizontal ? -dx : -dy
        let now = event.timestamp
        let precise = event.hasPreciseScrollingDeltas
        if event.phase.contains(.began) || (event.phase.isEmpty && now - lastWheel > 0.22) {
            wheelTurned = false
            wheelPanning = false
            wheelDistance = 0
        }
        lastWheel = now
        if wheelTurned { return }
        let offset = horizontal ? contentView.bounds.minX : contentView.bounds.minY
        let limit = horizontal ? stack.frame.width - viewport.width : stack.frame.height - viewport.height
        let canPan = delta < 0 ? offset > 0.5 : offset < limit - 0.5
        if wheelPanning || canPan {
            wheelPanning = precise
            super.scrollWheel(with: event)
            return
        }
        guard delta != 0, event.momentumPhase.isEmpty else { return }
        wheelDistance += delta
        guard !precise || abs(wheelDistance) >= 35 else { return }
        wheelTurned = true
        let direction = horizontal && mode.reversed ? -1 : 1
        model.turn(wheelDistance > 0 ? direction : -direction)
    }
}
