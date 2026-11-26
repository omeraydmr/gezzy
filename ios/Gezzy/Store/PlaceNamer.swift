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
