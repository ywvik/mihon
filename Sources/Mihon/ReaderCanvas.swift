import SwiftUI

struct ReaderCanvas: NSViewRepresentable {
    let model: LibraryModel
    let document: Document
    let size: CGSize

    func makeNSView(context: Context) -> ReaderScrollView {
        ReaderScrollView(model: model, document: document)
    }

    func updateNSView(_ view: ReaderScrollView, context: Context) {
        // SwiftUI can update the outgoing canvas after mounting the next chapter.
        guard model.document?.revision == document.revision else { return }
        model.readerViewport = view
        view.update(book: document, size: size, layout: model.readerLayout, settings: model.readerSettings,
                    gap: model.library.preferences.gap, zoom: model.zoom,
                    visible: model.visible, secondHalf: model.secondHalf)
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

private struct Panel: Hashable {
    let index: Int
    let part: PagePart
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
    private var book: Document
    private let stack = PageStack()
    private var panels = [Panel]()
    private var frames = [CGRect]()
    private var hosts = [Panel: NSHostingView<PageView>]()
    private var rendered = Set<Panel>()
    private var reachedEnd = false
    private var cropped = [Panel: CGSize]()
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

    init(model: LibraryModel, document: Document) {
        self.model = model
        book = document
        super.init(frame: .zero)
        drawsBackground = false
        automaticallyAdjustsContentInsets = false
        stack.reader = self
        stack.wantsLayer = true
        documentView = stack
    }

    required init?(coder: NSCoder) { nil }

    func update(book: Document, size: CGSize, layout: SeriesLayout, settings: ReaderSettings, gap: Int,
                zoom: Double, visible: [Int], secondHalf: Bool) {
        guard size.width > 1, size.height > 1 else { return }
        var updated = self.book.revision != book.revision
        if updated {
            let reloaded = self.book.id != book.id
            updated = reloaded || layout.layout.isStrip
            for (panel, host) in hosts where reloaded || !book.pages.indices.contains(panel.index)
                || host.rootView.page != book.pages[panel.index] {
                updated = true
                host.removeFromSuperview()
                hosts.removeValue(forKey: panel)
                rendered.remove(panel)
                cropped.removeValue(forKey: panel)
            }
            self.book = book
        }
        let newOptions = settings.options(for: layout.layout)
        let changedMode = mode != layout || options.wide != newOptions.wide ||
            options.flipRotation != newOptions.flipRotation || options.invertSplit != newOptions.invertSplit
        let reset = changedMode || options.crop != newOptions.crop
        let resize = viewport != size || self.zoom != zoom || self.gap != gap || self.settings != settings
        if !updated && layout.layout.isStrip && !reset && !resize && !panels.isEmpty { return }
        let indices = layout.layout.isStrip ? Array(book.pages.indices) : visible
        let next = indices.flatMap { index -> [Panel] in
            let parts = PagePart.parts(size: book.pages[index].size, options: newOptions, reversed: layout.reversed)
            if layout.layout.isStrip { return parts.map { Panel(index: index, part: $0) } }
            return [Panel(index: index, part: parts[secondHalf ? parts.count - 1 : 0])]
        }
        guard updated || reset || resize || next != panels else { return }
        let restart = reset || (next != panels && !updated) || settings.zoomStart != self.settings.zoomStart
        if options.crop != newOptions.crop {
            hosts.values.forEach { $0.removeFromSuperview() }
            hosts.removeAll()
            rendered.removeAll()
        }
        let pageChanged = !updated && !changedMode && next != panels && !panels.isEmpty
        if pageChanged && !next.isEmpty && !layout.layout.isStrip && settings.animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let transition = CATransition()
            let forward = next[0].index == panels[0].index ? secondHalf : next[0].index > panels[0].index
            transition.type = .push
            if layout.layout == .vertical {
                transition.subtype = forward ? .fromBottom : .fromTop
            } else {
                transition.subtype = forward == layout.reversed ? .fromLeft : .fromRight
            }
            transition.duration = 0.21
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            stack.layer?.add(transition, forKey: "page")
        }
        mode = layout
        self.settings = settings
        self.gap = gap
        self.zoom = zoom
        viewport = size
        panels = next
        arrange(restart: restart)
    }

    private func arrange(restart: Bool) {
        guard !panels.isEmpty else { return }
        changing = true
        defer { changing = false }
        let old = contentView.bounds
        let oldWidth = stack.frame.width
        let anchor = restart ? nil : frames.firstIndex { $0.maxY > old.minY }
        let offset = anchor.map { (old.minY - frames[$0].minY) / frames[$0].height } ?? 0
        let dimensions = panels.map { panel in
            if options.crop, let size = cropped[panel] { return size }
            return panel.part.size(book.pages[panel.index].size)
        }
        let ratios = dimensions.map { $0.width / $0.height }
        let width = viewport.width, height = viewport.height
        if mode.layout.isStrip {
            let fraction = 1 - CGFloat(min(25, max(0, settings.sidePadding))) / 50
            let stripWidth = max(1, width * fraction * zoom)
            let spacing = mode.layout == .strip ? 0 : max(1, settings.stripGap)
            var top: CGFloat = 0
            frames = ratios.map { ratio in
                let frame = CGRect(x: max(0, (width - stripWidth) / 2), y: top,
                                   width: stripWidth, height: stripWidth / ratio)
                top = frame.maxY + CGFloat(spacing)
                return frame
            }
        } else {
            let spacing = panels.count == 1 ? 0 : CGFloat(gap)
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
            let widths = ratios.map { mode.scale == .stretch ? max(1, width - spacing) * zoom / CGFloat(panels.count) : scaled * $0 }
            var x = max(0, (width - widths.reduce(0, +) - spacing) / 2)
            frames = widths.map { pageWidth in
                let frame = CGRect(x: x, y: max(0, (height - scaled) / 2), width: pageWidth, height: scaled)
                x = frame.maxX + spacing
                return frame
            }
        }
        guard let extent = frames.last else { return }
        stack.setFrameSize(CGSize(width: max(width, extent.maxX), height: max(height, extent.maxY)))
        let excess = max(0, stack.frame.width - width)
        let start: CGFloat = switch settings.zoomStart {
        case .right: excess
        case .left: 0
        case .center: excess / 2
        case .automatic: mode.reversed ? excess : 0
        }
        let index = panels.firstIndex { $0.index == model.page } ?? 0
        var target = CGPoint(x: mode.layout.isStrip ? excess / 2 : start, y: mode.layout.isStrip ? frames[index].minY : 0)
        if let anchor, frames.indices.contains(anchor) {
            target.y = frames[anchor].minY + offset * frames[anchor].height
            if oldWidth > old.width, excess > 0 {
                target.x = old.midX * stack.frame.width / oldWidth - width / 2
            }
        }
        position(target)
        refreshPages()
    }

    private func position(_ target: CGPoint) {
        let x = min(max(0, target.x), max(0, stack.frame.width - viewport.width))
        let y = min(max(0, target.y), max(0, stack.frame.height - viewport.height))
        contentView.scroll(to: CGPoint(x: x, y: y))
    }

    func jump(to index: Int) {
        guard mode.layout.isStrip, let row = panels.firstIndex(where: { $0.index == index }) else { return }
        changing = true
        position(CGPoint(x: contentView.bounds.minX, y: frames[row].minY))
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

    private func refreshPages() {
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
        let needed = Set(rows.map { panels[$0] })
        for (panel, host) in hosts where !needed.contains(panel) {
            host.removeFromSuperview()
            hosts.removeValue(forKey: panel)
            rendered.remove(panel)
        }
        for row in rows {
            let panel = panels[row]
            let frame = frames[row]
            if hosts[panel]?.frame == frame { continue }
            let view = PageView(model: model, page: book.pages[panel.index], index: panel.index,
                                frame: frame.size, part: panel.part, crop: options.crop) { [weak self] size in
                guard let self else { return }
                self.rendered.insert(panel)
                self.updateChapterEnd()
                guard self.options.crop, self.cropped[panel] == nil else { return }
                self.cropped[panel] = size
                self.arrange(restart: false)
            }
            if let host = hosts[panel] {
                host.rootView = view
                host.frame = frame
            } else {
                let host = NSHostingView(rootView: view)
                host.sizingOptions = []
                host.frame = frame
                stack.addSubview(host)
                hosts[panel] = host
            }
        }
        updateChapterEnd()
    }

    private var showsChapterEnd: Bool {
        let bounds = contentView.bounds
        guard bounds.maxY >= stack.frame.height - 0.5, let last = book.pages.last,
              let part = PagePart.parts(size: last.size, options: options, reversed: mode.reversed).last,
              rendered.contains(Panel(index: book.pages.count - 1, part: part)) else { return false }
        if mode.layout.isStrip { return true }
        guard panels.allSatisfy(rendered.contains) else { return false }
        return mode.reversed ? bounds.minX <= 0.5 : bounds.maxX >= stack.frame.width - 0.5
    }

    private func updateChapterEnd() {
        let finished = showsChapterEnd
        guard finished != reachedEnd else { return }
        reachedEnd = finished
        // Layout runs inside a SwiftUI view update. Publish the new position afterwards.
        Task { @MainActor [weak self] in
            guard let self, model.readerViewport === self, model.document?.id == book.id else { return }
            if !finished { model.chapterEnd = .reading }
            else if model.chapterEnd == .reading { model.chapterEnd = .ready }
        }
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        guard !changing, !frames.isEmpty, clipView.bounds.size == viewport else { return }
        refreshPages()
        guard mode.layout.isStrip else { return }
        let bounds = clipView.bounds
        // A sliver of the next page should not advance saved progress.
        let bottom = firstRow(endingAfter: bounds.maxY + 0.5)
        let tall = frames.indices.contains(bottom) && frames[bottom].minY <= bounds.minY + 0.5
        let index = panels[tall ? bottom : max(0, bottom - 1)].index
        if model.page != index, model.readerViewport === self { model.recordPage(index) }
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

    var atStripEnd: Bool {
        mode.layout.isStrip && !frames.isEmpty && contentView.bounds.maxY >= stack.frame.height - 0.5
    }

    override func scrollWheel(with input: NSEvent) {
        let event = input.readerScrollEvent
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
        if mode.layout.isStrip {
            // Only a fresh downward gesture can cross a chapter boundary.
            if wheelPanning || !atStripEnd || horizontal || delta <= 0 || !event.momentumPhase.isEmpty {
                if delta != 0 { wheelPanning = true }
                super.scrollWheel(with: event)
                return
            }
            wheelDistance += delta
            guard !precise || wheelDistance >= 35 else { return }
            wheelTurned = true
            model.advance(1)
            return
        }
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
