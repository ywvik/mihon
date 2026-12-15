import SwiftUI

actor PageCache {
    static let shared = PageCache()
    // NSCache supports concurrent lookups so a prefetched page can draw on the first frame.
    nonisolated(unsafe) private let images = NSCache<NSString, CGImage>()

    init() { images.totalCostLimit = 220 * 1024 * 1024 }

    nonisolated private func key(for page: Page, limit: Int) -> NSString {
        let modified = try? page.file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return "\(page.file.path):\(modified?.timeIntervalSince1970 ?? 0):\(page.pdfIndex ?? 0):\(limit)" as NSString
    }

    nonisolated func preview(for page: Page) -> CGImage? {
        images.object(forKey: key(for: page, limit: 2560))
    }

    func image(for page: Page, limit: Int) -> CGImage? {
        guard !page.isMissing else { return nil }
        let cacheKey = key(for: page, limit: limit)
        if let cached = images.object(forKey: cacheKey) { return cached }
        guard !Task.isCancelled, let image = page.render(limit: limit) else { return nil }
        images.setObject(image, forKey: cacheKey, cost: image.bytesPerRow * image.height)
        return image
    }
}

private struct ReloadChapterButton: NSViewRepresentable {
    let model: LibraryModel
    let index: Int

    final class Button: NSButton {
        var reload: (() -> Void)?

        @objc func reloadChapter() { reload?() }
    }

    func makeNSView(context: Context) -> Button {
        let button = Button(title: "Reload Chapter", target: nil, action: #selector(Button.reloadChapter))
        button.target = button
        button.bezelStyle = .rounded
        button.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        return button
    }

    func updateNSView(_ button: Button, context: Context) {
        button.isEnabled = model.canReloadChapter
        button.reload = { [weak model, index] in model?.reloadChapter(startingAt: index) }
    }
}

struct PageView: View {
    let model: LibraryModel
    let page: Page
    let index: Int
    let frame: CGSize
    let part: PagePart
    let crop: Bool
    let measured: (CGSize) -> Void
    @Environment(\.displayScale) var displayScale
    @State private var bitmap: CGImage?
    @State private var failed = false

    private var preview: CGImage? {
        guard !page.isMissing, !crop, part == .whole else { return nil }
        return PageCache.shared.preview(for: page)
    }

    var body: some View {
        let pixels = max(frame.width, frame.height) * displayScale
        let limit = pixels <= 2560 ? 2560 : pixels <= 4096 ? 4096 : 6144
        Group {
            if let bitmap = bitmap ?? preview {
                let prefs = model.library.preferences
                let image = Image(decorative: bitmap, scale: 1).resizable().interpolation(.high)
                Group {
                    if prefs.invert == true { image.colorInvert() }
                    else { image }
                }.saturation(prefs.grayscale == true ? 0 : 1)
                    .brightness(prefs.brightness ?? 0)
                    .overlay {
                        let tint = prefs.reader.tint
                        if tint.enabled {
                            Color(red: tint.red, green: tint.green, blue: tint.blue).opacity(tint.alpha)
                                .blendMode(tint.blend.mode)
                        }
                    }
                    .compositingGroup()
            } else if failed {
                VStack(spacing: 12) {
                    Label("Page \(index + 1) unavailable", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                    if model.reloadTask != nil {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("Reloading chapter…")
                        }
                    } else {
                        ReloadChapterButton(model: model, index: index).fixedSize()
                    }
                }.padding(18).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .accessibilityElement(children: .contain).accessibilityLabel("Page \(index + 1)")
        .task(id: limit) {
            guard !page.pending else { return }
            let result = await PageCache.shared.render(page, limit: limit, part: part, crop: crop)
            if !Task.isCancelled {
                bitmap = result
                failed = result == nil
                if let result {
                    let height = part.size(page.size).height
                    measured(CGSize(width: height * CGFloat(result.width) / CGFloat(result.height), height: height))
                }
            }
        }
        .contextMenu {
            if model.readerSettings.contextActions { pageActions }
        }
    }

    @ViewBuilder private var pageActions: some View {
        Button("Use as Chapter Cover") {
            if let active = model.active { model.edit(active) { $0.coverPage = index } }
        }.disabled(bitmap == nil)
        if let bitmap {
            ShareLink(item: Image(decorative: bitmap, scale: 1),
                      preview: SharePreview("Page \(index + 1)", image: Image(decorative: bitmap, scale: 1)))
        }
        Button("Copy Page") {
            guard let bitmap else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([NSImage(cgImage: bitmap, size: .zero)])
        }
        Button("Save Page As…") {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "Page \(index + 1).png"
            panel.allowedContentTypes = [.png]
            if panel.runModal() == .OK, let url = panel.url, let bitmap {
                do { try NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:])?.write(to: url) }
                catch { NSApp.presentError(error) }
            }
        }
    }
}

private struct NextChapterCountdown: View {
    let model: LibraryModel
    let item: Chapter
    let delay: Int
    @State private var remaining = 0
    @State private var target: URL?
    @State private var message: String?
    @State private var attempt = 0

