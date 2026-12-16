import AppKit
import ArchiveKit
import ImageIO

struct ReadingError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct Page: Equatable {
    let file: URL
    var pdfIndex: Int?
    let size: CGSize
    var modified: TimeInterval = 0

    var pending = false
    var isMissing: Bool { file.pathExtension == "mihon-missing" }

    static func placeholder(_ file: URL, pending: Bool = false) -> Page {
        Page(file: file, size: CGSize(width: 2, height: 3), pending: pending)
    }

    static func slots(in folder: URL, count: Int, pending: Bool) -> [Page] {
        (1...count).map { index in
            let file = folder.appendingPathComponent(String(format: "%06d.mihon-missing", index))
            return placeholder(file, pending: pending)
        }
    }

    static func image(_ file: URL) -> Page? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = info[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, height > 0 else { return nil }
        let rotated = (info[kCGImagePropertyOrientation] as? Int ?? 1) > 4
        let size = rotated ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        let mtime = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
        return Page(file: file, size: size, modified: mtime)
    }

    func render(limit: Int) -> CGImage? {
        if let pdfIndex {
            guard let document = CGPDFDocument(file as CFURL), let page = document.page(at: pdfIndex) else { return nil }
            let ratio = CGFloat(limit) / max(size.width, size.height)
            let width = max(1, Int(size.width * ratio))
            let height = max(1, Int(size.height * ratio))
            let box = CGRect(x: 0, y: 0, width: width, height: height)
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(box)
            context.concatenate(page.getDrawingTransform(.cropBox, rect: box, rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
            return context.makeImage()
        }

        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return Self.thumbnail(source, limit: limit)
    }

    static func thumbnail(_ source: CGImageSource, limit: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

final class ScratchFolder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
}

struct Document {
    let id = UUID()
    private(set) var pages: [Page]
    private(set) var revision = UUID()

    mutating func replace(_ page: Page, at index: Int) {
        let previous = pages[index].size
        pages[index] = page
        revision = UUID()
        if (previous.width > previous.height) != (page.size.width > page.size.height) {
            let wide = pages.map { $0.size.width > $0.size.height }
            pairs = Spreads(wide: wide, double: true, soloCover: false)
            coverFirst = Spreads(wide: wide, double: true, soloCover: true)
        }
    }

    var scratch: ScratchFolder?
    var metadata: [String: String]
    private(set) var pairs: Spreads
    private(set) var coverFirst: Spreads
    let single: Spreads

    init(pages: [Page], scratch: ScratchFolder? = nil, metadata: [String: String] = [:]) {
        self.pages = pages
        self.scratch = scratch
        self.metadata = metadata
        let wide = pages.map { $0.size.width > $0.size.height }
        pairs = Spreads(wide: wide, double: true, soloCover: false)
        coverFirst = Spreads(wide: wide, double: true, soloCover: true)
        single = Spreads(wide: wide, double: false, soloCover: false)
    }
}

enum Documents {
    static let images: Set<String> = ["jpg", "jpeg", "png", "gif", "tiff", "tif", "bmp", "webp", "avif", "heic", "heif", "jxl", "jp2"]
    static let archives: Set<String> = ["cbz", "zip", "cbr", "rar", "cb7", "7z"]
    static let books = archives.union(["pdf"])

    static func contents(_ folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        )
            .filter { (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey, .isPackageKey])).map {
                $0.isSymbolicLink != true && $0.isPackage != true
            } ?? false }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func discover(_ url: URL) throws -> [Chapter] {
        if !url.hasDirectoryPath {
            if images.contains(url.pathExtension.lowercased()) {
                return [Chapter(url: url.deletingLastPathComponent())]
            }
            guard books.contains(url.pathExtension.lowercased()) else {
                throw ReadingError("Choose a comic archive, PDF, image or folder.")
            }
            return [Chapter(url: url)]
        }
        var chapters = [Chapter]()
        func visit(_ folder: URL) throws {
            try Task.checkCancellation()
            let entries = try contents(folder)
            let hasChapters = entries.contains { $0.hasDirectoryPath || books.contains($0.pathExtension.lowercased()) }
            let hasPages = entries.contains { entry in
                guard !entry.hasDirectoryPath && images.contains(entry.pathExtension.lowercased()) else { return false }
                return !hasChapters || entry.deletingPathExtension().lastPathComponent.lowercased() != "cover"
            }
            if hasPages {
                let series = folder == url ? "" : folder.deletingLastPathComponent().lastPathComponent
                chapters.append(Chapter(url: folder, series: series))
            }
            for entry in entries {
                if entry.hasDirectoryPath {
                    try visit(entry)
                } else if books.contains(entry.pathExtension.lowercased()) {
                    chapters.append(Chapter(url: entry, series: folder.lastPathComponent))
                }
            }
        }
        try visit(url)
        return chapters
    }

    static func load(_ url: URL, coverOnly: Bool = false, expectedPages: Int? = nil) throws -> Document {
        var document: Document
        if url.hasDirectoryPath {
            let entries = try contents(url)
            let pages = entries.lazy.compactMap { entry -> Page? in
                if !coverOnly && entry.pathExtension == "mihon-missing" {
                    return Page.placeholder(entry)
                }
                return images.contains(entry.pathExtension.lowercased()) ? Page.image(entry) : nil
            }
            if let expectedPages, (1...10000).contains(expectedPages) {
                var slots = Page.slots(in: url, count: expectedPages, pending: false)
                for page in pages where !page.isMissing {
                    guard let number = Int(page.file.deletingPathExtension().lastPathComponent),
                          (1...expectedPages).contains(number) else { continue }
                    slots[number - 1] = page
                }
                document = Document(pages: slots)
            } else {
                document = Document(pages: Array(pages.prefix(coverOnly ? 1 : Int.max)))
            }
            if let info = entries.first(where: { $0.lastPathComponent.lowercased() == "comicinfo.xml" }),
               let data = try? Data(contentsOf: info) {
                document.metadata = metadata(data)
            }
        } else if url.pathExtension.lowercased() == "pdf" {
            guard let pdf = CGPDFDocument(url as CFURL), pdf.isUnlocked else {
                throw ReadingError("This PDF is locked, missing or damaged.")
            }
            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
            let pages = (0..<min(pdf.numberOfPages, coverOnly ? 1 : Int.max)).compactMap { index -> Page? in
                guard let pdfPage = pdf.page(at: index + 1) else { return nil }
                let bounds = pdfPage.getBoxRect(.cropBox).size
                guard bounds.width > 0 && bounds.height > 0 else { return nil }
                let rotated = pdfPage.rotationAngle % 180 != 0
                let size = rotated ? CGSize(width: bounds.height, height: bounds.width) : bounds
                return Page(file: url, pdfIndex: index + 1, size: size, modified: mtime)
            }
            document = Document(pages: pages)
        } else {
            document = try archive(url, coverOnly: coverOnly)
        }
        guard !document.pages.isEmpty else { throw ReadingError("No readable pages in \(url.lastPathComponent).") }
        return document
    }

    private static func metadata(_ data: Data) -> [String: String] {
        guard data.count < 1_000_000, let xml = try? XMLDocument(data: data, options: .nodeLoadExternalEntitiesNever),
              let root = xml.rootElement() else { return [:] }
        var fields = [String: String]()
        for key in ["Title", "Series", "Writer", "Number", "Manga"] {
            if let value = root.elements(forName: key).first?.stringValue, !value.isEmpty { fields[key] = value }
        }
        return fields
    }

    private static func archive(_ url: URL, coverOnly: Bool) throws -> Document {
        guard let reader = archive_read_new() else { throw ReadingError("Could not open archive.") }
        defer { archive_read_free(reader) }
        archive_read_support_format_zip(reader)
        archive_read_support_format_rar(reader)
        archive_read_support_format_rar5(reader)
        archive_read_support_format_7zip(reader)
        func failure() -> ReadingError {
            ReadingError(archive_error_string(reader).map { String(cString: $0) } ?? "Damaged or encrypted archive.")
        }
        guard archive_read_open_filename(reader, url.path, 65536) == 0 else { throw failure() }

        let folder = try ScratchFolder()
        var files = [(String, URL)]()
        var fields = [String: String]()
        var entry: OpaquePointer?
        var buffer = [UInt8](repeating: 0, count: 65536)
        var total = 0
        while true {
            try Task.checkCancellation()
            let status = archive_read_next_header(reader, &entry)
            if status == 1 { break }
            guard status == 0, let entry, let path = archive_entry_pathname(entry) else { throw failure() }
            let name = String(cString: path)
            guard archive_entry_filetype(entry) == S_IFREG,
                  !name.split(separator: "/").contains(where: { $0.hasPrefix(".") || $0 == "__MACOSX" }) else { continue }
            let ext = (name as NSString).pathExtension.lowercased()
            let info = (name as NSString).lastPathComponent.lowercased() == "comicinfo.xml"
            guard images.contains(ext) || info else { continue }
            if coverOnly, let current = files.first, name.localizedStandardCompare(current.0) != .orderedAscending { continue }

            // Never write archive paths to disk, even for nested or duplicate page names.
            let file = folder.url.appendingPathComponent("\(UUID().uuidString).\(ext)")
            var data = Data()
            while true {
                try Task.checkCancellation()
                let length = archive_read_data(reader, &buffer, buffer.count)
                if length < 0 { throw failure() }
                if length == 0 { break }
                total += length
                guard total <= 4_000_000_000 && data.count + length <= (info ? 1_000_000 : 200_000_000) else {
                    throw ReadingError("The expanded comic exceeds the size limit.")
                }
                data.append(buffer, count: length)
            }
            if info {
                fields = metadata(data)
            } else {
                try data.write(to: file)
                if coverOnly {
                    if let previous = files.first { try FileManager.default.removeItem(at: previous.1) }
                    files.removeAll()
                }
                files.append((name, file))
            }
        }
        let pages = files.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
            .compactMap { Page.image($0.1) }
        return Document(pages: pages, scratch: folder, metadata: fields)
    }
}
