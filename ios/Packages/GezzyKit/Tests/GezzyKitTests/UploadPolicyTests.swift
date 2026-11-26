import XCTest
@testable import GezzyKit

final class UploadPolicyTests: XCTestCase {
    func testTripOverrideWins() {
        XCTAssertEqual(UploadPolicy.network(global: .wifiOnly, override: nil), .wifiOnly)
        XCTAssertEqual(UploadPolicy.network(global: .wifiOnly, override: .wifiAndCellular), .wifiAndCellular)
        XCTAssertEqual(UploadPolicy.network(global: .wifiAndCellular, override: .wifiOnly), .wifiOnly)
    }

    func testCanStart() {
        XCTAssertTrue(UploadPolicy.canStart(.wifiOnly, onWiFi: true, hasNetwork: true))
        XCTAssertFalse(UploadPolicy.canStart(.wifiOnly, onWiFi: false, hasNetwork: true))
        XCTAssertTrue(UploadPolicy.canStart(.wifiAndCellular, onWiFi: false, hasNetwork: true))
        XCTAssertFalse(UploadPolicy.canStart(.wifiAndCellular, onWiFi: false, hasNetwork: false))
        XCTAssertTrue(UploadNetwork.wifiAndCellular.allowsCellular)
        XCTAssertFalse(UploadNetwork.wifiOnly.allowsCellular)
    }

    func testRecordNameRoundTrip() {
        XCTAssertEqual(AlbumUploadQueue.recordName(for: "a.jpg"), "album-a.jpg")
        XCTAssertEqual(AlbumUploadQueue.fileName(fromRecordName: "album-a.jpg"), "a.jpg")
        XCTAssertNil(AlbumUploadQueue.fileName(fromRecordName: "receipt-a.jpg"))
    }

    func testPendingOnlyMineNotUploadedNotInFlight() {
        let me = UUID(), other = UUID()
        let photos = ["a", "b", "c", "d"].map { key in
            AlbumPhoto(ownerID: key == "d" ? other : me, fileName: "\(key).jpg", takenAt: .now, sourceKey: key)
        }
        let pending = AlbumUploadQueue.pending(photos, me: me, uploaded: ["album-a.jpg"], inFlight: ["album-b.jpg"])
        XCTAssertEqual(pending.map(\.fileName), ["c.jpg"])
    }

    func testScanWindow() {
        let cal = TestCalendar.calendar
        let start = TestCalendar.date(2026, 11, 19), end = TestCalendar.date(2026, 11, 22)
        XCTAssertFalse(AlbumUploadQueue.isScanWindow(start: start, end: end, now: TestCalendar.date(2026, 11, 18), calendar: cal))
        XCTAssertTrue(AlbumUploadQueue.isScanWindow(start: start, end: end, now: TestCalendar.date(2026, 11, 19, 1), calendar: cal))
        XCTAssertTrue(AlbumUploadQueue.isScanWindow(start: start, end: end, now: TestCalendar.date(2026, 11, 29, 23), calendar: cal))
        XCTAssertFalse(AlbumUploadQueue.isScanWindow(start: start, end: end, now: TestCalendar.date(2026, 11, 30, 1), calendar: cal))
    }
}
