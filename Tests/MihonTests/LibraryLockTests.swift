import XCTest
@testable import Mihon

final class LibraryLockTests: XCTestCase {
    @MainActor
    func testLockAppliesAtLaunchAndSettingsCannotBypassIt() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let privacy = LibraryLock(defaults: defaults)
        privacy.lock()
        XCTAssertFalse(privacy.locked)
        privacy.setEnabled(true)
        if !privacy.enabled {
            XCTAssertNotNil(privacy.message)
            XCTAssertFalse(privacy.locked)
            return
        }
        XCTAssertFalse(privacy.locked)
        XCTAssertTrue(LibraryLock(defaults: defaults).locked)
        privacy.setEnabled(false)
        XCTAssertFalse(LibraryLock(defaults: defaults).locked)
        privacy.setEnabled(true)
        privacy.lock()
        privacy.setEnabled(false)
        XCTAssertTrue(privacy.locked)
        XCTAssertTrue(LibraryLock(defaults: defaults).locked)
    }
}
