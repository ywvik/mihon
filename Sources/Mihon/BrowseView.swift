import SwiftUI

struct CatalogEntry: Identifiable {
    let title: String
    let url: URL
    var id: URL { url }
    var format: String?

    static func parse(_ data: Data, base: URL) throws -> [CatalogEntry] {
        guard data.count <= 12_000_000 else { throw ReadingError("Catalog exceeds 12 MB.") }
        let xml = try XMLDocument(data: data, options: .nodeLoadExternalEntitiesNever)
        guard let feed = xml.rootElement(), feed.localName == "feed" else { throw ReadingError("Expected an OPDS 1 catalog.") }
        var links = [CatalogEntry]()
        var seen = Set<URL>()
        func link(_ node: XMLElement, title: String) -> CatalogEntry? {
            guard let href = node.attribute(forName: "href")?.stringValue,
                  let url = URL(string: href, relativeTo: base)?.absoluteURL, url.scheme == "https" else { return nil }
            let type = node.attribute(forName: "type")?.stringValue ?? ""
            let rel = node.attribute(forName: "rel")?.stringValue ?? ""
            let formats = ["application/pdf": "pdf", "application/vnd.comicbook+zip": "cbz",
                           "application/x-cbz": "cbz", "application/zip": "zip",
                           "application/vnd.comicbook-rar": "cbr", "application/x-cbr": "cbr"]
            let ext = url.pathExtension.lowercased()
            let format = formats[type] ?? (Documents.books.contains(ext) ? ext : nil)
            guard format != nil || type.contains("atom+xml") || rel == "next" || rel == "subsection" else { return nil }
            return CatalogEntry(title: title, url: url, format: format)
        }
        for entry in feed.children?.compactMap({ $0 as? XMLElement }) ?? [] {
            if entry.localName == "entry" {
                let children = entry.children?.compactMap { $0 as? XMLElement } ?? []
                let title = children.first { $0.localName == "title" }?.stringValue ?? "Untitled"
                let options = children.filter { $0.localName == "link" }.compactMap { link($0, title: title) }
                if let item = options.first(where: { $0.format != nil }) ?? options.first,
                   seen.insert(item.url).inserted { links.append(item) }
            } else if entry.localName == "link", entry.attribute(forName: "rel")?.stringValue == "next",
                      let item = link(entry, title: "Next catalog page"), seen.insert(item.url).inserted {
                links.append(item)
            }
        }
        return links
    }
}

struct BrowseView: View {
    @Bindable var model: LibraryModel
    @State private var address = ""
    @State private var entries = [CatalogEntry]()
    @State private var path = [URL]()
    @State private var search = ""
    @State private var request: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button { model.shelf = .extensions } label: {
                Label("Browse extension sources", systemImage: "puzzlepiece.extension")
            }
            Text("Open a catalog or download a book").font(.title2.weight(.semibold))
            HStack {
                TextField("HTTPS URL for an OPDS 1 catalog, comic archive or PDF", text: $address)
                    .textFieldStyle(.roundedBorder).onSubmit { visit() }
                Button("Open") { visit() }.buttonStyle(.borderedProminent).disabled(request != nil)
                if request != nil {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { request?.cancel() }
                }
            }
            if path.isEmpty {
                Text("Downloads are saved on this Mac for offline reading. Catalogs are saved when you open them.")
                    .foregroundStyle(.secondary)
                if model.library.catalogs.isEmpty {
                    Button("Back to Library") { model.shelf = .library }
                } else {
                    List {
                        Section("Saved Catalogs") {
                            ForEach(model.library.catalogs, id: \.self) { url in
                                HStack {
                                    Button(url.absoluteString) { fetch(url) }.buttonStyle(.link)
                                    Spacer()
                                    Button("Remove") { model.library.catalogs.removeAll { $0 == url } }
                                }
                            }
                        }
                    }.listStyle(.inset)
                }
            } else {
                HStack {
                    Button("Back", systemImage: "chevron.left") {
                        if path.count > 1 { fetch(path[path.count - 2], back: true) }
                        else { path = []; address = ""; entries = [] }
                    }
                    TextField("Filter titles", text: $search).textFieldStyle(.roundedBorder)
                }
                let matches = entries.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
                List(matches) { entry in
                    HStack {
                        Text(entry.title)
                        Spacer()
                        if let saved = model.library.chapters.first(where: { $0.origin == entry.url }) {
                            Button("Read Offline") { model.open(saved.id) }
                        } else {
                            Button(entry.format.map { "Download \($0.uppercased())" } ?? "Browse") {
                                fetch(entry.url, format: entry.format, title: entry.title)
                            }
                        }
                    }.padding(.vertical, 5)
                }.listStyle(.inset)
                    .overlay {
                        if entries.isEmpty {
                            Text("No supported books or catalogs here.").foregroundStyle(.secondary)
                        } else if matches.isEmpty {
                            Button("Clear Filter") { search = "" }
                        }
                    }
            }
        }
        .frame(maxWidth: model.library.catalogs.isEmpty && path.isEmpty ? 500 : .infinity)
        .padding(24).onDisappear { request?.cancel() }
    }

    private func visit() {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https", url.host != nil else {
            model.error = "Enter a valid HTTPS address."
            return
        }
        let ext = url.pathExtension.lowercased()
        fetch(url, format: Documents.books.contains(ext) ? ext : nil)
    }

    private func fetch(_ url: URL, format: String? = nil, title: String? = nil, back: Bool = false) {
        guard request == nil else { return }
        request = Task {
            defer { request = nil }
            do {
                let (file, response) = try await URLSession.shared.download(from: url)
                defer { try? FileManager.default.removeItem(at: file) }
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let final = response.url, final.scheme == "https" else { throw ReadingError("This source is unavailable.") }
                if let format {
                    let directory = LibraryModel.home.appendingPathComponent("Downloads/\(UUID())", isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let name = (title ?? url.deletingPathExtension().lastPathComponent).replacingOccurrences(of: "/", with: "-")
                    let target = directory.appendingPathComponent(String(name.prefix(100))).appendingPathExtension(format)
                    try FileManager.default.moveItem(at: file, to: target)
                    model.add([target], origin: url)
                } else {
                    let results = try await Task.detached {
                        try CatalogEntry.parse(Data(contentsOf: file, options: .mappedIfSafe), base: final)
                    }.value
                    try Task.checkCancellation()
                    if path.isEmpty && !model.library.catalogs.contains(url) { model.library.catalogs.append(url) }
                    if back { path.removeLast() } else { path.append(url) }
                    address = url.absoluteString
                    search = ""
                    entries = results
                }
            } catch {
                if !Task.isCancelled { model.error = error.localizedDescription }
            }
        }
    }
}
