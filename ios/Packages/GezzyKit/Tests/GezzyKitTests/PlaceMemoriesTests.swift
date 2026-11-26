import XCTest
@testable import GezzyKit

final class PlaceMemoriesTests: XCTestCase {
    let cal = TestCalendar.calendar
    lazy var day19 = cal.startOfDay(for: TestCalendar.date(2026, 11, 19))
    lazy var day20 = cal.startOfDay(for: TestCalendar.date(2026, 11, 20))
    let nyhavn = Coordinate(latitude: 55.6798, longitude: 12.5914)
    let farAway = Coordinate(latitude: 55.70, longitude: 12.60)

    func moment(_ ids: [String], day: Date, stop: Stop? = nil, center: Coordinate? = nil) -> PhotoClusterer.Moment {
        var m = PhotoClusterer.Moment(photoIDs: ids, start: day.addingTimeInterval(36000), end: day.addingTimeInterval(37000),
                                      center: center ?? stop?.coordinate, stopName: stop?.name)
        m.stopID = stop?.id
        return m
    }

    func testStopCardCollectsLibraryAndAlbumPhotos() {
        let stop = Stop(day: day19, order: 0, name: "Nyhavn", kind: .sight, coordinate: nyhavn)
        let other = Member(name: "Elif")
        let album = [
            AlbumPhoto(ownerID: other.id, fileName: "e1.jpg", takenAt: day19.addingTimeInterval(40000), coordinate: nyhavn, sourceKey: "x"),
            AlbumPhoto(ownerID: other.id, fileName: "e2.jpg", takenAt: day20.addingTimeInterval(40000), coordinate: nyhavn, sourceKey: "y"),
            // Benim fotomun albüm kopyası: tekrar gösterilmez.
            AlbumPhoto(ownerID: UUID(), fileName: "mine.jpg", takenAt: day19.addingTimeInterval(40000), coordinate: nyhavn,
                       sourceKey: SharedAlbum.sourceKey(for: "a1")),
        ]
        let places = PlaceMemories.places(moments: [moment(["a1", "a2"], day: day19, stop: stop)], stops: [stop],
                                          album: album, hidden: ["a2"], calendar: cal)
        XCTAssertEqual(places.count, 1)
        XCTAssertEqual(places[0].stopID, stop.id)
        XCTAssertEqual(places[0].items, [.library("a1"), .album("e1.jpg")])
        XCTAssertEqual(places[0].days, [day19])
    }

    func testStopWithoutPhotosProducesNoCard() {
        let stop = Stop(day: day19, order: 0, name: "Tivoli", kind: .activity, coordinate: nyhavn)
        XCTAssertTrue(PlaceMemories.places(moments: [], stops: [stop], album: [], hidden: [], calendar: cal).isEmpty)
    }

    func testPlacesSortedByDayThenOrder() {
        let s2 = Stop(day: day20, order: 0, name: "B", kind: .sight, coordinate: farAway)
        let s1b = Stop(day: day19, order: 1, name: "A2", kind: .sight, coordinate: farAway)
        let s1a = Stop(day: day19, order: 0, name: "A1", kind: .sight, coordinate: nyhavn)
        let places = PlaceMemories.places(moments: [moment(["1"], day: day20, stop: s2), moment(["2"], day: day19, stop: s1b),
                                                    moment(["3"], day: day19, stop: s1a)],
                                          stops: [s2, s1b, s1a], album: [], hidden: [], calendar: cal)
        XCTAssertEqual(places.map(\.name), ["A1", "A2", "B"])
    }

    func testDiscoveriesNeedFivePhotosAndMergeNearby() {
        let near = Coordinate(latitude: 55.70005, longitude: 12.60005)   // ~7 m
        let found = PlaceMemories.discoveries(moments: [
            moment(["a", "b", "c"], day: day19, center: farAway),
            moment(["d", "e"], day: day20, center: near),
            moment(["f", "g", "h", "i"], day: day19, center: nyhavn),        // 4 foto: eşik altı
            moment(["j", "k", "l", "m", "n"], day: day19, stop: Stop(day: day19, order: 0, name: "S", kind: .sight, coordinate: nyhavn)),
        ], hidden: [], calendar: cal)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].items.count, 5)
        XCTAssertEqual(found[0].days, [day19, day20])
        XCTAssertNil(found[0].stopID)
        XCTAssertTrue(found[0].id.hasPrefix("d-"))
    }

    func testDiscoveriesIgnoreHidden() {
        let found = PlaceMemories.discoveries(moments: [moment(["a", "b", "c", "d", "e"], day: day19, center: farAway)],
                                              hidden: ["a"], calendar: cal)
        XCTAssertTrue(found.isEmpty)
    }

    func testAlbumPhotoRadiusBoundary() {
        let stop = Stop(day: day19, order: 0, name: "Nyhavn", kind: .sight, coordinate: nyhavn)
        func shifted(meters: Double) -> Coordinate {
            Coordinate(latitude: nyhavn.latitude + meters / 111_195, longitude: nyhavn.longitude)
        }
        let inside = shifted(meters: 350), outside = shifted(meters: 450)
        XCTAssertLessThan(Geo.distance(nyhavn, inside), 400)
        XCTAssertGreaterThan(Geo.distance(nyhavn, outside), 400)
        let owner = UUID()
        let album = [
            AlbumPhoto(ownerID: owner, fileName: "in.jpg", takenAt: day19.addingTimeInterval(40000), coordinate: inside, sourceKey: "i"),
            AlbumPhoto(ownerID: owner, fileName: "out.jpg", takenAt: day19.addingTimeInterval(41000), coordinate: outside, sourceKey: "o"),
        ]
        let places = PlaceMemories.places(moments: [moment(["a"], day: day19, stop: stop)], stops: [stop],
                                          album: album, hidden: [], calendar: cal)
        XCTAssertEqual(places.first?.items, [.library("a"), .album("in.jpg")])
    }

    func testDiscoveriesSortedByFirstDay() {
        let a = Coordinate(latitude: 55.70, longitude: 12.60)
        let b = Coordinate(latitude: 55.80, longitude: 12.70)
        let found = PlaceMemories.discoveries(moments: [
            moment(["1", "2", "3", "4", "5"], day: day20, center: a),
            moment(["6", "7", "8", "9", "10"], day: day19, center: b),
        ], hidden: [], calendar: cal)
        XCTAssertEqual(found.map(\.days.first), [day19, day20])
    }
}
