import Foundation
import ImageIO
import UniformTypeIdentifiers

extension ExtensionAPI {
    func download(_ chapter: OnlineChapter, manga: Int, folder: URL,
                  progress: @MainActor @Sendable (Int) -> Void) async throws -> Int {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = try Documents.contents(folder)
        let existing = Set(files.filter { Documents.images.contains($0.pathExtension) }
            .map { $0.deletingPathExtension().lastPathComponent })
        let failures = try await withThrowingTaskGroup(of: Bool.self) { group in
            var failed = 0
            var done = 0
            for index in 0..<chapter.pageCount {
                try Task.checkCancellation()
                if index >= 3, let success = try await group.next() {
                    if !success { failed += 1 }
                    done += 1
                    await progress(done)
                }
                group.addTask {
                    let name = String(format: "%06d", index + 1)
                    if existing.contains(name) { return true }
                    let base = folder.appendingPathComponent(name)
                    let marker = base.appendingPathExtension("mihon-missing")
                    let image: Data
                    let ext: String
                    do {
                        image = try await page(manga, chapter: chapter.index, index: index)
                        guard let source = CGImageSourceCreateWithData(image as CFData, nil),
                              let type = CGImageSourceGetType(source),
                              let suffix = UTType(type as String)?.preferredFilenameExtension,
                              Documents.images.contains(suffix) else {
                            throw ReadingError("Unsupported page format.")
                        }
                        ext = suffix
                    } catch {
                        try Task.checkCancellation()
                        try Data().write(to: marker, options: .atomic)
                        return false
                    }
                    try image.write(to: base.appendingPathExtension(ext), options: .atomic)
                    try? FileManager.default.removeItem(at: marker)
                    return true
                }
            }
            for try await success in group {
                if !success { failed += 1 }
                done += 1
                await progress(done)
            }
            return failed
        }
        guard failures < chapter.pageCount else {
            throw ReadingError("The extension could not load any pages. Check the source and its settings, then retry.")
        }
        return failures
    }
}
