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

    // MARK: Gezzy'nin oluşturduğu varlıklar (kopya önleme)

    func testRecordedCreatedAssetIsReusedForOthersPhoto() {
        let p = photo(other, "k")
        XCTAssertEqual(AlbumMirror.source(for: p, me: me, localIDBySourceKey: [:], createdByPhotoID: [p.id: "MADE/1"],
                                          assetExists: { _ in true }),
                       .existingAsset(localIdentifier: "MADE/1"))
    }

    func testRecordedCreatedAssetIsReusedForOwnPhotoMissingFromLibrary() {
        let p = photo(me, "k")
        XCTAssertEqual(AlbumMirror.source(for: p, me: me, localIDBySourceKey: [:], createdByPhotoID: [p.id: "MADE/1"],
                                          assetExists: { _ in true }),
                       .existingAsset(localIdentifier: "MADE/1"))
    }

    func testOwnLibraryAssetWinsOverRecordedCopy() {
        let p = photo(me, "k")
        XCTAssertEqual(AlbumMirror.source(for: p, me: me, localIDBySourceKey: ["k": "LOCAL/1"],
                                          createdByPhotoID: [p.id: "MADE/1"], assetExists: { _ in true }),
                       .existingAsset(localIdentifier: "LOCAL/1"))
    }

    func testRecordedAssetThatNoLongerFetchesFallsBackToFile() {
        let p = photo(other, "k")
        XCTAssertEqual(AlbumMirror.source(for: p, me: me, localIDBySourceKey: [:], createdByPhotoID: [p.id: "MADE/1"],
                                          assetExists: { _ in false }),
                       .file(name: "k.jpg"))
    }

    func testMissingOwnLibraryAssetFallsBackToRecordedCopyThenFile() {
        let p = photo(me, "k")
        XCTAssertEqual(AlbumMirror.source(for: p, me: me, localIDBySourceKey: ["k": "LOCAL/1"],
                                          createdByPhotoID: [p.id: "MADE/1"], assetExists: { $0 == "MADE/1" }),
                       .existingAsset(localIdentifier: "MADE/1"))
        XCTAssertEqual(AlbumMirror.source(for: p, me: me, localIDBySourceKey: ["k": "LOCAL/1"],
                                          createdByPhotoID: [:], assetExists: { _ in false }),
                       .file(name: "k.jpg"))
    }

    func testCandidateIdentifiersListsLibraryAndRecordedIDs() {
        let mine = photo(me, "a"), theirs = photo(other, "b"), plain = photo(other, "c")
        let ids = AlbumMirror.candidateIdentifiers(for: [mine, theirs, plain], me: me,
                                                   localIDBySourceKey: ["a": "LOCAL/a", "b": "LOCAL/b"],
                                                   createdByPhotoID: [theirs.id: "MADE/b", mine.id: "MADE/a"])
        XCTAssertEqual(Set(ids), ["LOCAL/a", "MADE/a", "MADE/b"])
    }
}
