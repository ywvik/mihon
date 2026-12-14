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

    func image(for manga: OnlineManga, api: ExtensionAPI?, keep: Bool) async -> CGImage? {
        let key = manga.seriesKey
        let file = directory.appendingPathComponent(key).appendingPathExtension("jpg")
        if let cached = images.object(forKey: key as NSString) {
            if keep && !FileManager.default.fileExists(atPath: file.path) { save(cached, to: file) }
            return cached
        }
        if FileManager.default.fileExists(atPath: file.path), let stored = Page.image(file)?.render(limit: 520) {
            remember(stored, key: key)
            return stored
        }
        guard let api, manga.id >= 0, !Task.isCancelled else { return nil }
        let request: Task<CGImage?, Never>
        if let running = requests[key] {
            request = running
        } else {
            request = Task {
                guard let bytes = try? await api.thumbnail(manga.id),
                      let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
                return Page.thumbnail(source, limit: 520)
            }
            requests[key] = request
        }
        let loaded = await request.value
        requests[key] = nil
        guard let loaded else { return nil }
        remember(loaded, key: key)
        if keep && !Task.isCancelled { save(loaded, to: file) }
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

struct OnlineCover: View {
    let model: LibraryModel
    let manga: OnlineManga
    @State private var image: CGImage?

    var body: some View {
        let key = manga.seriesKey
        let keep = model.library.subscriptions?[key] != nil && !model.incognito
        let client = model.extensions.api
        Group {
            if image == nil, let chapter = model.library.chapters.first(where: { $0.onlineSeries == key }) {
                Cover(item: chapter)
            } else {
                CoverArtwork(title: manga.title, image: image)
            }
        }
        .bookCover()
        .task(id: "\(key)-\(manga.id)-\(keep)-\(client != nil)") {
            let artwork = await model.seriesCovers.image(for: manga, api: client, keep: keep)
            if !Task.isCancelled { image = artwork }
        }
    }
}

struct MangaGrid<Content: View>: View {
    @AppStorage("coverSize") private var coverSize = 166.0
    @ViewBuilder let content: () -> Content

    var body: some View {
        let size = GridItem.Size.adaptive(minimum: coverSize, maximum: coverSize * 1.5)
        LazyVGrid(columns: [GridItem(size, spacing: 20, alignment: .top)], spacing: 24, content: content)
    }
}
