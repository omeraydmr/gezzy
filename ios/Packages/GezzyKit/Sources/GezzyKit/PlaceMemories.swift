import Foundation

/// Anılar'ın yer bölümleri: plandaki duraklar ve orada çekilen fotolar; planda olmayan ama çok foto
/// çekilen yerler ("keşifler"). Tamamen cihazda.
public enum PlaceMemories {
    public enum Item: Hashable, Sendable {
        /// Bu cihazın arşivinden (localIdentifier).
        case library(String)
        /// Ortak albüm dosyası (fileName).
        case album(String)
    }

    public struct Place: Hashable, Identifiable, Sendable {
        public var id: String
        public var stopID: UUID?
        public var name: String?
        public var kind: StopKind?
        public var isDone: Bool
        public var center: Coordinate
        public var days: [Date]
        public var items: [Item]
    }

    /// Koordinatlı her durak için: aynı gün durağa eşleşen anların fotoları + aynı gün `radius` içinde çekilmiş
    /// albüm fotoları. Kendi fotolarımın albüm kopyaları tekrar eklenmez. Fotosuz durak kart üretmez.
    public static func places(moments: [PhotoClusterer.Moment], stops: [Stop], album: [AlbumPhoto], hidden: Set<String>,
                              radius: Double = 400, calendar: Calendar = .current) -> [Place] {
        let ownKeys = Set(moments.flatMap(\.photoIDs).map(SharedAlbum.sourceKey(for:)))
        let byStop = Dictionary(grouping: moments.filter { $0.stopID != nil }) { $0.stopID! }
        return stops
            .filter { $0.coordinate != nil }
            .sorted { ($0.day, $0.order) < ($1.day, $1.order) }
            .compactMap { stop -> Place? in
                let coordinate = stop.coordinate!
                let library = (byStop[stop.id] ?? []).sorted { $0.start < $1.start }
                    .flatMap(\.photoIDs).filter { !hidden.contains($0) }.map(Item.library)
                let shared = album
                    .filter { photo in
                        guard !ownKeys.contains(photo.sourceKey), let at = photo.coordinate else { return false }
                        return calendar.isDate(photo.takenAt, inSameDayAs: stop.day) && Geo.distance(at, coordinate) <= radius
                    }
                    .sorted { $0.takenAt < $1.takenAt }
                    .map { Item.album($0.fileName) }
                let items = library + shared
                guard !items.isEmpty else { return nil }
                return Place(id: stop.id.uuidString, stopID: stop.id, name: stop.name, kind: stop.kind, isDone: stop.isDone,
                             center: coordinate, days: [calendar.startOfDay(for: stop.day)], items: items)
            }
    }

    /// Durakla eşleşmemiş konumlu anlar; birbirine `mergeDistance` içindekiler (farklı günlerde de) tek yer.
    /// En az `minPhotos` görünür fotosu olanlar, ilk günlerine göre sıralı.
    public static func discoveries(moments: [PhotoClusterer.Moment], hidden: Set<String>, minPhotos: Int = 5,
                                   mergeDistance: Double = 300, calendar: Calendar = .current) -> [Place] {
        struct Group { var center: Coordinate; var moments: [PhotoClusterer.Moment] }
        var groups: [Group] = []
        for moment in moments.sorted(by: { $0.start < $1.start }) where moment.stopID == nil {
            guard let center = moment.center else { continue }
            if let index = groups.firstIndex(where: { Geo.distance($0.center, center) <= mergeDistance }) {
                groups[index].moments.append(moment)
            } else {
                groups.append(Group(center: center, moments: [moment]))
            }
        }
        return groups.compactMap { group -> Place? in
            let ids = group.moments.flatMap(\.photoIDs).filter { !hidden.contains($0) }
            guard ids.count >= minPhotos else { return nil }
            let days = Array(Set(group.moments.map { calendar.startOfDay(for: $0.start) })).sorted()
            let key = String(format: "d-%.4f,%.4f", group.center.latitude, group.center.longitude)
            return Place(id: key, stopID: nil, name: nil, kind: nil, isDone: false, center: group.center, days: days,
                         items: ids.map(Item.library))
        }
        .sorted { ($0.days.first ?? .distantPast) < ($1.days.first ?? .distantPast) }
    }
}
