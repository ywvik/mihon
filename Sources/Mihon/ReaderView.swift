import SwiftUI

actor PageCache {
    static let shared = PageCache()
    private let images = NSCache<NSString, CGImage>()

    init() { images.totalCostLimit = 220 * 1024 * 1024 }

    func image(for page: Page, limit: Int) -> CGImage? {
        let modified = try? page.file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let key = "\(page.file.path):\(modified?.timeIntervalSince1970 ?? 0):\(page.pdfIndex ?? 0):\(limit)" as NSString
        if let cached = images.object(forKey: key) { return cached }
        guard !Task.isCancelled, let image = page.render(limit: limit) else { return nil }
        images.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }
}

private struct PageView: View {
    let model: LibraryModel
    let page: Page
    let index: Int
    let frame: CGSize
    @Environment(\.displayScale) var displayScale
    @State private var bitmap: CGImage?
    @State private var failed = false

    var body: some View {
        let pixels = max(frame.width, frame.height) * displayScale
        let limit = pixels <= 2560 ? 2560 : pixels <= 4096 ? 4096 : 6144
        Group {
            if let bitmap {
                let prefs = model.library.preferences
                let image = Image(decorative: bitmap, scale: 1).resizable().interpolation(.high)
                Group {
                    if prefs.invert == true { image.colorInvert() }
                    else { image }
                }.saturation(prefs.grayscale == true ? 0 : 1)
                    .brightness(prefs.brightness ?? 0)
            } else if failed {
                Label("Page \(index + 1) unavailable", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary).padding().background(.regularMaterial)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .accessibilityElement().accessibilityLabel("Page \(index + 1)")
        .task(id: limit) {
            let result = await PageCache.shared.image(for: page, limit: limit)
            if !Task.isCancelled {
                bitmap = result
                failed = result == nil
            }
        }
        .contextMenu {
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
}

struct ReaderView: View {
    @Bindable var model: LibraryModel
    let item: Chapter
    let document: Document
    @State private var pageText = ""
    @State private var pinch = 1.0
    @State private var stripPosition: Int?
    @State private var chapterSearch = ""
    @Environment(\.displayScale) var displayScale

    private var prefs: Preferences { model.library.preferences }
    private var pages: [Int] { model.visible }
    private var pageLabel: String {
        let indices = pages.sorted().map { String($0 + 1) }.joined(separator: "–")
        return "\(indices) / \(document.pages.count)"
    }

    var body: some View {
        HStack(spacing: 0) {
            if model.showChapters && !model.immersive {
                chapters.frame(width: 245)
                Divider()
            }
            VStack(spacing: 0) {
                GeometryReader { proxy in
                    Group {
                        if model.readerLayout.layout == .strip { strip(proxy.size) }
                        else { spread(proxy.size) }
                    }
                    .background(prefs.paper ? Color(white: 0.94) : Color(white: 0.06))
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
                        .background(prefs.paper ? Color(white: 0.94) : Color(white: 0.06))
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
        .onChange(of: model.readerLayout.layout) { model.zoom = 1 }
        .task(id: "\(model.autoplay)-\(prefs.seconds)-\(item.page)") {
            guard model.autoplay else { return }
            try? await Task.sleep(for: .seconds(prefs.seconds))
            if !Task.isCancelled { model.turn(1) }
        }
    }

    private func spread(_ size: CGSize) -> some View {
        let indices = pages
        let gap = CGFloat(indices.count > 1 ? prefs.gap : 0)
        let dimensions = indices.map { document.pages[$0].size }
        let ratios = dimensions.map { $0.width / $0.height }
        let widthHeight = max(1, size.width - gap) / max(0.01, ratios.reduce(0, +))
        let height: CGFloat = switch model.readerLayout.scale {
        case .fit: min(size.height, widthHeight)
        case .width: widthHeight
        case .height: size.height
        case .actual: (dimensions.map(\.height).max() ?? 1) / displayScale
        }
        let scaled = max(1, height * model.zoom)
        let turn = model.readerLayout.rtl ? -1 : 1
        return ScrollView([.horizontal, .vertical]) {
            HStack(spacing: gap) {
                ForEach(indices, id: \.self) { index in
                    let page = document.pages[index]
                    let frame = CGSize(width: scaled * page.size.width / page.size.height, height: scaled)
                    PageView(model: model, page: page, index: index, frame: frame)
                }
            }
            .frame(minWidth: size.width, minHeight: size.height)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { model.zoom = model.zoom == 1 ? 1.7 : 1 }
            .onTapGesture(coordinateSpace: .named("viewport")) { point in
                if point.x < size.width * 0.35 { model.turn(-turn) }
                else if point.x > size.width * 0.65 { model.turn(turn) }
                else { model.immersive.toggle() }
            }
        }
        .defaultScrollAnchor(model.readerLayout.rtl ? .topTrailing : .topLeading)
        .coordinateSpace(name: "viewport")
        .id(indices)
        .task(id: indices) {
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled, let next = indices.max().map({ $0 + 1 }) else { return }
            for index in next..<min(document.pages.count, next + 2) {
                _ = await PageCache.shared.image(for: document.pages[index], limit: 2560)
            }
        }
    }

    private func strip(_ size: CGSize) -> some View {
        let width = max(1, min(size.width, 980) * model.zoom)
        return ScrollView([.horizontal, .vertical]) {
            LazyVStack(spacing: CGFloat(prefs.gap)) {
                ForEach(document.pages.indices, id: \.self) { index in
                    let page = document.pages[index]
                    let frame = CGSize(width: width, height: width * page.size.height / page.size.width)
                    PageView(model: model, page: page, index: index, frame: frame).id(index)
                }
            }.scrollTargetLayout().frame(minWidth: size.width)
        }
        .scrollPosition(id: $stripPosition, anchor: .top)
        .onAppear { stripPosition = item.page }
        .onChange(of: stripPosition) { _, index in
            if let index, index != item.page { model.go(index) }
        }
        .onChange(of: item.page) { _, index in
            if stripPosition != index { stripPosition = index }
        }
    }

    @ToolbarContentBuilder private var controls: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { model.close() } label: { Label("Library", systemImage: "chevron.backward") }.help("Library (⌘L)")
            Button { model.showChapters.toggle() } label: { Label("Chapters", systemImage: "sidebar.left") }.help("Chapters (⌘I)")
        }
        ToolbarItem(placement: .principal) {
            Picker("Layout", selection: $model.readerLayout.layout) {
                ForEach(Layout.allCases) { layout in
                    Image(systemName: layout.icon).tag(layout).help(layout.rawValue)
                }
            }.labelsHidden().pickerStyle(.segmented)
        }
        ToolbarItemGroup {
            Button { model.usesSeriesLayout.toggle() } label: {
                Label("Remember Layout for This Series", systemImage: model.usesSeriesLayout ? "pin.fill" : "pin")
            }.help(model.usesSeriesLayout ? "Use default layout (⇧⌘L)" : "Remember layout for this series (⇧⌘L)")
            Button { model.readerLayout.rtl.toggle() } label: {
                Label("Reading Direction", systemImage: model.readerLayout.rtl ? "arrow.left.to.line" : "arrow.right.to.line")
            }.help(model.readerLayout.rtl ? "Right to left" : "Left to right")
            Button { model.showPages = true } label: {
                Label("Page Overview", systemImage: "square.grid.2x2")
            }.help("Page overview (⌘T)")
            Button { model.bookmark(item.page) } label: {
                Label("Bookmark", systemImage: item.bookmarks.contains(item.page) ? "bookmark.fill" : "bookmark")
            }.help("Bookmark page \(item.page + 1) (⌘B)")
            Menu {
                Toggle("Read Right to Left", isOn: $model.readerLayout.rtl)
                Toggle("First Page Alone", isOn: $model.readerLayout.soloCover)
                Toggle("Light Background", isOn: $model.library.preferences.paper)
                Toggle("Incognito Reading", isOn: $model.incognito)
                DisplayFilters(model: model)
                Picker("Scaling", selection: $model.readerLayout.scale) {
                    ForEach(Scale.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.inline)
                Divider()
                Button("Hide Controls") { model.immersive = true }
                Button("Toggle Full Screen") { NSApp.keyWindow?.toggleFullScreen(nil) }
                Button("Keyboard Shortcuts") { model.showHelp = true }
            } label: { Label("Reader Options", systemImage: "ellipsis.circle") }
        }
    }

    private var footer: some View {
        let delta = model.readerLayout.rtl ? -1 : 1
        return HStack(spacing: 13) {
            Button { model.chapter(-delta) } label: { Image(systemName: "backward.end") }.help("Change chapter")
            Button { model.turn(-delta) } label: { Image(systemName: "chevron.left") }.help(model.readerLayout.rtl ? "Next" : "Previous")
            Slider(value: Binding(get: { Double(item.page) }, set: { model.go(Int($0.rounded())) }),
                   in: 0...Double(max(1, item.count - 1)), step: 1)
                .disabled(item.count == 1)
                .environment(\.layoutDirection, model.readerLayout.rtl ? .rightToLeft : .leftToRight)
                .accessibilityLabel("Page")
            Button { model.turn(delta) } label: { Image(systemName: "chevron.right") }.help(model.readerLayout.rtl ? "Previous" : "Next")
            Button { model.chapter(delta) } label: { Image(systemName: "forward.end") }.help("Change chapter")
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
                    Button(level.formatted(.percent)) { model.zoom = level }
                }
            } label: {
                Text(model.zoom.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
            }.menuStyle(.borderlessButton).fixedSize().help("Zoom")
            Button { model.immersive = true } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }.help("Hide controls (⇧⌘H)")
        }.buttonStyle(.plain).padding(.horizontal, 18).frame(height: 39)
            .modifier(ReaderBar())
            .environment(\.colorScheme, prefs.paper ? .light : .dark)
    }

    private var chapters: some View {
        VStack(alignment: .leading) {
            TextField("Find chapter", text: $chapterSearch).textFieldStyle(.roundedBorder).padding(.horizontal)
            List {
                if !item.bookmarks.isEmpty {
                    Section("Bookmarks") {
                        ForEach(item.bookmarks.sorted(), id: \.self) { index in
                            HStack {
                                Button("Page \(index + 1)") { model.go(index) }
                                Spacer()
                                Button { model.bookmark(index) } label: { Image(systemName: "xmark") }
                            }.buttonStyle(.plain)
                        }
                    }
                }
                Section("Chapters") {
                    ForEach(model.series.filter { chapterSearch.isEmpty || $0.title.localizedCaseInsensitiveContains(chapterSearch) }) { chapter in
                        Button { model.open(chapter.id) } label: {
                            HStack {
                                Text(chapter.title).lineLimit(2)
                                Spacer()
                                if chapter.completed { Image(systemName: "checkmark.circle") }
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).foregroundStyle(chapter.id == item.id ? Color.accentColor : .primary)
                    }
                }
            }
        }.padding(.top, 12)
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
