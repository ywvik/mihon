import ImageIO
import SwiftUI
import UniformTypeIdentifiers

actor SeriesCovers {
    private let directory: URL
    private let images = NSCache<NSString, CGImage>()
    private var requests = [String: Task<CGImage?, Never>]()

    init(home: URL) {
        directory = home.appendingPathComponent("Covers", isDirectory: true)
        images.totalCostLimit = 40 * 1024 * 1024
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
                else { sourceManga = try? await api.coverSource(title: title, key: key) }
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
                GeometryReader { geometry in
                    if let image {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    } else {
                        let hue = Double(title.utf8.reduce(0) { ($0 * 31 + Int($1)) % 360 }) / 360
                        let tint = Color(hue: hue, saturation: 0.53, brightness: 0.65)
                        Rectangle().fill(tint.gradient)
                            .overlay {
                                Text(title.prefix(1).uppercased())
                                    .font(.system(size: geometry.size.width * 0.5, weight: .bold, design: .serif))
                                    .foregroundStyle(.white.opacity(0.88))
                            }
                    }
                }.clipped()
            }
            .accessibilityLabel(title)
    }
}

extension Chapter {
    var coverSeriesKey: String? {
        if let onlineSeries { return onlineSeries }
        // Older downloads only recorded the series hash in their folder path.
        guard origin?.scheme == "mihon-source" else { return nil }
        let key = url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
        return key.count == 64 && key.allSatisfy(\.isHexDigit) ? key : nil
    }
}

extension ExtensionAPI {
    func coverSource(title: String, key: String) async throws -> OnlineManga? {
        let data = try await graph("""
            query($name: String!) {
              mangas(filter: {title: {equalTo: $name}}) { nodes {id title url sourceId} }
            }
            """, variables: ["name": title])
        struct Result: Decodable {
            struct Matches: Decodable { let mangas: ExtensionInventory.Nodes<OnlineManga> }
            let data: Matches
        }
        let matches = try JSONDecoder().decode(Result.self, from: data).data.mangas.nodes
        return matches.first { $0.seriesKey == key }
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
        key = chapterPreview ? nil : item.coverSeriesKey
        manga = key.flatMap { model.library.subscriptions?[$0]?.manga }
    }

    init(model: LibraryModel, manga: OnlineManga) {
        self.model = model
        self.manga = manga
        let seriesKey = manga.seriesKey
        key = seriesKey
        item = model.library.chapters.first { $0.coverSeriesKey == seriesKey }
    }

    var body: some View {
        let title = manga?.title ?? item.map { $0.series.isEmpty ? $0.title : $0.series } ?? ""
        let keep = !model.incognito && (item != nil || key.flatMap { model.library.subscriptions?[$0] } != nil)
        let client = model.extensions.api
        let identity = "\(key ?? "")-\(item?.url.path ?? "")-\(item?.coverPage ?? -1)-\(manga?.id ?? -1)"
        CoverArtwork(title: title, image: image)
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
    @AppStorage("coverSize") private var coverSize = 166.0
    var list = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        if list {
            LazyVStack(spacing: 0, content: content)
        } else {
            let size = GridItem.Size.adaptive(minimum: coverSize, maximum: coverSize * 1.5)
            LazyVGrid(columns: [GridItem(size, spacing: 20, alignment: .top)], spacing: 24, content: content)
        }
    }
}

private actor Covers {
    static let shared = Covers()
    private let cache = NSCache<NSString, CGImage>()
    init() { cache.totalCostLimit = 48 * 1024 * 1024 }

    func thumbnail(_ url: URL, index: Int) -> CGImage? {
        let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let key = "\(url.absoluteString):\(index):\(date?.timeIntervalSince1970 ?? 0)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard !Task.isCancelled, let book = try? Documents.load(url, coverOnly: index == 0) else { return nil }
        let page = book.pages.indices.contains(index) ? book.pages[index] : book.pages.first
        guard let page else { return nil }
        let pixels = min(4096, max(520, 364 * page.size.height / page.size.width))
        guard let bitmap = page.render(limit: Int(pixels)) else { return nil }
        let cover = bitmap.coverPanel()
        cache.setObject(cover, forKey: key, cost: cover.bytesPerRow * cover.height)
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
