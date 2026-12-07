import XCTest
@testable import GezzyKit

final class AlbumPreparationTests: XCTestCase {
    func testShortExpiryIgnoredWhileBackgroundTaskOwnsTrip() {
        XCTAssertFalse(AlbumPreparation.shouldStop(stopRequested: false, shortBackgroundExpired: true, ownedByBackgroundTask: true))
        XCTAssertTrue(AlbumPreparation.shouldStop(stopRequested: false, shortBackgroundExpired: true, ownedByBackgroundTask: false))
        XCTAssertTrue(AlbumPreparation.shouldStop(stopRequested: true, shortBackgroundExpired: false, ownedByBackgroundTask: true))
        XCTAssertFalse(AlbumPreparation.shouldStop(stopRequested: false, shortBackgroundExpired: false, ownedByBackgroundTask: false))
    }

    func testNetworkFetchFollowsUploadPolicy() {
        XCTAssertFalse(AlbumPreparation.allowsNetworkFetch(.wifiOnly, onWiFi: false, hasNetwork: true))
        XCTAssertTrue(AlbumPreparation.allowsNetworkFetch(.wifiOnly, onWiFi: true, hasNetwork: true))
        XCTAssertTrue(AlbumPreparation.allowsNetworkFetch(.wifiAndCellular, onWiFi: false, hasNetwork: true))
        XCTAssertFalse(AlbumPreparation.allowsNetworkFetch(.wifiAndCellular, onWiFi: false, hasNetwork: false))
    }

    func testProgressUnits() {
        XCTAssertTrue(AlbumPreparation.progressUnits(done: 0, total: 0) == (0, 0))
        XCTAssertTrue(AlbumPreparation.progressUnits(done: 3, total: 10) == (3, 10))
        XCTAssertTrue(AlbumPreparation.progressUnits(done: 12, total: 10) == (10, 10))
    }
}
