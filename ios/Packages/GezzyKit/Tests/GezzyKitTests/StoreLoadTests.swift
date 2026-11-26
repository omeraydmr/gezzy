import XCTest
@testable import GezzyKit

final class StoreLoadTests: XCTestCase {
    func testLockedFileIsUnreadableNotMissing() {
        XCTAssertEqual(StoreLoadState.classify(readSucceeded: false, fileExists: true), .unreadable)
        XCTAssertEqual(StoreLoadState.classify(readSucceeded: false, fileExists: false), .missing)
        XCTAssertEqual(StoreLoadState.classify(readSucceeded: true, fileExists: true), .loaded)
        XCTAssertFalse(StoreLoadState.unreadable.allowsWrites)
        XCTAssertTrue(StoreLoadState.missing.allowsWrites)
        XCTAssertTrue(StoreLoadState.loaded.allowsWrites)
    }
}
