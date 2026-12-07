#if DEBUG
import SwiftUI
import UIKit
import GezzyKit

/// Yalnızca debug: `-GezzyDemoSeed` argümanıyla açılınca Anılar ekranını denemek için bir Kopenhag seyahati ekler.
/// Plan (koordinatlı duraklar, bazıları gidildi), iki kişilik ekip, açık ortak albüm ve Elif'in albüm fotoları.
/// Simülatör arşivine aynı günlerde çekilmiş konumlu fotolar ayrıca eklenmeli.
@MainActor
enum DemoSeed {
    static let tripID = UUID(uuidString: "D3A0C0DE-0000-4000-8000-00000000C0DE")!
    static let elifID = UUID(uuidString: "D3A0C0DE-0000-4000-8000-00000000E11F")!

    static func installIfRequested(store: TripStore) {
        guard ProcessInfo.processInfo.arguments.contains("-GezzyDemoSeed") else { return }
        if !store.hasCompletedOnboarding {
            store.completeOnboarding(profile: store.me, preferences: TravelPreferences(), cloudUserID: nil)
        }
        installToday(store: store)
        guard store.trip(tripID) == nil else { return }
        let trip = makeTrip(me: store.me)
        // Demo verisi rota raporu olarak sunucuya gitmesin.
        RouteReporter.shared.exclude(trip)
        store.add(trip)
    }

    static let todayID = UUID(uuidString: "D3A0C0DE-0000-4000-8000-0000000070DA")!

    /// Sıradaki durağı denemek için bugünü kapsayan gezi.
    private static func installToday(store: TripStore) {
        guard store.trip(todayID) == nil else { return }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        func stop(_ day: Date, _ order: Int, _ name: String, _ lat: Double, _ lon: Double, done: Bool = false) -> Stop {
            var stop = Stop(day: day, order: order, name: name, kind: .sight, startMinutes: (10 + order * 2) * 60,
                            coordinate: Coordinate(latitude: lat, longitude: lon))
            if done { stop.doneAt = .now }
            return stop
        }
        var me = store.me
        me.role = .owner
        var trip = Trip(id: todayID, name: "Bugün Kopenhag",
                        destination: Destination(countryCode: "DK", city: "Kopenhag",
                                                 coordinate: Coordinate(latitude: 55.6761, longitude: 12.5683)),
                        startDate: today, endDate: tomorrow, currency: "DKK", coverSeed: 12, members: [me],
                        stops: [stop(today, 0, "Nyhavn", 55.6798, 12.5914, done: true),
                                stop(today, 1, "Tivoli", 55.6737, 12.5681),
                                stop(today, 2, "Rosenborg Sarayı", 55.6858, 12.5773),
                                stop(tomorrow, 0, "Küçük Deniz Kızı", 55.6929, 12.5993),
                                stop(tomorrow, 1, "Christiania", 55.6736, 12.6000)])
        trip.lodgings = [Lodging(name: "Demo Otel", coordinate: Coordinate(latitude: 55.6770, longitude: 12.5800),
                                 checkIn: today.addingTimeInterval(14 * 3600), checkOut: tomorrow.addingTimeInterval(11 * 3600))]
        RouteReporter.shared.exclude(trip)
        store.add(trip)
    }

