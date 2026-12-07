# B · Zengin öne çıkanlar — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Anılar'da günde 1–4 fotoluk mozaik, plandaki duraklar için "Yerler" kartları ve plan dışı "Keşfettiklerin" bölümü.

**Architecture:** Seçim ve eşleştirme saf fonksiyonlar olarak `GezzyKit`'te (`MemoryHighlights.days`, `PlaceMemories`), test edilir. Uygulama tarafında `MemoriesSection` türetilenleri hesaplar; `HighlightsStrip` mozaik çizer, yeni `PlacesStrip` yer/keşif kartlarını çizer, `PlaceNamer` keşif adlarını ters geocode ile bulup önbellekler.

**Tech Stack:** Swift (5 dil modu), SwiftUI, CoreLocation (`CLGeocoder`), XCTest.

Spec: `docs/superpowers/specs/2026-11-26-trip-feedback-memories-upload-design.md` § B.

## Global Constraints

- iOS 17.0; metinler Türkçe, `String(localized:)`.
- Fotoğraflar cihazdan çıkmaz; ters geocode yalnızca koordinat gönderir (Apple).
- Gizlenen fotoğraflar (`MemoryPrefs.hidden`) hiçbir bölümde görünmez.
- Durak eşleşme yarıçapı 400 m; keşif eşiği en az 5 foto; keşif birleştirme 300 m; en fazla 10 geocode.
- `MemoryHighlights.pick` (paylaşım stüdyosu kullanıyor) değişmez.
- Testler: `swift test --package-path ios/Packages/GezzyKit`. Derleme:
  `cd ios && xcodegen generate && xcodebuild -project Gezzy.xcodeproj -scheme Gezzy -destination 'generic/platform=iOS Simulator' build -quiet`.
- Commit sonu: `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

---

### Task 1: Anlar durak kimliğiyle etiketlenir

**Files:**
- Modify: `ios/Packages/GezzyKit/Sources/GezzyKit/PhotoClusterer.swift` (`Moment`, `label`)
- Test: `ios/Packages/GezzyKit/Tests/GezzyKitTests/PhotoClustererTests.swift`

**Interfaces:**
- Produces: `PhotoClusterer.Moment.stopID: UUID?` (varsayılan `nil`; `label` doldurur).

- [ ] **Step 1: Failing test** (dosyanın sonuna, sınıf içine):

```swift
    func testLabelSetsStopID() {
        let day = TestCalendar.calendar.startOfDay(for: TestCalendar.date(2026, 11, 19))
        let stop = Stop(day: day, order: 0, name: "Nyhavn", kind: .sight,
                        coordinate: Coordinate(latitude: 55.6798, longitude: 12.5914))
        let moment = PhotoClusterer.Moment(photoIDs: ["a"], start: day.addingTimeInterval(36000),
                                           end: day.addingTimeInterval(37000),
                                           center: Coordinate(latitude: 55.6799, longitude: 12.5915), stopName: nil)
        let labeled = PhotoClusterer.label([moment], stops: [stop], calendar: TestCalendar.calendar)
        XCTAssertEqual(labeled.first?.stopID, stop.id)
        XCTAssertEqual(labeled.first?.stopName, "Nyhavn")
    }
```

- [ ] **Step 2: Run** `swift test --package-path ios/Packages/GezzyKit --filter PhotoClustererTests` → FAIL ("has no member 'stopID'").

- [ ] **Step 3: Implement.** `Moment` içine `stopName`'in altına:

```swift
        /// Eşleşen durağın kimliği (yer kartları için).
        public var stopID: UUID? = nil
