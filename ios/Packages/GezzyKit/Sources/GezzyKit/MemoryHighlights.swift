import Foundation

/// Anılar'ın öne çıkanları: her günden bir fotoğraf. Favori varsa en erken favori, yoksa en kalabalık anın
/// ortadaki fotoğrafı. Gizlenenler hiç seçilmez.
public enum MemoryHighlights {
    public struct Highlight: Hashable, Sendable {
        public var day: Date
        public var photoID: String
        public var stopName: String?
    }

    public static func pick(moments: [PhotoClusterer.Moment], favorites: Set<String>, hidden: Set<String>,
                            calendar: Calendar = .current) -> [Highlight] {
        let byDay = Dictionary(grouping: moments) { calendar.startOfDay(for: $0.start) }
        return byDay.keys.sorted().compactMap { day in
            let dayMoments = byDay[day]!.sorted { $0.start < $1.start }
                .map { m -> PhotoClusterer.Moment in var m = m; m.photoIDs.removeAll(where: hidden.contains); return m }
                .filter { !$0.photoIDs.isEmpty }
            if let favorite = dayMoments.lazy.flatMap({ m in m.photoIDs.map { (m, $0) } }).first(where: { favorites.contains($0.1) }) {
                return Highlight(day: day, photoID: favorite.1, stopName: favorite.0.stopName)
            }
            guard let best = dayMoments.max(by: { a, b in
                if a.count != b.count { return a.count < b.count }
                if (a.stopName != nil) != (b.stopName != nil) { return a.stopName == nil }
                return a.start > b.start
            }) else { return nil }
            return Highlight(day: day, photoID: best.photoIDs[best.photoIDs.count / 2], stopName: best.stopName)
        }
    }

    /// Günün mozaiği (1…perDay foto).
    public struct DayHighlight: Hashable, Sendable {
        public var day: Date
        public var photoIDs: [String]
        public var stopName: String?
    }

    /// Önce günün favorileri (çekim sırasıyla), sonra farklı anlardan birer foto (kalabalık → az, eşitlikte
    /// duraklı önde, sonra erken); farklı an kalmazsa aynı anlardan ortaya yakın fotolar.
    public static func days(moments: [PhotoClusterer.Moment], favorites: Set<String>, hidden: Set<String>,
                            perDay: Int = 4, calendar: Calendar = .current) -> [DayHighlight] {
        let byDay = Dictionary(grouping: moments) { calendar.startOfDay(for: $0.start) }
        return byDay.keys.sorted().compactMap { day in
            let dayMoments = byDay[day]!
                .map { m -> PhotoClusterer.Moment in var m = m; m.photoIDs.removeAll(where: hidden.contains); return m }
                .filter { !$0.photoIDs.isEmpty }
            guard !dayMoments.isEmpty else { return nil }
            let ranked = dayMoments.sorted { a, b in
                if a.count != b.count { return a.count > b.count }
                if (a.stopName != nil) != (b.stopName != nil) { return a.stopName != nil }
                return a.start < b.start
            }
            var picked = dayMoments.sorted { $0.start < $1.start }.flatMap(\.photoIDs).filter(favorites.contains)
            picked = Array(picked.prefix(perDay))
            // Her an için ortadan dışa doğru sıralı foto kuyruğu.
            var queues = ranked.map { moment -> [String] in
                let ids = moment.photoIDs
                let mid = ids.count / 2
                return ids.indices.sorted { abs($0 - mid) < abs($1 - mid) || (abs($0 - mid) == abs($1 - mid) && $0 > $1) }
                    .map { ids[$0] }
            }
            var round = 0
            while picked.count < perDay, queues.contains(where: { !$0.isEmpty }) {
                for index in queues.indices where picked.count < perDay {
                    // İlk turda favorisi seçilmiş andan yeni foto alınmaz.
                    if round == 0, ranked[index].photoIDs.contains(where: picked.contains) {
                        queues[index].removeAll(where: picked.contains)
                        continue
                    }
                    while let next = queues[index].first {
                        queues[index].removeFirst()
                        if !picked.contains(next) { picked.append(next); break }
                    }
                }
                round += 1
            }
            return DayHighlight(day: day, photoIDs: picked, stopName: ranked.first?.stopName)
        }
    }
}