    private static func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        var components = DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute)
        components.timeZone = TimeZone(identifier: "Europe/Copenhagen")
        return Calendar(identifier: .gregorian).date(from: components)!
    }

    private static func day(_ day: Int) -> Date { Calendar.current.startOfDay(for: date(day, 12)) }

    private static func makeTrip(me: Member) -> Trip {
        var meMember = me
        meMember.role = .owner
        let elif = Member(id: elifID, name: "Elif", role: .editor, colorIndex: 1)

        func stop(_ d: Int, _ order: Int, _ name: String, _ kind: StopKind, _ lat: Double, _ lon: Double,
                  start: Int, done: Bool) -> Stop {
            var stop = Stop(day: day(d), order: order, name: name, kind: kind, startMinutes: start * 60, durationMinutes: 90,
                            coordinate: Coordinate(latitude: lat, longitude: lon))
            if done { stop.doneAt = date(d, start + 1) }
            return stop
        }

        let stops = [
            stop(10, 0, "Nyhavn", .sight, 55.6798, 12.5914, start: 10, done: true),
            stop(10, 1, "Tivoli", .activity, 55.6737, 12.5681, start: 18, done: true),
            stop(11, 0, "Küçük Deniz Kızı", .sight, 55.6929, 12.5993, start: 9, done: true),
            stop(11, 1, "Rosenborg Sarayı", .sight, 55.6858, 12.5773, start: 13, done: false),
            stop(12, 0, "Christiania", .sight, 55.6736, 12.6000, start: 11, done: true),
            stop(12, 1, "Torvehallerne", .food, 55.6838, 12.5694, start: 12, done: true),
            stop(13, 0, "Amalienborg", .sight, 55.6840, 12.5930, start: 10, done: false),
        ]

        var trip = Trip(id: tripID, name: "Kopenhag", destination: Destination(countryCode: "DK", city: "Kopenhag",
                                                                               coordinate: Coordinate(latitude: 55.6761, longitude: 12.5683)),
                        startDate: day(10), endDate: day(13), currency: "DKK", coverSeed: 42,
                        members: [meMember, elif], stops: stops)
        trip.albumConsents = [AlbumConsent(memberID: meMember.id, date: date(9, 20)),
                              AlbumConsent(memberID: elifID, date: date(9, 21))]
        trip.albumPhotos = elifAlbumPhotos()
        return trip
    }

    /// Elif'in "yüklediği" albüm fotoları: Nyhavn (1. gün) ve Rosenborg (2. gün).
    private static func elifAlbumPhotos() -> [AlbumPhoto] {
        let items: [(String, Double, Double, Date, CGFloat)] = [
            ("Nyhavn · Elif", 55.6799, 12.5916, date(10, 10, 20), 0.10),
            ("Nyhavn · Elif", 55.6800, 12.5912, date(10, 10, 40), 0.13),
            ("Nyhavn · Elif", 55.6797, 12.5918, date(10, 11, 0), 0.06),
            ("Rosenborg · Elif", 55.6859, 12.5775, date(11, 13, 20), 0.36),
            ("Rosenborg · Elif", 55.6857, 12.5770, date(11, 13, 45), 0.30),
        ]
        return items.enumerated().compactMap { index, item in
            guard let data = render(title: item.0, subtitle: "#\(index + 1)", hue: item.4).jpegData(compressionQuality: 0.85),
                  let name = try? CoverImageStore.album.saveRaw(data, fileExtension: "jpg") else { return nil }
            return AlbumPhoto(ownerID: elifID, fileName: name, takenAt: item.3,
                              coordinate: Coordinate(latitude: item.1, longitude: item.2), sourceKey: "demo-elif-\(index)")
        }
    }

    private static func render(title: String, subtitle: String, hue: CGFloat) -> UIImage {
        let size = CGSize(width: 900, height: 1200)
        return UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor(hue: hue, saturation: 0.5, brightness: 0.95, alpha: 1).cgColor,
                          UIColor(hue: hue + 0.1, saturation: 0.8, brightness: 0.5, alpha: 1).cgColor]
            let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 1])!
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            (title as NSString).draw(at: CGPoint(x: 60, y: 520), withAttributes: [
                .font: UIFont.boldSystemFont(ofSize: 80), .foregroundColor: UIColor.white])
            (subtitle as NSString).draw(at: CGPoint(x: 60, y: 620), withAttributes: [
                .font: UIFont.systemFont(ofSize: 54), .foregroundColor: UIColor.white.withAlphaComponent(0.85)])
        }
    }
}
#endif