```

`label` içinde `labeled.stopName = nearest.name` satırının altına `labeled.stopID = nearest.id`.

- [ ] **Step 4: Run** → PASS (tüm `PhotoClustererTests` ve `MemoryHighlightsTests`).

- [ ] **Step 5: Commit**

```bash
git add ios/Packages/GezzyKit
git commit -m "Tag photo moments with the matched stop id"
```

---

### Task 2: Gün mozaiği seçimi — `MemoryHighlights.days`

**Files:**
- Modify: `ios/Packages/GezzyKit/Sources/GezzyKit/MemoryHighlights.swift`
- Test: `ios/Packages/GezzyKit/Tests/GezzyKitTests/MemoryHighlightsTests.swift`

**Interfaces:**
- Produces:
  - `public struct MemoryHighlights.DayHighlight: Hashable, Sendable { day: Date; photoIDs: [String]; stopName: String? }`
  - `MemoryHighlights.days(moments: [PhotoClusterer.Moment], favorites: Set<String>, hidden: Set<String>, perDay: Int = 4, calendar: Calendar = .current) -> [DayHighlight]`

- [ ] **Step 1: Failing tests** (mevcut `moment(_:day:hour:stop:)` yardımcısını kullan):

```swift
    func testDayMosaicTakesOnePerMomentBiggestFirst() {
        let days = MemoryHighlights.days(moments: [
            moment(["a1", "a2"], day: 19, hour: 9),
            moment(["b1", "b2", "b3"], day: 19, hour: 12, stop: "Tivoli"),
            moment(["c1"], day: 19, hour: 15),
            moment(["d1"], day: 20, hour: 9),
        ], favorites: [], hidden: [], calendar: cal)
        // Önce her andan bir foto; dördüncü yer en kalabalık anın ikinci fotosuyla dolar.
        XCTAssertEqual(days.map(\.photoIDs), [["b2", "a2", "c1", "b3"], ["d1"]])
        XCTAssertEqual(days[0].stopName, "Tivoli")
    }

    func testFavoritesFirstThenOtherMoments() {
        let days = MemoryHighlights.days(moments: [
            moment(["a1", "a2", "a3"], day: 19, hour: 9),
            moment(["b1", "b2"], day: 19, hour: 12),
        ], favorites: ["a3", "a1"], hidden: [], perDay: 3, calendar: cal)
        XCTAssertEqual(days[0].photoIDs, ["a1", "a3", "b2"])
    }

    func testSecondPhotoFromSameMomentOnlyWhenNoOtherMoment() {
        let days = MemoryHighlights.days(moments: [moment(["a1", "a2", "a3", "a4", "a5"], day: 19, hour: 9)],
                                         favorites: [], hidden: [], perDay: 3, calendar: cal)
        XCTAssertEqual(days[0].photoIDs.count, 3)
        XCTAssertEqual(days[0].photoIDs.first, "a3")
        XCTAssertEqual(Set(days[0].photoIDs).count, 3)
    }

    func testMosaicSkipsHidden() {
        let days = MemoryHighlights.days(moments: [moment(["a1"], day: 19, hour: 9), moment(["b1", "b2"], day: 20, hour: 9)],
                                         favorites: ["a1"], hidden: ["a1", "b1"], calendar: cal)
        XCTAssertEqual(days.map(\.photoIDs), [["b2"]])
    }
```

- [ ] **Step 2: Run** `--filter MemoryHighlightsTests` → FAIL.

- [ ] **Step 3: Implement** (enum içine):

```swift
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
```

Not: `testDayMosaicTakesOnePerMomentBiggestFirst` için kuyruklar `b: [b2, b3, b1]`, `a: [a2, a1]`, `c: [c1]` (eşit uzaklıkta büyük indeks önce); 1. tur `b2, a2, c1`, 2. tur `b3`. `testSecondPhoto…` → `a3, a4, a2`.

- [ ] **Step 4: Run** → PASS.

- [ ] **Step 5: Commit**

```bash
git add ios/Packages/GezzyKit
git commit -m "Pick up to four highlight photos per day from distinct moments"
```

---

### Task 3: Yer kartları ve keşifler — `PlaceMemories`

**Files:**
- Create: `ios/Packages/GezzyKit/Sources/GezzyKit/PlaceMemories.swift`
- Test: `ios/Packages/GezzyKit/Tests/GezzyKitTests/PlaceMemoriesTests.swift`

**Interfaces:**
- Consumes: `Moment.stopID` (Task 1), `SharedAlbum.sourceKey(for:)`, `Geo.distance`.
- Produces:

```swift
public enum PlaceMemories {
    public enum Item: Hashable, Sendable { case library(String), album(String) }   // album: fileName
    public struct Place: Hashable, Identifiable, Sendable {
        public var id: String            // durak: stop.id.uuidString, keşif: "d-<lat4>,<lon4>"
        public var stopID: UUID?
        public var name: String?          // keşifte nil (uygulama adlandırır)
        public var kind: StopKind?
        public var isDone: Bool
        public var center: Coordinate
        public var days: [Date]           // gün başlangıçları, sıralı
        public var items: [Item]
    }
    public static func places(moments:stops:album:hidden:radius:calendar:) -> [Place]
    public static func discoveries(moments:hidden:minPhotos:mergeDistance:calendar:) -> [Place]
}
```

- [ ] **Step 1: Failing tests**

```swift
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
}
```

- [ ] **Step 2: Run** `--filter PlaceMemoriesTests` → FAIL.

- [ ] **Step 3: Implement**

```swift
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
```

`(Date, Int) < (Date, Int)` tuple karşılaştırması Swift'te tanımlı.

- [ ] **Step 4: Run** → PASS.

- [ ] **Step 5: Commit**

```bash
git add ios/Packages/GezzyKit
git commit -m "Group trip photos into planned place cards and unplanned discoveries"
```

---

### Task 4: Keşif adları — `PlaceNamer`

**Files:**
- Create: `ios/Gezzy/Store/PlaceNamer.swift`

**Interfaces:**
- Produces: `@MainActor @Observable final class PlaceNamer { static let shared; func name(for: Coordinate) -> String?; func resolve(_ coordinates: [Coordinate]) async }`

- [ ] **Step 1: Implement**

```swift
import CoreLocation
import Foundation
import Observation
import GezzyKit

