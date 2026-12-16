import ImageIO
import SwiftUI
import UniformTypeIdentifiers

actor SeriesCovers {
    private let directory: URL
    // NSCache is thread-safe so covers draw synchronously on frame 0 without placeholder flash.
    nonisolated(unsafe) private let images = NSCache<NSString, CGImage>()
    private var requests = [String: Task<CGImage?, Never>]()

    init(home: URL) {
        directory = home.appendingPathComponent("Covers", isDirectory: true)
        images.totalCostLimit = 40 * 1024 * 1024
    }

    nonisolated func cached(_ key: String) -> CGImage? {
        guard key.count == 64, key.allSatisfy(\.isHexDigit) else { return nil }
        return images.object(forKey: key as NSString)
    }

    func stored(_ key: String, keep: Bool = false) -> CGImage? {
        guard key.count == 64, key.allSatisfy(\.isHexDigit) else { return nil }
        let file = directory.appendingPathComponent(key).appendingPathExtension("jpg")
        if let cached = images.object(forKey: key as NSString) {
            if keep && !FileManager.default.fileExists(atPath: file.path) { save(cached, to: file) }
            return cached
        }
        guard FileManager.default.fileExists(atPath: file.path),
              let cover = Page.image(file)?.render(limit: 520) else { return nil }
        remember(cover, key: key)
        return cover
    }

    func image(for manga: OnlineManga, api: ExtensionAPI?, keep: Bool) async -> CGImage? {
        await image(key: manga.seriesKey, title: manga.title, manga: manga, api: api, keep: keep)
    }

    func image(key: String, title: String, manga: OnlineManga?, api: ExtensionAPI?, keep: Bool) async -> CGImage? {
        guard key.count == 64, key.allSatisfy(\.isHexDigit) else { return nil }
        if let cached = stored(key, keep: keep) { return cached }
        guard let api, !Task.isCancelled else { return nil }
        let request: Task<CGImage?, Never>
        if let running = requests[key] {
            request = running
        } else {
            request = Task {
                let sourceManga: OnlineManga?
                if let manga { sourceManga = manga }
                else { sourceManga = try? await api.storedManga(title: title, key: key) }
                guard let sourceManga, sourceManga.id >= 0, sourceManga.seriesKey == key,
                      let bytes = try? await api.thumbnail(sourceManga.id),
                      let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
                return Page.thumbnail(source, limit: 520)
            }
            requests[key] = request
        }
        let loaded = await request.value
        requests[key] = nil
        guard let loaded else { return nil }
        remember(loaded, key: key)
        if keep && !Task.isCancelled {
            save(loaded, to: directory.appendingPathComponent(key).appendingPathExtension("jpg"))
        }
        return loaded
    }

    func remove(_ manga: OnlineManga) {
        let key = manga.seriesKey
        images.removeObject(forKey: key as NSString)
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(key).appendingPathExtension("jpg"))
    }

    func setCustomCover(from file: URL, for manga: OnlineManga) -> Bool {
        let key = manga.seriesKey
        guard key.count == 64, key.allSatisfy(\.isHexDigit),
              let cover = Page.image(file)?.render(limit: 520) else { return false }
        remember(cover, key: key)
        save(cover, to: directory.appendingPathComponent(key).appendingPathExtension("jpg"))
        return true
    }

    func clearCache() {
        images.removeAllObjects()
        try? FileManager.default.removeItem(at: directory)
    }

    func diskBytes() -> Int64 {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
        ) else { return 0 }
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    private func remember(_ image: CGImage, key: String) {
        images.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height)
    }

    private func save(_ image: CGImage, to file: URL) {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? (data as Data).write(to: file, options: .atomic)
    }
}

struct CoverArtwork: View {
    let title: String
    let image: CGImage?

    var body: some View {
        Rectangle().fill(.quaternary).aspectRatio(0.7, contentMode: .fit)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                } else {
                    let hue = Double(title.utf8.reduce(0) { ($0 * 31 + Int($1)) % 360 }) / 360
                    let tint = Color(hue: hue, saturation: 0.48, brightness: 0.62)
                    Rectangle().fill(tint.gradient)
                        .overlay {
                            Text(title.prefix(1).uppercased())
                                .font(.system(size: 46, weight: .bold, design: .rounded))
                                .minimumScaleFactor(0.4)
                                .foregroundStyle(.white.opacity(0.88))
                                .padding(8)
                        }
                }
            }
            .clipped()
            .accessibilityLabel(title)
    }
}

struct MangaCover: View {
    let model: LibraryModel
    private let item: Chapter?
    private let manga: OnlineManga?
    private let key: String?
    @State private var image: CGImage?

    init(model: LibraryModel, item: Chapter, chapterPreview: Bool = false) {
        self.model = model
        self.item = item
        key = chapterPreview ? nil : item.sourceSeriesKey
        manga = key.flatMap { model.library.subscriptions?[$0]?.manga }
    }

