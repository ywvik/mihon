import SwiftUI

actor PageCache {
    static let shared = PageCache()
    // NSCache supports concurrent lookups so a prefetched page can draw on the first frame.
    nonisolated(unsafe) private let images = NSCache<NSString, CGImage>()

    init() { images.totalCostLimit = 220 * 1024 * 1024 }

    nonisolated private func key(for page: Page, limit: Int, part: PagePart = .whole, crop: Bool = false) -> NSString {
        "\(page.file.path):\(page.modified):\(page.pdfIndex ?? 0):\(limit):\(part):\(crop)" as NSString
    }

    nonisolated func preview(for page: Page) -> CGImage? {
        images.object(forKey: key(for: page, limit: 2560))
    }

    nonisolated func exactCached(for page: Page, limit: Int, part: PagePart, crop: Bool) -> CGImage? {
        guard !page.isMissing else { return nil }
        return images.object(forKey: key(for: page, limit: limit, part: part, crop: crop))
    }

    nonisolated func cached(for page: Page, limit: Int, part: PagePart, crop: Bool) -> CGImage? {
        if let exact = exactCached(for: page, limit: limit, part: part, crop: crop) { return exact }
        if limit != 2560 { return exactCached(for: page, limit: 2560, part: part, crop: crop) }
        return nil
    }

    func store(_ image: CGImage, for page: Page, limit: Int, part: PagePart, crop: Bool) {
        images.setObject(image, forKey: key(for: page, limit: limit, part: part, crop: crop),
                         cost: image.bytesPerRow * image.height)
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
    let chapterID: URL
    let page: Page
    let index: Int
    let frame: CGSize
    let part: PagePart
    let crop: Bool
    let measured: (CGSize) -> Void
    @Environment(\.displayScale) var displayScale
    @State private var bitmap: CGImage?
    @State private var failed = false

    private func preview(limit: Int) -> CGImage? {
        PageCache.shared.cached(for: page, limit: limit, part: part, crop: crop)
    }

    var body: some View {
        let pixels = max(frame.width, frame.height) * displayScale
        let limit = pixels <= 2560 ? 2560 : pixels <= 4096 ? 4096 : 6144
        Group {
            if let bitmap = bitmap ?? preview(limit: limit) {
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
                }.padding(20)
                    .liquidGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
            model.edit(chapterID) { $0.coverPage = index }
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

struct ReaderView: View {
    @Bindable var model: LibraryModel
    let item: Chapter
    let document: Document
    @State private var pageText = ""
    @State private var scrubbingPage: Int?
    @State private var pinch = 1.0
    @State private var showSettings = false
    @State private var showHint = false
    @State private var flash: Color?
    @State private var turns = 0
    @State private var awake: NSObjectProtocol?

    private var prefs: Preferences { model.library.preferences }
    private var settings: ReaderSettings { prefs.reader }
    private var verticalSlider: Bool { settings.navigatorModes.contains(model.readerLayout.mode) }
    private var pages: [Int] { model.visible }
    private var nearbyPages: [Int] {
        if model.readerLayout.layout.isStrip {
            let current = item.page
            return [current + 1, current + 2, current + 3, current - 1].filter { document.pages.indices.contains($0) }
        }
        guard let first = pages.min(), let last = pages.max() else { return [] }
        return [last + 1, last + 2, last + 3, first - 1].filter { document.pages.indices.contains($0) }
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
            GeometryReader { proxy in
                ReaderCanvas(model: model, item: item, document: document, size: proxy.size)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .background(settings.background.color)
                    .overlay {
                        if verticalSlider && !model.immersive { verticalNavigator(proxy.size) }
                        if showHint && settings.showZones { zones }
                        if let flash { flash.allowsHitTesting(false) }
                    }
                    .overlay(alignment: .bottom) {
                        VStack(spacing: 10) {
                            if showHint && settings.showMode {
                                Text(model.readerLayout.mode.rawValue)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14).padding(.vertical, 8)
                                    .liquidGlass(in: Capsule(), tint: .black.opacity(0.45))
                                    .environment(\.colorScheme, .dark)
                                    .allowsHitTesting(false)
                            }
                            if settings.showNumber && model.immersive {
                                Text(pageLabel).monospacedDigit()
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .liquidGlass(in: Capsule(), tint: .black.opacity(0.45))
                                    .environment(\.colorScheme, .dark)
                                    .allowsHitTesting(false)
                            }
                            if !model.immersive {
                                if let previewPage = scrubbingPage, document.pages.indices.contains(previewPage) {
                                    scrubPreview(for: previewPage)
                                        .transition(.scale(scale: 0.94).combined(with: .opacity))
                                }
                                LiquidGlassGroup {
                                    footer
                                        .frame(maxWidth: 760)
                                }
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 14)
                        .animation(.snappy(duration: 0.18), value: scrubbingPage != nil)
                        .animation(.snappy(duration: 0.22), value: model.immersive)
                    }
                    .simultaneousGesture(MagnifyGesture().onChanged { gesture in
                        model.magnify(gesture.magnification / pinch)
                        pinch = gesture.magnification
                    }.onEnded { _ in pinch = 1 })
            }
        }
        .navigationTitle(item.title)
        .navigationSubtitle([model.incognito ? "Incognito" : nil, item.series.isEmpty ? nil : item.series]
            .compactMap { $0 }.joined(separator: " · "))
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
        .onChange(of: "\(item.id)-\(item.page)-\(model.viewerTransition.map { "\($0)" } ?? "")") {
            if settings.flash { turns += 1 }
            if model.immersive { NSCursor.setHiddenUntilMouseMoves(true) }
        }
        .onChange(of: model.immersive) {
            if model.immersive { NSCursor.setHiddenUntilMouseMoves(true) }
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
        .onChange(of: model.readerLayout.mode) { model.zoom = 1; model.secondHalf = false; model.viewerTransition = nil }
        .onChange(of: settings.paged.wide) { model.secondHalf = false }
        .onChange(of: settings.skipDuplicates) { model.syncAdjacentChapters() }
        .onChange(of: settings.skipFiltered) { model.syncAdjacentChapters() }
        .onChange(of: prefs.skipCompleted) { model.syncAdjacentChapters() }
        .onChange(of: model.downloadedOnly) { model.syncAdjacentChapters() }
        .onChange(of: model.minimumZoom) { model.zoom = max(model.minimumZoom, model.zoom) }
        .onChange(of: settings.keepAwake, initial: true) { updateAwake(settings.keepAwake) }
        .onDisappear { updateAwake(false) }
        .task(id: "\(model.readerSession)-\(model.readerLayout.mode)") {
            showHint = settings.showMode || settings.showZones
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { showHint = false }
        }
        .task(id: nearbyPages.map { document.pages[$0] }) {
            try? await Task.sleep(for: .milliseconds(25))
            let options = settings.options(for: model.readerLayout.layout)
            for index in nearbyPages {
                guard !Task.isCancelled else { return }
                let page = document.pages[index]
                let parts = PagePart.parts(size: page.size, options: options, reversed: model.readerLayout.reversed)
                for part in parts {
                    guard !Task.isCancelled else { return }
                    _ = await PageCache.shared.render(page, limit: 2560, part: part, crop: options.crop)
                }
            }
        }
        .task(id: "\(model.autoplay)-\(prefs.seconds)-\(item.id)-\(item.page)-\(model.viewerTransition.map { "\($0)" } ?? "")") {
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

    private func scrubPreview(for index: Int) -> some View {
        let page = document.pages[index]
        let thumb = PageCache.shared.preview(for: page)
        return VStack(spacing: 6) {
            if let thumb {
                Image(decorative: thumb, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 110, maxHeight: 156)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            HStack(spacing: 5) {
                if item.bookmarks.contains(index) {
                    Image(systemName: "bookmark.fill").font(.caption2).foregroundStyle(.tint)
                }
                Text("Page \(index + 1) of \(document.pages.count)")
                    .font(.caption.weight(.semibold)).monospacedDigit()
            }
            .foregroundStyle(settings.background == .white ? Color.black : Color.white)
        }
        .padding(8)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous),
                     tint: settings.background == .white ? .white.opacity(0.4) : .black.opacity(0.55))
        .environment(\.colorScheme, settings.background == .white ? .light : .dark)
        .allowsHitTesting(false)
    }

    private var slider: some View {
        Slider(
            value: Binding(
                get: { Double(scrubbingPage ?? item.page) },
                set: { newValue in
                    let target = Int(newValue.rounded())
                    if scrubbingPage != nil {
                        scrubbingPage = target
                    } else {
                        model.go(target)
                    }
                }
            ),
            in: 0...Double(max(1, item.count - 1)),
            step: 1,
            onEditingChanged: { editing in
                if editing {
                    scrubbingPage = item.page
                } else if let target = scrubbingPage {
                    scrubbingPage = nil
                    model.go(target)
                }
            }
        )
        .disabled(item.count == 1)
        .environment(\.layoutDirection, !verticalSlider && model.readerLayout.reversed ? .rightToLeft : .leftToRight)
        .accessibilityLabel("Page")
    }

    private func verticalNavigator(_ size: CGSize) -> some View {
        let height = max(80, size.height * CGFloat(settings.navigatorHeight) / 100 - 80)
        return VStack(spacing: 8) {
            Button { model.chapter(-1) } label: {
                Image(systemName: "chevron.up.to.line").frame(width: 28, height: 28).contentShape(Circle())
            }.help("Previous chapter")
            slider.frame(width: height).rotationEffect(.degrees(90)).frame(width: 22, height: height)
            Button { model.chapter(1) } label: {
                Image(systemName: "chevron.down.to.line").frame(width: 28, height: 28).contentShape(Circle())
            }.help("Next chapter")
        }.buttonStyle(.plain).padding(8)
            .liquidGlass(in: Capsule(), tint: settings.background == .white ? .white.opacity(0.35) : .black.opacity(0.45))
            .contentShape(Capsule())
            .padding(14)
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
                    Image(systemName: layout.icon).help(layout.title).accessibilityLabel(layout.title).tag(layout)
                }
            }.labelsHidden().pickerStyle(.segmented)
        }
        ToolbarItemGroup {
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
            if item.sourceSeriesKey != nil {
                let inLibrary = model.isInLibrary(item)
                Button {
                    if !inLibrary { model.addToLibrary(from: item) }
                } label: {
                    Label(inLibrary ? "In Library" : "Add to Library",
                          systemImage: inLibrary ? "heart.fill" : "heart")
                        .foregroundStyle(inLibrary ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                }
                .disabled(inLibrary || model.extensions.busy)
                .help(inLibrary ? "In your library" : "Add manga to library")
            }
            Menu {
                Button("Reader Settings…") { showSettings = true }
                if model.readerLayout.layout.isHorizontal { Toggle("Right to Left", isOn: $model.readerLayout.rtl) }
                if model.readerLayout.layout == .double { Toggle("First Page Alone", isOn: $model.readerLayout.soloCover) }
                Picker("Background", selection: $model.readerSettings.background) {
                    ForEach(ReaderBackground.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Toggle("Incognito Reading", isOn: $model.incognito)
                if !model.readerLayout.layout.isStrip {
                    Picker("Scaling", selection: $model.readerLayout.scale) {
                        ForEach(Scale.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.inline)
                }
                Divider()
                Button("Toggle Full Screen") { NSApp.keyWindow?.toggleFullScreen(nil) }
                Button("Keyboard Shortcuts") { model.showHelp = true }
            } label: { Label("Reader Options", systemImage: "ellipsis.circle") }
            .menuIndicator(.hidden)
        }
    }

    private var footer: some View {
        let delta = model.readerLayout.reversed ? -1 : 1
        return HStack(spacing: 4) {
            if !verticalSlider {
                footerIconButton("backward.end", help: "Change chapter") { model.chapter(-delta) }
            }
            footerIconButton("chevron.left", help: delta < 0 ? "Next" : "Previous") { model.advance(-delta) }
            if !verticalSlider { slider.padding(.horizontal, 6) }
            footerIconButton("chevron.right", help: delta < 0 ? "Previous" : "Next") { model.advance(delta) }
            if !verticalSlider {
                footerIconButton("forward.end", help: "Change chapter") { model.chapter(delta) }
            }
            Button { model.jump = true } label: {
                Text(pageLabel)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .padding(.horizontal, 6)
                    .frame(minHeight: 30)
                    .contentShape(Capsule())
            }.fixedSize().help("Go to page (⌘G)")
            Divider().frame(height: 16).padding(.horizontal, 4)
            footerIconButton(model.autoplay ? "pause" : "play", help: "Auto turn every \(prefs.seconds) seconds") {
                model.autoplay.toggle()
            }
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
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Zoom")
            footerIconButton("gearshape", help: "Reader settings") { showSettings = true }
            footerIconButton("arrow.up.left.and.arrow.down.right", help: "Hide controls (⇧⌘H)") {
                model.immersive = true
            }
        }.buttonStyle(.plain)
            .foregroundStyle(settings.background == .white ? Color.black : Color.white)
            .padding(.horizontal, 14).frame(height: 40)
            .liquidGlass(in: Capsule(), tint: settings.background == .white ? .white.opacity(0.35) : .black.opacity(0.45))
            .contentShape(Capsule())
            .environment(\.colorScheme, settings.background == .white ? .light : .dark)
    }

    private func footerIconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 28, height: 30)
                .contentShape(Circle())
        }.help(help)
    }
}
