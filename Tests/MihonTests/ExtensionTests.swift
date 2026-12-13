import AppKit
import XCTest
@testable import Mihon

final class ExtensionTests: XCTestCase {
    @MainActor
    func testGlobalSearchKeepsMatchesWhenAnotherSourceFails() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureInventory.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let sources = try await api.inventory(refresh: false).sources.nodes
        var matches = [SourceMatches]()
        await api.search("River", sources: sources) { matches.append($0) }
        XCTAssertEqual(matches.count, 2)
        XCTAssertEqual(matches.flatMap(\.titles).map(\.title), ["Example"])
        XCTAssertEqual(matches.filter { $0.failure != nil }.map(\.id), ["2"])
    }

    func testResolveBackupFallsBackToPopularAndRejectsDifferentLinks() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureInventory.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let sources = try await api.inventory().sources.nodes
        let french = try XCTUnwrap(sources.last)
        let imported = OnlineManga(id: -1, title: "Example", author: nil, description: nil, sourceId: "2", url: "/two")
        let match = try await api.resolve(imported, in: french)
        XCTAssertEqual(match.id, 2)
        let different = OnlineManga(id: -1, title: "Example", author: nil, description: nil, sourceId: "2", url: "/three")
        do {
            _ = try await api.resolve(different, in: french)
            XCTFail("Resolved a different title with the same name")
        } catch { XCTAssertTrue(error.localizedDescription.contains("No exact match")) }
    }

    func testOnlyPopulatedExtensionTabsAppear() {
        typealias Tab = ExtensionCenter.Section
        XCTAssertEqual(Tab.available(hasSources: false, hasPackages: false), [.stores])
        XCTAssertEqual(Tab.available(hasSources: true, hasPackages: false), [.sources, .stores])
        XCTAssertEqual(Tab.available(hasSources: false, hasPackages: true), [.extensions, .stores])
        XCTAssertEqual(Tab.available(hasSources: true, hasPackages: true), [.sources, .extensions, .stores])
    }

    @MainActor
    func testBrowsingOneStoreDoesNotIncludeOtherRepositories() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureInventory.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let folder = try ScratchFolder()
        let center = ExtensionCenter(home: folder.url)
        try await center.reload(api)
        let first = try XCTUnwrap(center.stores.first)
        center.showExtensions(from: first)
        XCTAssertEqual(center.visibleSection, .extensions)
        XCTAssertEqual(center.catalog.map(\.id), ["example.first"])
        center.showExtensions()
        XCTAssertEqual(center.catalog.count, 2)
        center.showExtensions(from: first)
        center.section = .stores
        XCTAssertNil(center.selectedStore)
    }

    @MainActor
    func testInstalledPackageOwnsItsLanguagesAndRecoversAfterUnreadableResponse() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureInventory.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let folder = try ScratchFolder()
        let center = ExtensionCenter(home: folder.url)
        try await center.reload(api)
        let installed = try XCTUnwrap(center.packages.first(where: \.isInstalled))
        let other = try XCTUnwrap(center.packages.first { !$0.isInstalled })
        let languages = center.sources(for: installed)
        XCTAssertEqual(languages.map(\.lang), ["en", "fr"])
        XCTAssertTrue(center.sources(for: other).isEmpty)
        let english = try XCTUnwrap(languages.first)
        XCTAssertEqual(english.website?.host, "example.org")
        XCTAssertNil(languages.last?.website)
        try await center.loadTitles(api, source: english)
        XCTAssertTrue(center.sourceFailure?.contains("browser verification") == true)
        XCTAssertTrue(center.results.isEmpty)
        center.search = "Example"
        try await center.loadTitles(api, source: english)
        XCTAssertNil(center.sourceFailure)
        XCTAssertEqual(center.results.map(\.title), ["Example"])
    }

    func testStoreLinks() throws {
        let index = "https://example.org/store/index.min.json"
        XCTAssertEqual(try ExtensionStore.address("  \(index)\n"), index)
        XCTAssertEqual(try ExtensionStore.address("tachiyomi://add-repo?url=\(index)"), index)
        XCTAssertEqual(try ExtensionStore.address("mihon://extension-store?url=https%3A%2F%2Fexample.org%2Findex.pb"),
                       "https://example.org/index.pb")
        for invalid in ["file:///tmp/repo.json", "http://example.org", "https://user:secret@example.org",
                        "mihon://extension-store", "tachiyomi://unknown?url=\(index)"] {
            XCTAssertThrowsError(try ExtensionStore.address(invalid))
        }
    }

    @MainActor
    func testUnverifiedHelperIsNeverExtracted() async throws {
        let temp = try ScratchFolder()
        let runtime = ExtensionRuntime(home: temp.url)
        let invalid = temp.url.appendingPathComponent("unverified.tar.gz")
        try Data("truncated".utf8).write(to: invalid)
        do {
            try await runtime.unpack(invalid)
            XCTFail("Accepted a corrupted archive")
        } catch { XCTAssertTrue(error.localizedDescription.contains("checksum")) }
        XCTAssertFalse(runtime.installed)
    }

    func testStableChapterIdentityAndPath() throws {
        let manga = OnlineManga(id: 1, title: "../../series/", author: nil, description: nil, sourceId: "5", url: "/one")
        let chapter = OnlineChapter(id: 1, index: 5, name: "../chapter", pageCount: 2, scanlator: nil, url: "/a")
        let second = OnlineChapter(id: 99, index: 9, name: "New name", pageCount: 2, scanlator: nil, url: "/a")
        let temp = try ScratchFolder()
        let folder = manga.folder(in: temp.url, chapter: chapter)
        XCTAssertTrue(folder.standardizedFileURL.path.hasPrefix(temp.url.path + "/"))
        XCTAssertEqual(manga.origin(for: chapter), manga.origin(for: second))
        XCTAssertEqual(folder, manga.folder(in: temp.url, chapter: second))
    }

    func testPreferenceTypes() throws {
        let data = Data("""
        [{"type":"SwitchPreference","props":{"currentValue":true}},
         {"type":"ListPreference","props":{"defaultValue":"EN"}},
         {"type":"MultiSelectListPreference","props":{"currentValue":["en","ja"]}}]
        """.utf8)
        let prefs = try JSONDecoder().decode([SourcePreference].self, from: data)
        XCTAssertEqual(prefs.map(\.props.value), ["true", "EN", "[\"en\",\"ja\"]"])
    }

    func testExtensionLogosUseTheHelperAndRejectInvalidPackageNames() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixturePages.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let bytes = try await api.icon("example.first")
        XCTAssertNotNil(NSImage(data: bytes))
        for invalid in ["", "..", "../source/list", "https://example.org/icon"] {
            do {
                _ = try await api.icon(invalid)
                XCTFail("Accepted an invalid package identifier")
            } catch is ReadingError {}
        }
    }

    func testDownloadAndRetryPreserveOrder() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixturePages.self]
        let api = ExtensionAPI(port: 39702, password: "test", configuration: config)
        let folder = try ScratchFolder()
        let chapter = OnlineChapter(id: 1, index: 2, name: "One", pageCount: 4, scanlator: nil, url: "/one")
        let missing = try await api.download(chapter, manga: 1, folder: folder.url) { _ in }
        XCTAssertEqual(missing, 1)
        let doc = try Documents.load(folder.url)
        XCTAssertEqual(doc.pages.count, 4)
        XCTAssertEqual(doc.pages[1].file.pathExtension, "mihon-missing")
        XCTAssertNotNil(doc.pages[0].render(limit: 32))
        let modified = try doc.pages[0].file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let retried = try await api.download(chapter, manga: 2, folder: folder.url) { _ in }
        XCTAssertEqual(retried, 0)
        let complete = try Documents.load(folder.url)
        XCTAssertEqual(complete.pages.count, 4)
        XCTAssertEqual(complete.pages[1].file.pathExtension, "png")
        XCTAssertEqual(try complete.pages[0].file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, modified)
    }
}

