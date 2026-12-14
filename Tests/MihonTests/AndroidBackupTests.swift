import XCTest
@testable import Mihon

final class AndroidBackupTests: XCTestCase {
    func testCompressedAndRawBackupsMergeWithoutReplacingNotes() throws {
        let folder = try ScratchFolder()
        let file = folder.url.appendingPathComponent("example.tachibk")
        let samples = [
            "CjYIexIGL3JpdmVyGgVSaXZlcoIBFwoEL29uZRIJRXBpc29kZSAxIAEoATADiAEC8gYFTm90ZXMSCAoEVGVzdBACqgYKCgZTYW1wbGUQew==",
            "H4sIAAAAAAAC/+My46gWYtMvyixLLZJiDQJRTYziXCz6+XmpQpyuBZnF+SmpCoYKjBqMBswdjEyf2Fj98ktSi4U4uFhCUotLBJhWsXFxsQUn5hbkpApUAwC8ftsVTwAAAA==",
        ]
        for sample in samples {
            let bytes = try XCTUnwrap(Data(base64Encoded: sample))
            try bytes.write(to: file)
            let backup = try AndroidBackup(file: file)
            var library = Library()
            backup.merge(into: &library)
            let entry = try XCTUnwrap(library.following.first)
            XCTAssertEqual(entry.manga.title, "River")
            XCTAssertEqual(entry.source, "Sample")
            XCTAssertEqual(entry.notes, "Notes")
            XCTAssertEqual(entry.categories, ["Test"])
            let origin = entry.manga.origin(for: try XCTUnwrap(entry.chapters.first))
            XCTAssertEqual(library.onlineRead, [origin])
            XCTAssertEqual(library.starredChapters, [origin])
            XCTAssertEqual(library.importedPages?[origin], 3)
            library.subscriptions?[entry.id]?.notes = "Edited"
            backup.merge(into: &library)
            XCTAssertEqual(library.following.count, 1)
            XCTAssertEqual(library.following.first?.notes, "Edited")
            try bytes.dropLast().write(to: file)
            XCTAssertThrowsError(try AndroidBackup(file: file))
        }
    }

    func testChapterDetailsFromLegacyAndCurrentFields() throws {
        let sample = "CmYIARIBbRoBTYIBGQoCL0ESAUFAgODyqqczTQAAoD8aBFRlYW2CASQKAi9CEgFCQIDg8qqnM00AAEBAegMzLjWCAQNPbmWCAQNUd2+CARgKAi9DEgFDQIDg8qqnM00AAMB/egNpbmY="
        let backup = try AndroidBackup(data: XCTUnwrap(Data(base64Encoded: sample)))
        let chapters = try XCTUnwrap(backup.series.first?.chapters)
        XCTAssertEqual(chapters.map(\.number), [1.25, 3.5, nil])
        XCTAssertEqual(chapters.map(\.scanlator), ["Team", "One, Two", nil])
        XCTAssertEqual(chapters.first?.uploaded, Date(timeIntervalSince1970: 1_762_905_600))
        var library = Library()
        backup.merge(into: &library)
        XCTAssertNoThrow(try library.backup())
        XCTAssertThrowsError(try AndroidBackup(data: Data([13, 1, 2, 3])))
    }

    func testInvalidAndEmptyBackupsAreRejected() {
        for data in [Data(), Data([10, 255]), Data(repeating: 255, count: 12), Data([9, 0])] {
            XCTAssertThrowsError(try AndroidBackup(data: data))
        }
    }
}