/// Keşfedilen yerlerin adı: ters geocode, koordinatın 4 ondalığıyla cihazda önbelleklenir.
@MainActor @Observable
final class PlaceNamer {
    static let shared = PlaceNamer()

    private static let key = "gezzy.placeNames.v1"
    private var names: [String: String] = UserDefaults.standard.dictionary(forKey: PlaceNamer.key) as? [String: String] ?? [:]
    @ObservationIgnored private var inFlight = false

    private static func cacheKey(_ c: Coordinate) -> String { String(format: "%.4f,%.4f", c.latitude, c.longitude) }

    func name(for coordinate: Coordinate) -> String? { names[Self.cacheKey(coordinate)] }

    /// Önbellekte olmayanları sırayla (en fazla 10) adlandırır; hata ya da ağ yoksa sessizce geçer.
    func resolve(_ coordinates: [Coordinate]) async {
        guard !inFlight else { return }
        inFlight = true
        defer { inFlight = false }
        let geocoder = CLGeocoder()
        for coordinate in coordinates.filter({ name(for: $0) == nil }).prefix(10) {
            let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            guard let placemark = try? await geocoder.reverseGeocodeLocation(location).first,
                  let title = placemark.areasOfInterest?.first ?? placemark.name ?? placemark.subLocality else { continue }
            names[Self.cacheKey(coordinate)] = title
            UserDefaults.standard.set(names, forKey: Self.key)
        }
    }
}
```

`CLGeocoder` iOS 26 SDK'da kullanımdan kalkma uyarısı verebilir; iOS 17 hedefi için kabul (uyarı derlemeyi bozmamalı). Uyarı hata sayılıyorsa: `if #available(iOS 26, *)` dalında `MKReverseGeocodingRequest` kullan — SDK başlığına bakarak.

