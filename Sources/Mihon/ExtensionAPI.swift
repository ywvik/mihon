import Foundation

private func externalLink(_ value: String?) -> URL? {
    guard let value, let url = URL(string: value), url.scheme == "https",
          let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
    return url
}

struct ExtensionStore: Decodable, Identifiable {
    static let keiyoushiIndex = "https://github.com/keiyoushi/extensions/raw/repo/index.pb"

    let name: String
    let indexUrl: String
    let signingKey: String
    let contactWebsite: String?
    let contactDiscord: String?

    var id: String { indexUrl }
    var website: URL? { externalLink(contactWebsite) }
    var discord: URL? { externalLink(contactDiscord) }

    static func address(_ input: String) throws -> String {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let link = URLComponents(string: text),
           (link.scheme == "tachiyomi" && link.host == "add-repo") ||
           (link.scheme == "mihon" && link.host == "extension-store") {
            text = link.queryItems?.first { $0.name == "url" }?.value ?? ""
        }
        guard let url = externalLink(text) else {
            throw ReadingError("Paste the HTTPS index URL from an extension repository you trust.")
        }
        return url.absoluteString
    }
}

struct SourceExtension: Identifiable, Decodable {
    let name: String
    let pkgName: String
    let versionName: String
    let lang: String
    let storeIndexUrl: String?
    let apkUrl: String?
    let jarUrl: String?

    func matchesAPK(_ file: URL) -> Bool {
        guard file.pathExtension.lowercased() == "apk", let apkUrl, let jarUrl,
              URL(string: jarUrl)?.scheme == "https" else { return false }
        return URL(string: apkUrl)?.lastPathComponent == file.lastPathComponent
    }
    let contentWarning: String
    let isInstalled: Bool
    let hasUpdate: Bool
    let isObsolete: Bool
    var id: String { pkgName }
}

struct MangaSource: Identifiable, Decodable {
    struct Package: Decodable { let pkgName: String }
    let id: String
    let name: String
    let lang: String
    let supportsLatest: Bool
    let isConfigurable: Bool
    let contentWarning: String
    let package: Package
    let homeUrl: String?

    var website: URL? { externalLink(homeUrl) }

    func browseFailure(_ problem: Error) -> String {
        let message = problem.localizedDescription
        if problem is DecodingError || message.contains("JSON input:") || message.contains("Expected start of") {
            return "The site didn’t return a readable catalog. It may require browser verification or a sign-in."
        }
        return message
    }
}

struct OnlineManga: Identifiable, Codable {
    let id: Int
    let title: String
    let author: String?
    let description: String?
    let sourceId: String
    let url: String
    var artist: String? = nil
    var status: String? = nil
    var genre: [String]? = nil
    var realUrl: String? = nil

    var statusLabel: String? {
        switch status?.uppercased() {
        case "ONGOING": "Ongoing"
        case "COMPLETED": "Completed"
        case "LICENSED": "Licensed"
        case "PUBLISHING_FINISHED": "Publishing finished"
        case "CANCELLED": "Cancelled"
        case "ON_HIATUS": "On hiatus"
        default: nil
        }
    }

    var statusSymbol: String {
        switch status?.uppercased() {
        case "ONGOING": "clock"
        case "COMPLETED": "checkmark.circle"
        case "LICENSED": "doc.text"
        case "PUBLISHING_FINISHED": "checkmark.seal"
        case "CANCELLED": "xmark.circle"
        case "ON_HIATUS": "pause.circle"
        default: "questionmark.circle"
        }
    }

    var webURL: URL? {
        guard let realUrl, let parsed = URL(string: realUrl),
              ["http", "https"].contains(parsed.scheme?.lowercased()) else { return nil }
        return parsed
    }
}

struct OnlineChapter: Identifiable, Codable {
    let id: Int
    let index: Int
    let name: String
    let pageCount: Int
    let scanlator: String?
    let url: String
    var chapterNumber: Double?
    var uploadDate: Int64?
}

struct MangaResults: Decodable {
    let mangaList: [OnlineManga]
    let hasNextPage: Bool
}

struct ExtensionInventory: Decodable {
    struct Nodes<T: Decodable>: Decodable { let nodes: [T] }
    let extensions: Nodes<SourceExtension>
    let extensionStores: Nodes<ExtensionStore>
    let sources: Nodes<MangaSource>
}

struct ExtensionAPI {
    private let base: URL
    private let authorization: String
    private let session: URLSession

    init(port: Int, password: String, configuration: URLSessionConfiguration = .ephemeral) {
        base = URL(string: "http://127.0.0.1:\(port)/api/")!
        authorization = "Basic " + Data("mihon:\(password)".utf8).base64EncodedString()
        let config = configuration
        config.urlCache = nil
        config.timeoutIntervalForRequest = 90
        session = URLSession(configuration: config)
    }

    private func request(_ path: String, query: [URLQueryItem] = [], body: Data? = nil,
                         type: String = "application/json") async throws -> Data {
        var url = base.appendingPathComponent(path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue(type, forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let message = String(decoding: data.prefix(240), as: UTF8.self)
            throw ReadingError(message.isEmpty ? "The extension helper could not complete this request." : message)
        }
        return data
    }

    func graph(_ query: String, variables: [String: String] = [:]) async throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let data = try await request("graphql", body: body)
        struct Problem: Decodable {
            struct Detail: Decodable { let message: String }
            let errors: [Detail]?
        }
        if let message = try JSONDecoder().decode(Problem.self, from: data).errors?.first?.message {
            throw ReadingError(message)
        }
        return data
    }

