import Foundation
import ImageIO
import UniformTypeIdentifiers

extension ExtensionAPI {
    func download(_ chapter: OnlineChapter, manga: Int, folder: URL, start: Int = 0,
                  retryStart: Bool = false,
                  pageReady: @MainActor @Sendable (Int, Page) -> Int? = { _, _ in nil },
                  progress: @MainActor @Sendable (Int) -> Void) async throws -> Int {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = try Documents.contents(folder)
        var existing = [String: URL]()
        for file in files where Documents.images.contains(file.pathExtension) {
            existing[file.deletingPathExtension().lastPathComponent] = file
        }
        let order = Array(start..<chapter.pageCount) + (0..<start).reversed()
        let filesByName = existing
        @Sendable func fetch(_ index: Int) async throws -> (Int, Page) {
            try Task.checkCancellation()
            let name = String(format: "%06d", index + 1)
            if !(retryStart && index == start), let cached = filesByName[name], let saved = Page.image(cached) {
                return (index, saved)
            }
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
                return (index, Page.placeholder(marker))
            }
            let file = base.appendingPathExtension(ext)
            try image.write(to: file, options: .atomic)
            guard let saved = Page.image(file) else {
                try FileManager.default.removeItem(at: file)
                try Data().write(to: marker, options: .atomic)
                return (index, Page.placeholder(marker))
            }
            try? FileManager.default.removeItem(at: marker)
            return (index, saved)
        }

        let failures = try await withThrowingTaskGroup(of: (Int, Page).self) { group in
            var failed = 0
            var done = 0
            var scheduled = Set(order.prefix(3))
            var indices = order.dropFirst(3).makeIterator()
            for index in order.prefix(3) {
                group.addTask { try await fetch(index) }
            }
            while let (position, result) = try await group.next() {
                try Task.checkCancellation()
                if result.isMissing { failed += 1 }
                done += 1
                let requested = await pageReady(position, result)
                if let requested, scheduled.insert(requested).inserted {
                    group.addTask { try await fetch(requested) }
                } else {
                    while let index = indices.next() {
                        guard scheduled.insert(index).inserted else { continue }
                        group.addTask { try await fetch(index) }
                        break
                    }
                }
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

@MainActor
final class ChapterStream {
    let chapter: Chapter
    private(set) var book: Document
    private var remaining: Int
    private(set) var presented = false

    init(_ chapter: Chapter) {
        self.chapter = chapter
        remaining = chapter.count
        book = Document(pages: Page.slots(in: chapter.url, count: chapter.count, pending: true))
    }

    var hasReadyPage: Bool { remaining < chapter.count }

    func receive(_ page: Page, at index: Int, in model: LibraryModel) {
        book.replace(page, at: index)
        if !page.isMissing { remaining -= 1 }
        if presented {
            if model.active == chapter.id { model.document = book }
        } else if model.stream === self || model.chapterRequest(for: chapter) != nil {
            presentIfReady(in: model)
        }
        model.streamDidUpdate(self)
    }

    func adoptIntoReader(in model: LibraryModel) {
        guard !presented else { return }
        presented = true
        var item = chapter
        item.missingPages = remaining == 0 ? nil : remaining
        model.library.add([item])
        if let origin = item.origin { model.library.importedPages?.removeValue(forKey: origin) }
        model.seriesDetail = nil
    }

    func presentIfReady(in model: LibraryModel) {
        let request = model.chapterRequest(for: chapter)
        let start = request?.startPage(for: chapter) ?? chapter.page
        guard !presented, !book.pages[start].pending, hasReadyPage else { return }
        adoptIntoReader(in: model)
        model.open(chapter.id, at: request?.previous == true ? Int.max : start, continuing: request?.previous == false)
    }

    func finish(in model: LibraryModel) {
        if remaining > 0 {
            for index in book.pages.indices where book.pages[index].pending {
                book.replace(Page.placeholder(book.pages[index].file), at: index)
            }
            if presented && model.active == chapter.id { model.document = book }
        }
        guard presented else { return }
        model.edit(chapter.id) { $0.missingPages = remaining == 0 ? nil : remaining }
        if model.active == chapter.id { model.markLastSpread() }
    }
}