    var body: some View {
        HStack(spacing: 12) {
            if let target {
                Button { model.continueReading(to: target) } label: {
                    Label("Next chapter in \(remaining)s", systemImage: "forward.end.fill")
                        .monospacedDigit()
                }.buttonStyle(.plain).help("Open next chapter now")
                Button("Stay") { model.chapterEnd = .stay }
                    .controlSize(.small)
            } else if let message {
                Text(message).lineLimit(2)
                if item.sourceSeriesKey != nil, !model.incognito, !model.downloadedOnly,
                   model.library.preferences.downloadAhead != 0 {
                    Button { attempt += 1 } label: {
                        Label("Check again", systemImage: "arrow.clockwise")
                    }.controlSize(.small)
                }
                Button { model.chapterEnd = .stay } label: {
                    Label("Dismiss", systemImage: "xmark").labelStyle(.iconOnly)
                }.buttonStyle(.plain)
            } else {
                ProgressView().controlSize(.small)
                Text("Checking for the next chapter…")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .padding(14)
        .task(id: attempt) {
            target = nil
            message = nil
            do {
                try await model.restoreReaderSource(for: item, refresh: attempt > 0)
            } catch {
                guard !Task.isCancelled else { return }
                if model.automaticNextChapter == nil {
                    message = "Couldn’t check for new chapters"
                    return
                }
            }
            guard !Task.isCancelled else { return }
            guard let next = model.automaticNextChapter else {
                message = model.chapterEndMessage
                return
            }
            let destination = next.origin ?? next.id
            target = destination
            for seconds in (1...delay).reversed() {
                remaining = seconds
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            target = nil
            model.continueReading(to: destination)
            if model.chapterEnd == .ready { message = model.chapterEndMessage }
        }
    }
}

struct ReaderView: View {
    @Bindable var model: LibraryModel
    let item: Chapter
    let document: Document
    @State private var pageText = ""
    @State private var pinch = 1.0
    @State private var showSettings = false
    @State private var showHint = false
    @State private var flash: Color?
    @State private var turns = 0
    @State private var awake: NSObjectProtocol?
    @Environment(\.controlActiveState) private var windowState

    private var prefs: Preferences { model.library.preferences }
    private var settings: ReaderSettings { prefs.reader }
    private var verticalSlider: Bool { settings.navigatorModes.contains(model.readerLayout.mode) }
    private var pages: [Int] { model.visible }
    private var nearbyPages: [Int] {
        guard !model.readerLayout.layout.isStrip, let first = pages.min(), let last = pages.max() else { return [] }
        return [last + 1, last + 2, first - 1].filter { document.pages.indices.contains($0) }
    }

    private var pageLabel: String {
        let indices = pages.sorted().map { String($0 + 1) }.joined(separator: "–")
        return "\(indices) / \(document.pages.count)"
    }

    var body: some View {
        HStack(spacing: 0) {
            if model.showChapters && !model.immersive {
                ReaderChapters(model: model, item: item).frame(width: 260)
                Divider()
            }
            VStack(spacing: 0) {
                GeometryReader { proxy in
                    ReaderCanvas(model: model, document: document, size: proxy.size)
                        .id(item.id)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .background(settings.background.color)
                        .overlay(alignment: .topTrailing) {
                            if windowState == .key, !showSettings, !model.showPages, !model.jump,
                               model.canStartCountdown {
                                NextChapterCountdown(model: model, item: item, delay: prefs.seconds)
                            }
                        }
                        .overlay {
                            if verticalSlider && !model.immersive { verticalNavigator(proxy.size) }
                            if showHint && settings.showZones { zones }
                            if let flash { flash.allowsHitTesting(false) }
                        }
                        .overlay(alignment: .bottom) {
                            if showHint && settings.showMode {
                                Text(model.readerLayout.mode.rawValue).padding(10).background(.regularMaterial, in: Capsule())
                                    .padding(.bottom, 30).allowsHitTesting(false)
                            }
                            if settings.showNumber && model.immersive {
                                Text(pageLabel).monospacedDigit().padding(5).foregroundStyle(.white)
                                    .background(.black.opacity(0.6), in: Capsule()).padding(6).allowsHitTesting(false)
                            }
                        }
                        .simultaneousGesture(MagnifyGesture().onChanged { gesture in
                            model.magnify(gesture.magnification / pinch)
                            pinch = gesture.magnification
                        }.onEnded { _ in pinch = 1 })
                }
                if !model.immersive {
                    footer
                        .frame(maxWidth: 780)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .frame(maxWidth: .infinity)
                        .background(settings.background.color)
                }
            }
        }
        .navigationTitle(item.title)
        .navigationSubtitle([model.incognito ? "Incognito" : nil, item.series.isEmpty ? nil : item.series,
                             model.usesSeriesLayout ? "Custom Layout" : nil].compactMap { $0 }.joined(separator: " · "))
        .onReceive(Timer.publish(every: 10, on: .main, in: .common).autoconnect()) { _ in
            if NSApp.isActive && NSApp.mainWindow?.isKeyWindow == true { model.recordReadingTime(10) }
        }
        .toolbar { if !model.immersive { controls } }
        .toolbar(model.immersive ? .hidden : .visible, for: .windowToolbar)
        .sheet(isPresented: $model.showPages) {
            PageOverview(model: model, document: document, item: item)
        }
        .alert("Go to Page", isPresented: $model.jump) {
            TextField("1–\(item.count)", text: $pageText)
            Button("Go") {
                if let number = Int(pageText), (1...item.count).contains(number) { model.go(number - 1) }
                else { model.error = "Enter a page between 1 and \(item.count)." }
                pageText = ""
            }
            Button("Cancel", role: .cancel) { pageText = "" }
        }
        .sheet(isPresented: $showSettings) { ReaderSettingsSheet(model: model) }
        .alert("Change chapter?", isPresented: Binding(get: { model.proposedChapter != nil },
                                                        set: { if !$0 { model.proposedChapter = nil } }),
               presenting: model.proposedChapter) { destination in
            Button("Open Chapter") { model.openChapter(destination) }
            Button("Cancel", role: .cancel) {}
        } message: { destination in Text(destination.title) }
        .onChange(of: item.page) {
            if settings.flash { turns += 1 }
        }
        .task(id: turns) {
            flash = nil
            guard settings.flash, turns > 0, turns.isMultiple(of: max(1, settings.flashInterval)) else { return }
            let both = settings.flashColor == .both
            let duration = Duration.milliseconds(settings.flashDuration / (both ? 2 : 1))
            flash = settings.flashColor == .black ? .black : .white
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            if both {
                flash = .black
                try? await Task.sleep(for: duration)
            }
            if !Task.isCancelled { flash = nil }
        }
        .onChange(of: model.readerLayout.mode) { model.zoom = 1; model.secondHalf = false }
        .onChange(of: settings.paged.wide) { model.secondHalf = false }
        .onChange(of: model.minimumZoom) { model.zoom = max(model.minimumZoom, model.zoom) }
        .onChange(of: settings.keepAwake, initial: true) { updateAwake(settings.keepAwake) }
        .onDisappear { updateAwake(false) }
        .task(id: "\(item.id)-\(model.readerLayout.mode)") {
            showHint = settings.showMode || settings.showZones
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { showHint = false }
        }
        .task(id: nearbyPages.map { document.pages[$0] }) {
            try? await Task.sleep(for: .milliseconds(35))
            for index in nearbyPages {
                guard !Task.isCancelled else { return }
                _ = await PageCache.shared.image(for: document.pages[index], limit: 2560)
            }
        }
        .task(id: "\(model.autoplay)-\(prefs.seconds)-\(item.page)") {
            while model.autoplay && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(prefs.seconds))
                if !Task.isCancelled { model.advance(1) }
            }
        }
    }

    private func updateAwake(_ enabled: Bool) {
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = enabled ? ProcessInfo.processInfo.beginActivity(options: .idleDisplaySleepDisabled, reason: "Reading manga") : nil
    }

    private var zones: some View {
        let options = settings.options(for: model.readerLayout.layout)
        return Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(0..<3) { row in
                GridRow {
                    ForEach(0..<3) { column in
                        let point = CGPoint(x: (Double(column) + 0.5) / 3, y: (Double(row) + 0.5) / 3)
                        let action = options.zones.turn(at: point, layout: model.readerLayout, invert: options.inversion)
                        Text(action == 0 ? "Menu" : action > 0 ? "Next" : "Previous")
                            .font(.headline).frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background((action == 0 ? Color.gray : action > 0 ? .green : .orange).opacity(0.7))
                    }
                }
            }
        }.allowsHitTesting(false)
    }

