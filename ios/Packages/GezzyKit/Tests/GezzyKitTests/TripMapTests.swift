import XCTest
@testable import GezzyKit

final class TripMapTests: XCTestCase {
    let cal = TestCalendar.calendar
    lazy var d1 = cal.startOfDay(for: TestCalendar.date(2026, 11, 10))
    lazy var d2 = cal.startOfDay(for: TestCalendar.date(2026, 11, 11))
    let a = Coordinate(latitude: 55.6798, longitude: 12.5914)
    let b = Coordinate(latitude: 55.6737, longitude: 12.5681)
    let c = Coordinate(latitude: 55.6929, longitude: 12.5993)

    func stop(_ day: Date, _ order: Int, _ name: String, _ at: Coordinate?, done: Bool = false) -> Stop {
        var s = Stop(day: day, order: order, name: name, kind: .sight, coordinate: at)
        if done { s.doneAt = day }
        return s
    }

    func trip(_ stops: [Stop]) -> Trip {
        Trip(name: "Kopenhag", destination: Destination(countryCode: "DK", city: "Kopenhag"),
             startDate: d1, endDate: d2, stops: stops)
    }

    func testDayNumbersCountStopsWithoutCoordinate() {
        let t = trip([stop(d1, 0, "A", a), stop(d1, 1, "Konumsuz", nil), stop(d1, 2, "B", b), stop(d2, 0, "C", c)])
        let content = TripMapContent.make(trip: t, selection: .day(d1), calendar: cal)
        XCTAssertEqual(content.pins.map(\.stop.name), ["A", "B"])
        XCTAssertEqual(content.pins.map(\.number), [1, 3])
        XCTAssertEqual(content.pins.map(\.colorIndex), [0, 2])
        XCTAssertEqual(content.routes.map(\.points), [[a, b]])
        XCTAssertEqual(content.framing, [a, b])
    }

    func testAllColorsByDayAndNumbersWithinDay() {
        let t = trip([stop(d2, 0, "C", c), stop(d1, 1, "B", b), stop(d1, 0, "A", a)])
        let content = TripMapContent.make(trip: t, selection: .all, calendar: cal)
        XCTAssertEqual(content.pins.map(\.stop.name), ["A", "B", "C"])
        XCTAssertEqual(content.pins.map(\.number), [1, 2, 1])
        XCTAssertEqual(content.pins.map(\.colorIndex), [0, 0, 1])
        XCTAssertEqual(content.routes.count, 1, "Tek duraklı günün rotası yok")
        XCTAssertNil(content.start)
        XCTAssertNil(content.end)
    }

    func testAllShowsLodgingOnceAndDayUsesAnchors() {
        var t = trip([stop(d1, 0, "A", a), stop(d1, 1, "B", b)])
        t.lodgings = [Lodging(name: "Otel", coordinate: c, checkIn: TestCalendar.date(2026, 11, 10, 14),
                              checkOut: TestCalendar.date(2026, 11, 11, 11))]
        let all = TripMapContent.make(trip: t, selection: .all, calendar: cal)
        XCTAssertEqual(all.lodgings.map(\.name), ["Otel"])
        XCTAssertEqual(all.framing, [a, b, c])
        let day = TripMapContent.make(trip: t, selection: .day(d1), calendar: cal)
        XCTAssertTrue(day.lodgings.isEmpty)
        XCTAssertEqual(day.end?.name, "Otel")
        XCTAssertEqual(day.routes.map(\.points), [[c, a, b, c]], "Giriş gününde otel hem başlangıç hem bitiş")
    }

    func testEmptyDay() {
        let content = TripMapContent.make(trip: trip([stop(d1, 0, "Konumsuz", nil)]), selection: .day(d1), calendar: cal)
        XCTAssertTrue(content.pins.isEmpty && content.routes.isEmpty && content.framing.isEmpty)
    }

    // MARK: Sıradaki durak

    func testPickSkipsDoneAndCoordinateless() {
        XCTAssertEqual(NextStop.pick([stop(d1, 0, "A", a, done: true), stop(d1, 1, "X", nil), stop(d1, 2, "B", b)])?.name, "B")
        XCTAssertNil(NextStop.pick([stop(d1, 0, "A", a, done: true)]))
    }

    func north(_ meters: Double) -> Coordinate {
        Coordinate(latitude: a.latitude + meters / 111_195, longitude: a.longitude)
    }

    func testInfoThresholds() {
        let stops = [stop(d1, 0, "A", a)]
        let near = NextStop.info(stops: stops, here: north(630), accuracy: 20)
        XCTAssertEqual(near?.minutes, 10)
        XCTAssertEqual(near?.meters ?? 0, 630, accuracy: 2)
        XCTAssertNotNil(NextStop.info(stops: stops, here: north(630), accuracy: 200))
        XCTAssertNil(NextStop.info(stops: stops, here: north(630), accuracy: 201))
        XCTAssertNil(NextStop.info(stops: stops, here: north(630), accuracy: -1), "Geçersiz doğruluk")
        XCTAssertNotNil(NextStop.info(stops: stops, here: north(4_900), accuracy: 20)?.minutes)
        let far = NextStop.info(stops: stops, here: north(5_100), accuracy: 20)
        XCTAssertNotNil(far)
        XCTAssertNil(far?.minutes)
        XCTAssertNotNil(NextStop.info(stops: stops, here: north(49_500), accuracy: 20))
        XCTAssertNil(NextStop.info(stops: stops, here: north(50_500), accuracy: 20))
    }

    func testRelevantOnlyForTodayOrAll() {
        let days = [d1, d2]
        let noon = TestCalendar.date(2026, 11, 10)
        XCTAssertTrue(NextStop.isRelevant(selection: .all, today: noon, days: days, calendar: cal))
        XCTAssertTrue(NextStop.isRelevant(selection: .day(d1), today: noon, days: days, calendar: cal))
        XCTAssertFalse(NextStop.isRelevant(selection: .day(d2), today: noon, days: days, calendar: cal))
        XCTAssertFalse(NextStop.isRelevant(selection: .all, today: TestCalendar.date(2026, 11, 20), days: days, calendar: cal))
    }

    func testDirectionsModeValues() {
        XCTAssertEqual(DirectionsMode.allCases.map(\.rawValue), ["walking", "transit", "driving"])
    }
}
