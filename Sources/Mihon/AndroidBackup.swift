import AppKit
import ArchiveKit
import UniformTypeIdentifiers

// Mihon backup field numbers: https://github.com/mihonapp/mihon/tree/2cf5477dd/app/src/main/java/eu/kanade/tachiyomi/data/backup/models
private struct BackupMessage {
    private var integers = [Int: [UInt64]]()
    private var floats = [Int: Float]()
    private var bytes = [Int: [Data]]()

    init(_ data: Data) throws {
        var cursor = data.startIndex
        while cursor < data.endIndex {
            let tag = try Self.integer(data, cursor: &cursor)
            guard tag >= 8, tag <= UInt32.max else { throw CocoaError(.fileReadCorruptFile) }
            let key = Int(tag >> 3)
            switch tag & 7 {
            case 0: integers[key, default: []].append(try Self.integer(data, cursor: &cursor))
            case 1: cursor += 8
            case 2:
                let size = try Self.integer(data, cursor: &cursor)
                guard size <= data.endIndex - cursor else { throw CocoaError(.fileReadCorruptFile) }
                bytes[key, default: []].append(data[cursor..<(cursor + Int(size))])
                cursor += Int(size)
            case 5:
                guard data.endIndex - cursor >= 4 else { throw CocoaError(.fileReadCorruptFile) }
                let bits = data[cursor..<(cursor + 4)].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
                floats[key] = Float(bitPattern: UInt32(littleEndian: bits))
                cursor += 4
            default: throw CocoaError(.fileReadCorruptFile)
            }
            guard cursor <= data.endIndex else { throw CocoaError(.fileReadCorruptFile) }
        }
    }

    private static func integer(_ data: Data, cursor: inout Int) throws -> UInt64 {
        var value: UInt64 = 0
        for shift in stride(from: 0, through: 63, by: 7) {
            guard cursor < data.endIndex else { throw CocoaError(.fileReadCorruptFile) }
            let byte = data[cursor]
            cursor += 1
            guard shift < 63 || byte <= 1 else { throw CocoaError(.fileReadCorruptFile) }
            value |= UInt64(byte & 127) << shift
            if byte < 128 { return value }
        }
        throw CocoaError(.fileReadCorruptFile)
    }

    var chapterNumber: Double? {
        if let value = text(15).flatMap(Double.init), value.isFinite, value >= 0 { return value }
        guard let legacy = floats[9], legacy.isFinite, legacy >= 0 else { return nil }
        return Double(String(legacy))
    }

    var translationGroup: String? {
        let groups = entries(16).compactMap { String(data: $0, encoding: .utf8) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return groups.isEmpty ? text(3) : groups.joined(separator: ", ")
    }

    func number(_ key: Int) -> UInt64? { integers[key]?.first }
    func text(_ key: Int) -> String? { bytes[key]?.first.flatMap { String(data: $0, encoding: .utf8) } }
    func entries(_ key: Int) -> [Data] { bytes[key] ?? [] }

    func numbers(_ key: Int) throws -> [UInt64] {
        var result = integers[key] ?? []
        for data in entries(key) {
            var cursor = data.startIndex
            while cursor < data.endIndex { result.append(try Self.integer(data, cursor: &cursor)) }
        }
        return result
    }
}

struct AndroidBackup {
    private(set) var series = [FollowedSeries]()
    private var completed = Set<URL>()
    private var bookmarks = Set<URL>()
    private var positions = [URL: Int]()

    init(file: URL) throws {
        // gzread also accepts the uncompressed protobuf format.
        guard let input = gzopen(file.path, "rb") else { throw CocoaError(.fileReadUnknown) }
        defer { gzclose(input) }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = gzread(input, &buffer, UInt32(buffer.count))
            guard count >= 0 else { throw CocoaError(.fileReadCorruptFile) }
            if count == 0 { break }
            guard data.count + Int(count) <= 128 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
            data.append(buffer, count: Int(count))
        }
        var code: Int32 = 0
        gzerror(input, &code)
        guard code == Z_OK || code == Z_STREAM_END else { throw CocoaError(.fileReadCorruptFile) }
        try self.init(data: data)
    }

    init(data: Data) throws {
        let backup = try BackupMessage(data)
        var categories = [UInt64: String]()
        for payload in backup.entries(2) {
            let category = try BackupMessage(payload)
            categories[category.number(2) ?? 0] = category.text(1)
        }
        var sources = [UInt64: String]()
        for payload in backup.entries(101) {
            let source = try BackupMessage(payload)
            if let id = source.number(2) { sources[id] = source.text(1) }
        }
        for payload in backup.entries(1) {
            let record = try BackupMessage(payload)
            guard record.number(100) != 0, let source = record.number(1), source != 0,
                  let path = record.text(2), !path.isEmpty, let title = record.text(3), !title.isEmpty else { continue }
            let manga = OnlineManga(id: -1, title: title, author: record.text(5), description: record.text(6),
                                    sourceId: String(source), url: path)
            var chapters = [OnlineChapter]()
            for chapterData in record.entries(16) {
                let chapter = try BackupMessage(chapterData)
                guard let url = chapter.text(1), let name = chapter.text(2) else { continue }
                let item = OnlineChapter(id: -chapters.count - 1, index: chapters.count, name: name,
                                         pageCount: 0, scanlator: chapter.translationGroup, url: url,
                                         chapterNumber: chapter.chapterNumber,
                                         uploadDate: chapter.number(8).flatMap { Int64(exactly: $0) })
                let origin = manga.origin(for: item)
                if chapter.number(4) == 1 { completed.insert(origin) }
                if chapter.number(5) == 1 { bookmarks.insert(origin) }
                if let page = chapter.number(6), page > 0, page < 10000 { positions[origin] = Int(page) }
                chapters.append(item)
            }
            let names = try record.numbers(17).compactMap { categories[$0] }
            series.append(FollowedSeries(manga: manga, source: sources[source] ?? "Source \(source)",
                                         chapters: chapters, notes: record.text(110) ?? "", categories: Set(names)))
        }
        guard !series.isEmpty else { throw ReadingError("No followed online manga found in this backup.") }
    }

    func merge(into library: inout Library) {
        for entry in series where library.subscriptions?[entry.id] == nil { library.follow(entry) }
        library.mark(completed, read: true)
        library.starredChapters = (library.starredChapters ?? []).union(bookmarks)
        library.importedPages = (library.importedPages ?? [:]).merging(positions) { current, _ in current }
    }
}

extension LibraryModel {
    func importAndroidBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "tachibk") ?? .data, .gzip, .data]
        panel.prompt = "Review Backup"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importing = true
        Task {
            defer { importing = false }
            do {
                let backup = try await Task.detached { try AndroidBackup(file: url) }.value
                let alert = NSAlert()
                alert.messageText = "Merge \(backup.series.count) online series from Android?"
                alert.informativeText = "Adds missing series with notes and categories. Read marks and chapter bookmarks are combined. Your files and settings stay in place. Install matching sources and use Check for New Chapters to reconnect."
                alert.addButton(withTitle: "Merge")
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                backup.merge(into: &library)
                close()
                shelf = .library
                selectedSeries = nil
                query = ""
            } catch { self.error = error.localizedDescription }
        }
    }
}
