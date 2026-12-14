import Foundation
import XCTest
@testable import Mihon

final class TrackingTests: XCTestCase {
    private let manga = OnlineManga(id: 3, title: "Blue", author: nil, description: nil, sourceId: "8", url: "/blue")

    private var api: ExtensionAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [TrackerFixture.self]
        return ExtensionAPI(port: 39702, password: "fixture", configuration: config)
    }

    func testTrackingRejectsReassignedHelperIDs() async throws {
        let other = OnlineManga(id: 3, title: "Blue", author: nil, description: nil, sourceId: "7", url: "/blue")
        do {
            _ = try await api.tracking(other)
            XCTFail("A new source must be matched before linking a tracker")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Refresh")) }
    }

    func testTrackerRecordAndChapterRange() async throws {
        let (services, records) = try await api.tracking(manga)
        let service = try XCTUnwrap(services.first)
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(service.authorization?.host, "example.org")
        XCTAssertEqual(record.trackerId, service.id)
        let results = try await api.searchTracker(service, title: manga.title)
        let match = try XCTUnwrap(results.first)
        XCTAssertEqual(match.remoteId, "124")
        try await api.linkTracker(service.id, manga: manga.id, match: match)
        try await api.updateTracker(record, chapter: 2.5, status: 1, score: "5")
        for invalid in [-1.0, 6.0, .nan, .infinity] {
            do {
                try await api.updateTracker(record, chapter: invalid, status: 1, score: "5")
                XCTFail("Invalid chapter accepted")
            } catch { XCTAssertTrue(error.localizedDescription.contains("within the series")) }
        }
    }

    func testDeclinedLoginDoesNotExposeAccountDetails() async throws {
        let (services, _) = try await api.tracking(manga)
        for tracker in services {
            do {
                try await api.signIn(tracker, username: "fixture", secret: "private-value")
                XCTFail("A failed login should be reported")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("Sign-in failed"))
                XCTAssertFalse(error.localizedDescription.contains("private-value"))
            }
        }
    }
}

private final class TrackerFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let json = """
        {"data":{
          "trackers":{"nodes":[
            {"id":1,"name":"Example","isLoggedIn":true,"authUrl":"https://example.org/login",
             "isTokenExpired":false,"scores":["5"],"statuses":[{"name":"Reading","value":1}]},
            {"id":3,"name":"Password","isLoggedIn":false,"isTokenExpired":false,"scores":[],"statuses":[]}
          ]},
          "manga":{"sourceId":"8","url":"/blue","trackRecords":{"nodes":[
            {"id":9,"trackerId":1,"title":"Blue","lastChapterRead":2,"totalChapters":5,"status":1,"displayScore":"5"}
          ]}},
          "searchTracker":{"trackSearches":[{"remoteId":"124","title":"Blue","totalChapters":5}]},
          "loginTrackerOAuth":{"isLoggedIn":false},"loginTrackerCredentials":{"isLoggedIn":false},
          "bindTrack":{"clientMutationId":null},"updateTrack":{"clientMutationId":null}
        }}
        """
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
