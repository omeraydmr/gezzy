import MapKit
import GezzyKit

/// Durağın sokak görünümü; "sahne yok" sonucu da önbelleğe alınır, ağ hatası alınmaz.
@MainActor
final class LookAroundLoader {
    static let shared = LookAroundLoader()
    /// Dış katman "önbellekte var mı", iç katman "sahne var mı". `cache[key] = nil` girdiyi siler; bu yüzden updateValue kullanılır.
    private var cache: [Coordinate: MKLookAroundScene?] = [:]

    func scene(at coordinate: Coordinate) async -> MKLookAroundScene? {
        if let cached = cache[coordinate] { return cached }
        let request = MKLookAroundSceneRequest(coordinate: coordinate.clLocation)
        do {
            let scene = try await request.scene
            if !Task.isCancelled { cache.updateValue(scene, forKey: coordinate) }
            return scene
        } catch {
            return nil
        }
    }
}
