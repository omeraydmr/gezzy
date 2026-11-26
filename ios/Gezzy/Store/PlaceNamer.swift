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
    @ObservationIgnored private var draining = false

    /// Bir `resolve` çağrısında en fazla bu kadar ters geocode denemesi yapılır; kalanlar kuyrukta bekler.
    private static let attemptsPerRun = 10

    private static func cacheKey(_ c: Coordinate) -> String { String(format: "%.4f,%.4f", c.latitude, c.longitude) }

    func name(for coordinate: Coordinate) -> String? { names[Self.cacheKey(coordinate)] }

    /// Önbellekte ve kuyrukta olmayanları kuyruğa ekler, çalışan döngü yoksa boşaltır. Döngü en fazla 10 deneme
    /// yapar; ağ ya da sık istek hatasında durur ve kalan koordinatları kuyrukta bırakır. Hatalar sessizce geçilir.
    func resolve(_ coordinates: [Coordinate]) async {
        for coordinate in coordinates {
            let key = Self.cacheKey(coordinate)
            guard names[key] == nil, !queued.contains(key) else { continue }
            queue.append(coordinate)
            queued.insert(key)
        }
        guard !draining else { return }
        draining = true
        defer { draining = false }

        let geocoder = CLGeocoder()
        var attempts = 0
        var changed = false
        while !queue.isEmpty, attempts < Self.attemptsPerRun, !Task.isCancelled {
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
                // İptal edildiyse koordinat kuyrukta kalır; sonuç yok ya da diğer hatalarda atlanır.
                if Task.isCancelled {
                    queue.insert(coordinate, at: 0)
                    queued.insert(key)
                    break
                }
            }
        }
        if changed { UserDefaults.standard.set(names, forKey: Self.key) }
    }
}
