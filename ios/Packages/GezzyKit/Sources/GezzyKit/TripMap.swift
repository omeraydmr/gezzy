import Foundation

/// Gezi haritasında görünen: bütün gezi ya da tek gün.
public enum TripMapSelection: Hashable, Sendable {
    case all
    case day(Date)
}

/// Haritada çizilecekler. Gün: duraklar durak sırasına göre renkli, günün çapaları rotaya dahil.
/// Tümü: renk güne göre, oteller bir kez, havalimanları yok.
public struct TripMapContent: Hashable, Sendable {
    public struct Pin: Hashable, Identifiable, Sendable {
        public let stop: Stop
        public let coordinate: Coordinate
        /// Gün içindeki sıra (konumsuz duraklar da sayılır; listeyle aynı numara).
        public let number: Int
        public let colorIndex: Int
        public var id: Stop.ID { stop.id }
    }

    public struct Route: Hashable, Identifiable, Sendable {
        public let id: Int
        public let colorIndex: Int
        public let points: [Coordinate]
    }

    public let pins: [Pin]
    public let routes: [Route]
    public let start: DayAnchor?
    public let end: DayAnchor?
    public let lodgings: [Lodging]
    /// Kameranın sığdıracağı noktalar.
    public let framing: [Coordinate]

    public static func make(trip: Trip, selection: TripMapSelection, calendar: Calendar = .current) -> TripMapContent {
        switch selection {
        case .day(let day): makeDay(trip, day, calendar)
        case .all: makeAll(trip, calendar)
        }
    }

    private static func pins(_ stops: [Stop], color: (Int) -> Int) -> [Pin] {
        stops.enumerated().compactMap { index, stop in
            stop.coordinate.map { Pin(stop: stop, coordinate: $0, number: index + 1, colorIndex: color(index)) }
        }
    }

    private static func makeDay(_ trip: Trip, _ day: Date, _ calendar: Calendar) -> TripMapContent {
        let pins = pins(trip.stops(on: day, calendar: calendar)) { $0 }
        let anchors = trip.anchors(on: day, calendar: calendar)
        let points = [anchors.start?.coordinate].compactMap { $0 } + pins.map(\.coordinate)
            + [anchors.end?.coordinate].compactMap { $0 }
        return TripMapContent(pins: pins, routes: points.count > 1 ? [Route(id: 0, colorIndex: 0, points: points)] : [],
                              start: anchors.start, end: anchors.end, lodgings: [], framing: points)
    }

    private static func makeAll(_ trip: Trip, _ calendar: Calendar) -> TripMapContent {
        var all: [Pin] = []
        var routes: [Route] = []
        for (dayIndex, day) in trip.days(calendar: calendar).enumerated() {
            let pins = pins(trip.stops(on: day, calendar: calendar)) { _ in dayIndex }
            all += pins
            if pins.count > 1 { routes.append(Route(id: dayIndex, colorIndex: dayIndex, points: pins.map(\.coordinate))) }
        }
        let lodgings = trip.lodgingList.filter { $0.coordinate != nil }
        return TripMapContent(pins: all, routes: routes, start: nil, end: nil, lodgings: lodgings,
                              framing: all.map(\.coordinate) + lodgings.compactMap(\.coordinate))
    }
}

/// Seyahat günündeki sıradaki durak; uzaklık ve süre cihazda, kuş uçuşu tahmin.
public enum NextStop {
    public struct Info: Hashable, Sendable {
        public let stop: Stop
        public let meters: Double
        /// 5 km'den uzakta nil (yürüme süresi anlamsız).
        public let minutes: Int?
    }

    public static let maxAccuracy = 200.0
    public static let maxDistance = 50_000.0
    public static let maxWalk = 5_000.0

    /// Sıralı durakların ilk gidilmemiş ve konumlu olanı.
    public static func pick(_ stops: [Stop]) -> Stop? {
        stops.first { !$0.isDone && $0.coordinate != nil }
    }

    /// Konum belirsizse (ya da geçersizse) veya durak çok uzaksa nil.
    public static func info(stops: [Stop], here: Coordinate, accuracy: Double) -> Info? {
        guard (0...maxAccuracy).contains(accuracy), let stop = pick(stops), let target = stop.coordinate else { return nil }
        let meters = Geo.distance(here, target)
        guard meters <= maxDistance else { return nil }
        return Info(stop: stop, meters: meters, minutes: meters <= maxWalk ? Geo.walkingMinutes(meters: meters) : nil)
    }

    /// Bugün gezi günüyse ve bugün ya da tümü seçiliyse.
    public static func isRelevant(selection: TripMapSelection, today: Date, days: [Date], calendar: Calendar = .current) -> Bool {
        guard days.contains(where: { calendar.isDate($0, inSameDayAs: today) }) else { return false }
        switch selection {
        case .all: return true
        case .day(let day): return calendar.isDate(day, inSameDayAs: today)
        }
    }
}

/// Yol tarifi aracı; ham değer Google Haritalar'ın `travelmode` değeridir.
public enum DirectionsMode: String, CaseIterable, Hashable, Sendable {
    case walking, transit, driving
}