    func inventory(refresh: Bool = false) async throws -> ExtensionInventory {
        if refresh { _ = try await graph("mutation { fetchExtensions(input:{}) { extensionStores { name } } }") }
        let data = try await graph("""
            { extensionStores { nodes { name indexUrl signingKey contactWebsite contactDiscord } }
              sources { nodes { id name lang supportsLatest isConfigurable contentWarning homeUrl package: extension { pkgName } } }
              extensions { nodes { name pkgName versionName lang contentWarning storeIndexUrl apkUrl jarUrl isInstalled hasUpdate isObsolete } } }
            """)
        struct Result: Decodable { let data: ExtensionInventory }
        return try JSONDecoder().decode(Result.self, from: data).data
    }

    func changeStore(_ address: String, add: Bool) async throws {
        let action = add ? "addExtensionStore" : "removeExtensionStore"
        _ = try await graph("mutation($url:String!){\(action)(input:{indexUrl:$url}){clientMutationId}}",
                            variables: ["url": address])
    }

    enum Action: String {
        case install, update, uninstall
    }

    func changeExtension(_ item: SourceExtension, action: Action) async throws {
        _ = try await graph("""
            mutation($id:String!){updateExtension(input:{id:$id,patch:{\(action.rawValue):true}}){clientMutationId}}
            """, variables: ["id": item.id])
    }

    func installFile(_ file: URL) async throws {
        let ext = file.pathExtension.lowercased()
        guard ["apk", "jar"].contains(ext),
              let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 100_000_000 else {
            throw ReadingError("Choose an APK or JAR extension smaller than 100 MB.")
        }
        let boundary = UUID().uuidString
        let name = UUID().uuidString + "." + ext
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8)
        body.append(try Data(contentsOf: file))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        _ = try await request("v1/extension/install", body: body, type: "multipart/form-data; boundary=\(boundary)")
    }

    func checkConnection() async throws {
        _ = try await request("v1/source/list")
    }

    func icon(_ package: String) async throws -> Data {
        guard !package.isEmpty, package != ".", package != "..",
              package.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" }) else {
            throw ReadingError("Invalid extension identifier.")
        }
        return try await request("v1/extension/icon/\(package)")
    }

    func manga(source: MangaSource, query: String, latest: Bool, page: Int) async throws -> MangaResults {
        let path = "v1/source/\(source.id)/"
        let data: Data
        if query.isEmpty {
            data = try await request(path + (latest ? "latest" : "popular") + "/\(page)")
        } else {
            data = try await request(path + "search", query: [
                URLQueryItem(name: "searchTerm", value: query), URLQueryItem(name: "pageNum", value: String(page)),
            ])
        }
        return try JSONDecoder().decode(MangaResults.self, from: data)
    }

    func thumbnail(_ id: Int) async throws -> Data { try await request("v1/manga/\(id)/thumbnail") }

    func storedManga(title: String, key: String) async throws -> OnlineManga? {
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

    func resolve(_ imported: OnlineManga, in source: MangaSource) async throws -> OnlineManga {
        // Some single-series extensions implement only the popular feed.
        let search = try? await manga(source: source, query: imported.title, latest: false, page: 1)
        try Task.checkCancellation()
        if let match = search?.mangaList.first(where: { $0.seriesKey == imported.seriesKey }) { return match }
        let popular = try await manga(source: source, query: "", latest: false, page: 1)
        guard let found = popular.mangaList.first(where: { $0.seriesKey == imported.seriesKey }) else {
            throw ReadingError("No exact match. Choose Change Source to reconnect manually.")
        }
        return found
    }

    func mangaDetail(_ id: Int, onlineFetch: Bool = true) async throws -> OnlineManga {
        let data = try await request("v1/manga/\(id)", query: [.init(name: "onlineFetch", value: String(onlineFetch))])
        return try JSONDecoder().decode(OnlineManga.self, from: data)
    }

    func refresh(_ manga: OnlineManga) async throws -> [OnlineChapter] {
        let data = try await request("v1/manga/\(manga.id)")
        let current = try JSONDecoder().decode(OnlineManga.self, from: data)
        guard current.seriesKey == manga.seriesKey else {
            throw ReadingError("The source has changed. Find this series again in Extensions.")
        }
        return try await chapters(manga.id)
    }

    func chapters(_ id: Int, onlineFetch: Bool = true) async throws -> [OnlineChapter] {
        let data = try await request("v1/manga/\(id)/chapters", query: [.init(name: "onlineFetch", value: String(onlineFetch))])
        return try JSONDecoder().decode([OnlineChapter].self, from: data)
    }

    func chapter(_ manga: Int, index: Int) async throws -> OnlineChapter {
        let data = try await request("v1/manga/\(manga)/chapter/\(index)")
        return try JSONDecoder().decode(OnlineChapter.self, from: data)
    }

    func page(_ manga: Int, chapter: Int, index: Int) async throws -> Data {
        try await request("v1/manga/\(manga)/chapter/\(chapter)/page/\(index)")
    }

    func preferences(_ source: MangaSource) async throws -> [SourcePreference] {
        let data = try await request("v1/source/\(source.id)/preferences")
        return try JSONDecoder().decode([SourcePreference].self, from: data)
    }

    func changePreference(_ source: MangaSource, position: Int, value: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["position": position, "value": value])
        _ = try await request("v1/source/\(source.id)/preferences", body: body)
    }
}
