import XCTest
@testable import GezzyKit

final class RouteSharingTests: XCTestCase {
    func testNilChoiceIsOnExplicitNoStaysOff() {
        XCTAssertTrue(RouteSharing.isEnabled(storedChoice: nil))
        XCTAssertTrue(RouteSharing.isEnabled(storedChoice: "yes"))
        XCTAssertFalse(RouteSharing.isEnabled(storedChoice: "no"))
    }

    private func decode(_ json: String) throws -> RouteReportState {
        try JSONDecoder().decode(RouteReportState.self, from: Data(json.utf8))
    }

    func testLegacySkippedPremiumBecomesPending() throws {
        XCTAssertEqual(try decode(#"{"skippedPremium":{}}"#), .pending(lastAttempt: nil))
    }

    func testDecodesSynthesizedFormat() throws {
        XCTAssertEqual(try decode(#"{"sent":{}}"#), .sent)
        XCTAssertEqual(try decode(#"{"rejected":{}}"#), .rejected)
        XCTAssertEqual(try decode(#"{"withdrawn":{}}"#), .withdrawn)
        XCTAssertEqual(try decode(#"{"pending":{}}"#), .pending(lastAttempt: nil))
        XCTAssertEqual(try decode(#"{"pending":{"lastAttempt":100}}"#), .pending(lastAttempt: Date(timeIntervalSinceReferenceDate: 100)))
    }

    func testRoundTrip() throws {
        for state in [RouteReportState.sent, .rejected, .withdrawn, .pending(lastAttempt: nil),
                      .pending(lastAttempt: Date(timeIntervalSinceReferenceDate: 42))] {
            let data = try JSONEncoder().encode(state)
            XCTAssertEqual(try JSONDecoder().decode(RouteReportState.self, from: data), state)
        }
    }

    func testUnknownThrows() {
        XCTAssertThrowsError(try decode(#"{"other":{}}"#))
    }
}