    init(model: LibraryModel, manga: OnlineManga) {
        self.model = model
        self.manga = manga
        let seriesKey = manga.seriesKey
        key = seriesKey
        item = model.firstChapter(forSeriesKey: seriesKey)
    }

    private var cachedImage: CGImage? {
        if let key, item?.coverPage == nil, let hit = model.seriesCovers.cached(key) {
            return hit
        }
        if let item, let hit = Covers.shared.cached(item.url, index: item.coverPage ?? 0) {
            return hit
        }
        return nil
    }

    var body: some View {
        let title = manga?.title ?? item.map { $0.series.isEmpty ? $0.title : $0.series } ?? ""
        let keep = !model.incognito && (item != nil || key.flatMap { model.library.subscriptions?[$0] } != nil)
        let client = model.extensions.api
        let identity = "\(key ?? "")-\(item?.url.path ?? "")-\(item?.coverPage ?? -1)-\(manga?.id ?? -1)-\(model.coverRevision)"
        CoverArtwork(title: title, image: image ?? cachedImage)
            .bookCover()
            .task(id: "\(identity)-\(keep)-\(client != nil)") {
                if let key, item?.coverPage == nil, let cached = await model.seriesCovers.stored(key, keep: keep) {
                    guard !Task.isCancelled else { return }
                    image = cached
                    return
                }
                if let item {
                    let local = await Covers.shared.thumbnail(item.url, index: item.coverPage ?? 0)
                    guard !Task.isCancelled else { return }
                    image = local
                    if item.coverPage != nil { return }
                }
                guard let key, (manga?.id ?? 0) >= 0 else { return }
                guard let client else {
                    if keep { model.extensions.startCoverLookup() }
                    return
                }
                let artwork = await model.seriesCovers.image(key: key, title: title, manga: manga, api: client, keep: keep)
                if let artwork, !Task.isCancelled { image = artwork }
            }
    }
}

struct MangaGrid<Content: View>: View {
    @AppStorage("coverSize") private var coverSize = 148.0
    var list = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        if list {
            LazyVStack(spacing: 2, content: content)
        } else {
            let size = GridItem.Size.adaptive(minimum: coverSize, maximum: coverSize * 1.4)
            LazyVGrid(columns: [GridItem(size, spacing: 14, alignment: .top)], spacing: 18, content: content)
        }
    }
}

private actor Covers {
    static let shared = Covers()

    private final class Entry: @unchecked Sendable {
        let image: CGImage
        let modified: TimeInterval
        init(image: CGImage, modified: TimeInterval) {
            self.image = image
            self.modified = modified
        }
    }

    nonisolated(unsafe) private let cache = NSCache<NSString, Entry>()
    init() { cache.totalCostLimit = 48 * 1024 * 1024 }

    nonisolated private func cacheKey(_ url: URL, index: Int) -> NSString {
        "\(url.absoluteString):\(index)" as NSString
    }

    nonisolated func cached(_ url: URL, index: Int) -> CGImage? {
        cache.object(forKey: cacheKey(url, index: index))?.image
    }

    func clear() { cache.removeAllObjects() }

    func thumbnail(_ url: URL, index: Int) -> CGImage? {
        let key = cacheKey(url, index: index)
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
        if let cached = cache.object(forKey: key), cached.modified == modified { return cached.image }
        guard !Task.isCancelled, let book = try? Documents.load(url, coverOnly: index == 0) else { return nil }
        let page = book.pages.indices.contains(index) ? book.pages[index] : book.pages.first
        guard let page else { return nil }
        let pixels = min(4096, max(520, 364 * page.size.height / page.size.width))
        guard let bitmap = page.render(limit: Int(pixels)) else { return nil }
        let cover = bitmap.coverPanel()
        cache.setObject(Entry(image: cover, modified: modified), forKey: key, cost: cover.bytesPerRow * cover.height)
        return cover
    }
}

extension CGImage {
    func coverPanel() -> CGImage {
        // Center-cropping a long strip can show only the gap between two panels.
        guard height > width * 2 else { return self }
        let columns = 35
        let rows = min(2048, height * columns / width)
        let panelRows = 50
        guard let sample = CGContext(data: nil, width: columns, height: rows, bitsPerComponent: 8,
                                     bytesPerRow: columns, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
              let pixels = sample.data?.assumingMemoryBound(to: UInt8.self) else { return self }
        sample.draw(self, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        var totals = [0]
        for row in 0..<rows {
            var contrast = 0
            for column in 1..<columns {
                let offset = row * columns + column
                contrast += abs(Int(pixels[offset]) - Int(pixels[offset - 1]))
            }
            totals.append(totals[row] + contrast)
        }
        var bestRow = 0
        var bestScore = 0
        for start in 0...(rows - panelRows) {
            let score = totals[start + panelRows] - totals[start]
            if score > bestScore {
                bestScore = score
                bestRow = start
            }
        }
        let top = bestRow * height / rows
        let area = CGRect(x: 0, y: top, width: width, height: min(height - top, width * 10 / 7))
        return cropping(to: area) ?? self
    }
}