- [ ] **Step 2: Derle** (xcodegen + xcodebuild, Global Constraints'teki komut) → BUILD SUCCEEDED.

- [ ] **Step 3: Commit**

```bash
git add ios/Gezzy/Store/PlaceNamer.swift
git commit -m "Name discovered places with cached reverse geocoding"
```

---

### Task 5: Arayüz — mozaik, Yerler, Keşfettiklerin

**Files:**
- Modify: `ios/Gezzy/Features/Memories/HighlightsStrip.swift`
- Create: `ios/Gezzy/Features/Memories/PlacesStrip.swift`
- Modify: `ios/Gezzy/Features/Memories/MemoriesSection.swift` (`Derived`, `content`, `rederive`, task'lar)

**Interfaces:**
- Consumes: `MemoryHighlights.days`, `PlaceMemories.places/discoveries`, `PlaceNamer`, `PhotoViewer.Item`, `PhotoThumb(id:side:)`, `AlbumThumb(fileName:side:)`, `StopKind.symbol`.

- [ ] **Step 1: `HighlightsStrip` mozaik.** `highlights` tipini `[MemoryHighlights.DayHighlight]` yap. `onCreateCard(.collage, Array(highlights.flatMap(\.photoIDs).prefix(9)))`. `ForEach(highlights, id: \.day)`. `tile`:

```swift
    private func tile(_ highlight: MemoryHighlights.DayHighlight) -> some View {
        Button {
            onOpen(PhotoViewerContext(items: highlight.photoIDs.map { .library($0) }, index: 0))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                DayMosaic(ids: highlight.photoIDs, width: 150, height: 190)
                Text(label(highlight))
                    .font(.tCaption)
                    .foregroundStyle(Color.ink2)
                    .lineLimit(1)
                    .frame(width: 150, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label(highlight)))
        .accessibilityValue(Text("\(highlight.photoIDs.count) fotoğraf"))
    }
```

`label(_:)` parametre tipini `DayHighlight` yap (gövde aynı). Dosyaya:

```swift
/// 1 foto: tek karo; 2: yan yana; 3: büyük + iki küçük; 4: 2×2.
private struct DayMosaic: View {
    let ids: [String]
    let width: CGFloat
    let height: CGFloat
    private let gap: CGFloat = 3

    var body: some View {
        Group {
            switch ids.count {
            case 1:
                PhotoTile(id: ids[0], width: width, height: height)
            case 2:
                HStack(spacing: gap) {
                    ForEach(ids, id: \.self) { PhotoTile(id: $0, width: (width - gap) / 2, height: height, corner: 0) }
                }
            case 3:
                HStack(spacing: gap) {
                    PhotoTile(id: ids[0], width: width * 0.6, height: height, corner: 0)
                    VStack(spacing: gap) {
                        PhotoTile(id: ids[1], width: width * 0.4 - gap, height: (height - gap) / 2, corner: 0)
                        PhotoTile(id: ids[2], width: width * 0.4 - gap, height: (height - gap) / 2, corner: 0)
                    }
                }
            default:
                let w = (width - gap) / 2, h = (height - gap) / 2
                VStack(spacing: gap) {
                    HStack(spacing: gap) { PhotoTile(id: ids[0], width: w, height: h, corner: 0); PhotoTile(id: ids[1], width: w, height: h, corner: 0) }
                    HStack(spacing: gap) { PhotoTile(id: ids[2], width: w, height: h, corner: 0); PhotoTile(id: ids[3], width: w, height: h, corner: 0) }
                }
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
    }
}
```

`PhotoTile`'a `var corner: CGFloat = Radius.thumb` ekle; `clipShape` ve `cardBackground` bu değeri kullansın (`corner == 0` iken `cardBackground` gölgesi yerine düz `Color.track`): `if corner == 0 { base } else { base.cardBackground(…) }` — `base` = mevcut `Color.track.overlay{…}.frame(…).clipShape(…)`.

- [ ] **Step 2: `PlacesStrip.swift`**

```swift
import SwiftUI
import GezzyKit

/// Yer kartları şeridi ("Yerler" ya da "Keşfettiklerin"): kapak + iki önizleme, ad, tür, foto sayısı.
struct PlacesStrip: View {
    let title: LocalizedStringKey
    let places: [PlaceMemories.Place]
    /// Keşiflerde ad yoksa gösterilecek yedek ad.
    let fallbackName: (PlaceMemories.Place) -> String
    let onOpen: (PhotoViewerContext) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.tBodyStrong).foregroundStyle(Color.ink)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(places) { card($0) }
                }
                .padding(.horizontal, 2)
                .padding(.bottom, 12)
            }
            .scrollClipDisabled()
        }
    }

    private func card(_ place: PlaceMemories.Place) -> some View {
        let name = place.name ?? fallbackName(place)
        return Button {
            onOpen(PhotoViewerContext(items: place.items.map(Self.viewerItem), index: 0))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 3) {
                    ItemThumb(item: place.items[0], side: 120)
                    VStack(spacing: 3) {
                        ForEach(Array(place.items.dropFirst().prefix(2).enumerated()), id: \.offset) { _, item in
                            ItemThumb(item: item, side: 58.5)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
                HStack(spacing: 5) {
                    Image(systemName: place.kind?.symbol ?? "safari.fill").font(.caption2).foregroundStyle(Color.ink3)
                    Text(name).font(.tCaption).foregroundStyle(Color.ink).lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text("\(place.items.count) fotoğraf").font(.caption2).foregroundStyle(Color.ink3)
                    if place.isDone {
                        Label("Gidildi", systemImage: "checkmark.circle.fill")
                            .font(.caption2.weight(.semibold)).foregroundStyle(Color.success)
                    }
                }
            }
            .frame(width: 181.5, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    static func viewerItem(_ item: PlaceMemories.Item) -> PhotoViewer.Item {
        switch item {
        case let .library(id): .library(id)
        case let .album(name): .album(name)
        }
    }
}

/// Arşiv ya da albüm fotosundan kare küçük görsel.
struct ItemThumb: View {
    let item: PlaceMemories.Item
    let side: CGFloat

    var body: some View {
        switch item {
        case let .library(id): PhotoThumb(id: id, side: side)
        case let .album(name): AlbumThumb(fileName: name, side: side)
        }
    }
}
```

- [ ] **Step 3: `MemoriesSection` bağla.** `Derived`:

```swift
    private struct Derived {
        var visible: [PhotoClusterer.Moment]
        var days: [MemoryHighlights.DayHighlight]
        var places: [PlaceMemories.Place]
        var discoveries: [PlaceMemories.Place]
        var hiddenCount: Int
    }
```

`rederive()`:

```swift
    private func rederive() {
        guard let moments, !moments.isEmpty else { derived = nil; return }
        let hidden = prefs.hidden(trip.id)
        let allIDs = Set(moments.flatMap(\.photoIDs))
        let album = SharedAlbum.canView(store.me.id, in: trip) ? SharedAlbum.visiblePhotos(in: trip) : []
        derived = Derived(
            visible: Self.visible(moments, hidden: hidden),
            days: MemoryHighlights.days(moments: moments, favorites: prefs.favorites(trip.id), hidden: hidden),
            places: PlaceMemories.places(moments: moments, stops: trip.stops, album: album, hidden: hidden),
            discoveries: PlaceMemories.discoveries(moments: moments, hidden: hidden),
            hiddenCount: hidden.intersection(allIDs).count)
    }
```

`content(_:)` içinde `HighlightsStrip(... highlights: derived.days ...)` ve altına:

```swift
        if !derived.places.isEmpty {
            PlacesStrip(title: "Yerler", places: derived.places, fallbackName: { _ in "" }, onOpen: { viewer = $0 })
        }
        if !derived.discoveries.isEmpty {
            PlacesStrip(title: "Keşfettiklerin", places: derived.discoveries, fallbackName: discoveryName, onOpen: { viewer = $0 })
                .task(id: derived.discoveries.map(\.id)) {
                    await PlaceNamer.shared.resolve(derived.discoveries.map(\.center))
                }
        }
```

ve

```swift
    private func discoveryName(_ place: PlaceMemories.Place) -> String {
        if let name = PlaceNamer.shared.name(for: place.center) { return name }
        let number = (trip.days().firstIndex { Calendar.current.isDate($0, inSameDayAs: place.days.first ?? trip.startDate) } ?? 0) + 1
        return String(localized: "Keşif · \(number). gün")
    }
```

Albüm değişince yer kartları yenilensin: body'deki `.onChange(of: favorites)` altına `.onChange(of: trip.albumPhotos?.count) { rederive() }` ve `.onChange(of: trip.stops) { rederive() }`.

- [ ] **Step 4: Derle** → BUILD SUCCEEDED. `swift test` → PASS.

- [ ] **Step 5: Simülatörde elle doğrula:** konumlu birkaç foto içeren simülatör arşivinde (Fotoğraflar'a sürükle-bırak; konum EXIF'li foto) bir gün 1, bir gün 3+ foto: mozaik düzeni doğru; durağa yakın foto "Yerler"de; durak `isDone` ise "Gidildi" rozeti; plan dışı 5+ foto "Keşfettiklerin"de, ağ varken ad gelir, uçak modunda "Keşif · N. gün". Bir fotoyu gizle → tüm bölümlerden kalkar.

- [ ] **Step 6: Commit**

```bash
git add ios/Gezzy
git commit -m "Show daily photo mosaics, place cards and discoveries in Memories"
```
