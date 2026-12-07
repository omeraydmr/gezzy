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
    /// Bekleyen koordinatlar (önbellekte olmayan, `cacheKey` ile tekilleştirilmiş); çalışan döngü bunları boşaltır.
    @ObservationIgnored private var queue: [Coordinate] = []
    @ObservationIgnored private var queued: Set<String> = []
    @ObservationIgnored private var drainTask: Task<Void, Never>?

    /// Bir `resolve` çağrısında en fazla bu kadar ters geocode denemesi yapılır; kalanlar kuyrukta bekler.
    private static let attemptsPerRun = 10

    private static func cacheKey(_ c: Coordinate) -> String { String(format: "%.4f,%.4f", c.latitude, c.longitude) }

    func name(for coordinate: Coordinate) -> String? { names[Self.cacheKey(coordinate)] }

    /// Önbellekte ve kuyrukta olmayanları kuyruğa ekler; çalışan döngü yoksa çağıranın iptalinden bağımsız bir
    /// `Task` içinde başlatır (LazyVStack kaydırmasında `.task` iptal edilse de kuyruk boşalır). Adlar `names`
    /// üzerinden gözlenir; çağıran döngü bitene kadar bekler.
    func resolve(_ coordinates: [Coordinate]) async {
        for coordinate in coordinates {
            let key = Self.cacheKey(coordinate)
            guard names[key] == nil, !queued.contains(key) else { continue }
            queue.append(coordinate)
            queued.insert(key)
        }
        if drainTask == nil, !queue.isEmpty {
            drainTask = Task { [weak self] in
                await self?.drain()
                self?.drainTask = nil
            }
        }
        await drainTask?.value
    }

    /// En fazla 10 deneme yapar; ağ ya da sık istek hatasında durur ve kalan koordinatları kuyrukta bırakır.
    private func drain() async {
        let geocoder = CLGeocoder()
        var attempts = 0
        var changed = false
        while !queue.isEmpty, attempts < Self.attemptsPerRun {
            let coordinate = queue.removeFirst()
            let key = Self.cacheKey(coordinate)
            queued.remove(key)
            attempts += 1
            let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            do {
                let placemarks = try await geocoder.reverseGeocodeLocation(location)
                if let placemark = placemarks.first,
                   let title = placemark.areasOfInterest?.first ?? placemark.name ?? placemark.subLocality {
                    names[key] = title
                    changed = true
                }
            } catch let error as CLError where error.code == .network {
                // Ağ ya da istek sınırı: bu koordinatı ve kalanları kuyrukta bırakıp döngüyü durdur.
                queue.insert(coordinate, at: 0)
                queued.insert(key)
                break
            } catch {
                // Sonuç yok ya da diğer hatalar: koordinat atlanır.
            }
        }
        if changed { UserDefaults.standard.set(names, forKey: Self.key) }
    }
}