private final class FixturePages: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let fail = url.path == "/api/v1/manga/1/chapter/2/page/1"
        let response = HTTPURLResponse(url: url, statusCode: fail ? 500 : 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !fail {
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 20, pixelsHigh: 30, bitsPerSample: 8,
                                          samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                          bytesPerRow: 0, bitsPerPixel: 0)!
            client?.urlProtocol(self, didLoad: bitmap.representation(using: .png, properties: [:])!)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class FixtureInventory: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let body = """
        {"data":{
          "extensionStores":{"nodes":[
            {"name":"First","indexUrl":"https://example.org/one","signingKey":"abc"},
            {"name":"Second","indexUrl":"https://example.org/two","signingKey":"def"}
          ]},
          "extensions":{"nodes":[
            {"name":"Example","pkgName":"example.first","versionName":"1","lang":"en","contentWarning":"SAFE",
             "storeIndexUrl":"https://example.org/one","isInstalled":true,"hasUpdate":false,"isObsolete":false},
            {"name":"Example","pkgName":"example.second","versionName":"1","lang":"en","contentWarning":"SAFE",
             "storeIndexUrl":"https://example.org/two","isInstalled":false,"hasUpdate":false,"isObsolete":false}
          ]},
          "sources":{"nodes":[
            {"id":"1","name":"Example","lang":"en","supportsLatest":false,"isConfigurable":true,
             "contentWarning":"SAFE","homeUrl":"https://example.org","package":{"pkgName":"example.first"}},
            {"id":"2","name":"Example","lang":"fr","supportsLatest":true,"isConfigurable":false,
             "contentWarning":"SAFE","homeUrl":"file:///tmp/example","package":{"pkgName":"example.first"}}
          ]}
        }}
        """
        let status: Int
        let data: String
        switch url.path {
        case "/api/graphql":
            status = 200
            data = body
        case "/api/v1/source/2/popular/1":
            status = 200
            data = #"{"mangaList":[{"id":2,"title":"Example","sourceId":"2","url":"/two"}],"hasNextPage":false}"#
        case "/api/v1/source/1/search":
            status = 200
            data = #"{"mangaList":[{"id":1,"title":"Example","sourceId":"1","url":"/one"}],"hasNextPage":false}"#
        default:
            status = 500
            data = "Expected start of the object '{', but had 'EOF' instead at path: $"
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(data.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
