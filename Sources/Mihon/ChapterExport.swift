import AppKit
import UniformTypeIdentifiers

extension Chapter {
    func exportArchive(to destination: URL) throws {
        let files = try Documents.contents(url).filter { file in
            let name = file.deletingPathExtension().lastPathComponent
            return name.count == 6 && name.allSatisfy(\.isNumber)
                && Documents.images.contains(file.pathExtension.lowercased())
        }
        guard missingPages == nil, !files.isEmpty, files.count == count else {
            throw ReadingError("Some pages are missing. Retry the download before exporting this chapter.")
        }
        let temporary = try ScratchFolder()
        defer { withExtendedLifetime(temporary) {} }
        let archive = temporary.url.appendingPathComponent("Chapter.zip")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = url
        zip.arguments = ["-qX", archive.path] + files.map(\.lastPathComponent)
        try zip.run()
        zip.waitUntilExit()
        guard zip.terminationStatus == 0 else { throw ReadingError("The chapter couldn’t be archived.") }
        try Data(contentsOf: archive, options: .mappedIfSafe).write(to: destination, options: .atomic)
    }
}

extension LibraryModel {
    func exportArchive(_ item: Chapter) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.title.replacingOccurrences(of: "/", with: "-") + ".cbz"
        if let type = UTType(filenameExtension: "cbz") { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        Task {
            do {
                try await Task.detached { try item.exportArchive(to: destination) }.value
                status = "Exported \(destination.lastPathComponent)"
            } catch { self.error = error.localizedDescription }
        }
    }
}
