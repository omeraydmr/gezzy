import XCTest
@testable import GezzyKit

final class RouteSharingTests: XCTestCase {
    func testNilChoiceIsOnExplicitNoStaysOff() {
        XCTAssertTrue(RouteSharing.isEnabled(storedChoice: nil))
        XCTAssertTrue(RouteSharing.isEnabled(storedChoice: "yes"))
        XCTAssertFalse(RouteSharing.isEnabled(storedChoice: "no"))
    }

    func testReportIDIsDeterministicPerTrip() {
        let trip = UUID()
        XCTAssertEqual(RouteSharing.reportID(for: trip), RouteSharing.reportID(for: trip))
        XCTAssertNotEqual(RouteSharing.reportID(for: trip), RouteSharing.reportID(for: UUID()))
    }

    func testReportIDIsUUIDVersion5WithRFC4122Variant() throws {
        let id = try XCTUnwrap(UUID(uuidString: RouteSharing.reportID(for: UUID())))
        XCTAssertEqual(id.uuid.6 >> 4, 5)
        XCTAssertEqual(id.uuid.8 & 0xC0, 0x80)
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