    private var slider: some View {
        Slider(value: Binding(get: { Double(item.page) }, set: { model.go(Int($0.rounded())) }),
               in: 0...Double(max(1, item.count - 1)), step: 1)
            .disabled(item.count == 1)
            .environment(\.layoutDirection, !verticalSlider && model.readerLayout.reversed ? .rightToLeft : .leftToRight)
            .accessibilityLabel("Page")
    }

    private func verticalNavigator(_ size: CGSize) -> some View {
        let height = max(80, size.height * CGFloat(settings.navigatorHeight) / 100 - 80)
        return VStack(spacing: 12) {
            Button { model.chapter(-1) } label: { Image(systemName: "chevron.up.to.line") }.help("Previous chapter")
            slider.frame(width: height).rotationEffect(.degrees(90)).frame(width: 22, height: height)
            Button { model.chapter(1) } label: { Image(systemName: "chevron.down.to.line") }.help("Next chapter")
        }.buttonStyle(.plain).padding(10).background(.regularMaterial, in: Capsule()).padding(10)
            .frame(maxWidth: .infinity, alignment: settings.navigatorLeft ? .leading : .trailing)
    }

    @ToolbarContentBuilder private var controls: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { model.close() } label: { Label("Library", systemImage: "chevron.backward") }.help("Library (⌘L)")
            Button { model.showChapters.toggle() } label: { Label("Chapters", systemImage: "sidebar.left") }.help("Chapters (⌘I)")
        }
        ToolbarItem(placement: .principal) {
            Picker("Layout", selection: Binding(get: { model.readerLayout.layout }, set: { model.readerLayout.select($0) })) {
                ForEach(Layout.allCases) { layout in
                    Image(systemName: layout.icon).tag(layout).help(layout.title).accessibilityLabel(layout.title)
                }
            }.labelsHidden().pickerStyle(.segmented)
        }
        ToolbarItemGroup {
            Button { model.usesSeriesLayout.toggle() } label: {
                Label("Remember Layout for This Series", systemImage: model.usesSeriesLayout ? "pin.fill" : "pin")
            }.help(model.usesSeriesLayout ? "Use default layout (⇧⌘L)" : "Remember layout for this series (⇧⌘L)")
            Menu {
                ReadingModePicker(layout: $model.readerLayout)
            } label: {
                Label("Reading Mode", systemImage: model.readerLayout.layout.isHorizontal
                      ? (model.readerLayout.rtl ? "arrow.left.to.line" : "arrow.right.to.line") : "arrow.down.to.line")
            }.help(model.readerLayout.mode.rawValue)
            Button { model.reloadChapter() } label: {
                if model.reloadTask != nil {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Reload Chapter", systemImage: "arrow.clockwise")
                }
            }.disabled(!model.canReloadChapter).help("Reload chapter (⌘R)")
            Button { model.showPages = true } label: {
                Label("Page Overview", systemImage: "square.grid.2x2")
            }.help("Page overview (⌘T)")
            Button { model.bookmark(item.page) } label: {
                Label("Bookmark", systemImage: item.bookmarks.contains(item.page) ? "bookmark.fill" : "bookmark")
            }.help("Bookmark page \(item.page + 1) (⌘B)")
            Menu {
                Button("Reader Settings…") { showSettings = true }
                if model.readerLayout.layout == .double { Toggle("First Page Alone", isOn: $model.readerLayout.soloCover) }
                Picker("Background", selection: $model.readerSettings.background) {
                    ForEach(ReaderBackground.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Toggle("Incognito Reading", isOn: $model.incognito)
                DisplayFilters(model: model)
                if !model.readerLayout.layout.isStrip {
                    Picker("Scaling", selection: $model.readerLayout.scale) {
                        ForEach(Scale.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.inline)
                }
                Divider()
                Button("Hide Controls") { model.immersive = true }
                Button("Toggle Full Screen") { NSApp.keyWindow?.toggleFullScreen(nil) }
                Button("Keyboard Shortcuts") { model.showHelp = true }
            } label: { Label("Reader Options", systemImage: "ellipsis.circle") }
        }
    }

    private var footer: some View {
        let delta = model.readerLayout.reversed ? -1 : 1
        return HStack(spacing: 13) {
            Menu {
                ReadingModePicker(layout: $model.readerLayout)
            } label: { Image(systemName: model.readerLayout.layout.icon) }
                .menuStyle(.borderlessButton).fixedSize().help("Reading mode")
            if !verticalSlider {
                Button { model.chapter(-delta) } label: { Image(systemName: "backward.end") }.help("Change chapter")
            }
            Button { model.advance(-delta) } label: { Image(systemName: "chevron.left") }.help(delta < 0 ? "Next" : "Previous")
            if !verticalSlider { slider }
            Button { model.advance(delta) } label: { Image(systemName: "chevron.right") }.help(delta < 0 ? "Previous" : "Next")
            if !verticalSlider {
                Button { model.chapter(delta) } label: { Image(systemName: "forward.end") }.help("Change chapter")
            }
            Button(pageLabel) { model.jump = true }.monospacedDigit().fixedSize().help("Go to page (⌘G)")
                .contentTransition(.numericText())
            Divider().frame(height: 16)
            Button { model.autoplay.toggle() } label: { Image(systemName: model.autoplay ? "pause" : "play") }
                .help("Auto turn every \(prefs.seconds) seconds")
            Menu {
                Button("Zoom In") { model.magnify(1.2) }
                Button("Zoom Out") { model.magnify(1 / 1.2) }
                Button("Reset Zoom") { model.zoom = 1 }
                Divider()
                ForEach([0.5, 0.75, 1, 1.25, 1.5, 2, 3], id: \.self) { level in
                    Button(level.formatted(.percent)) { model.zoom = level }.disabled(level < model.minimumZoom)
                }
            } label: {
                Text(model.zoom.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
            }.menuStyle(.borderlessButton).fixedSize().help("Zoom")
            Button { showSettings = true } label: { Image(systemName: "gearshape") }.help("Reader settings")
            Button { model.immersive = true } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }.help("Hide controls (⇧⌘H)")
        }.buttonStyle(.plain)
            .foregroundStyle(settings.background == .white ? Color.black : Color.white)
            .padding(.horizontal, 18).frame(height: 39)
            .modifier(ReaderBar())
            .environment(\.colorScheme, settings.background == .white ? .light : .dark)
    }
}

private struct ReaderBar: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: .capsule)
        } else {
            content.background(.regularMaterial, in: Capsule())
        }
        #else
        content.background(.regularMaterial, in: Capsule())
        #endif
    }
}
