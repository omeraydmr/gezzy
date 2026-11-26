import XCTest
@testable import GezzyKit

final class AlbumMirrorTests: XCTestCase {
    let me = UUID(), other = UUID()

    func photo(_ owner: UUID, _ key: String) -> AlbumPhoto {
        AlbumPhoto(ownerID: owner, fileName: "\(key).jpg", takenAt: Date(timeIntervalSince1970: 0), sourceKey: key)
    }

    func testOwnPhotoInLibraryUsesExistingAsset() {
        XCTAssertEqual(AlbumMirror.source(for: photo(me, "k"), me: me, localIDBySourceKey: ["k": "LOCAL/1"]),
                       .existingAsset(localIdentifier: "LOCAL/1"))
    }

    func testOwnPhotoMissingFromLibraryUsesFile() {
        XCTAssertEqual(AlbumMirror.source(for: photo(me, "k"), me: me, localIDBySourceKey: [:]), .file(name: "k.jpg"))
    }

    func testOthersPhotoAlwaysUsesFile() {
        XCTAssertEqual(AlbumMirror.source(for: photo(other, "k"), me: me, localIDBySourceKey: ["k": "LOCAL/1"]),
                       .file(name: "k.jpg"))
    }

    func testPendingSkipsMirroredAndMissingFiles() {
        let a = photo(other, "a"), b = photo(other, "b"), c = photo(me, "c")
        let pending = AlbumMirror.pending(visible: [a, b, c], mirrored: [a.id], hasFile: { $0 != "b.jpg" })
        XCTAssertEqual(pending.map(\.sourceKey), ["c"])
    }

    func testAlbumTitle() {
        XCTAssertEqual(AlbumMirror.albumTitle(tripName: "Kopenhag"), "Gezzy · Kopenhag")
    }
}
