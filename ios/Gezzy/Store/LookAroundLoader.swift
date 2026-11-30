import MapKit
import UIKit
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
            let scene = try await withTaskCancellationHandler {
                try await request.scene
            } onCancel: {
                Task { @MainActor in request.cancel() }
            }
            // İptal edilen istek "sahne yok" sayılmaz.
            guard !Task.isCancelled else { return nil }
            cache.updateValue(scene, forKey: coordinate)
            return scene
        } catch {
            return nil
        }
    }

    private let previews = NSCache<NSString, UIImage>()

    /// Sahnenin küçük durağan görüntüsü; üretilemezse nil (sonraki açılışta yeniden denenir).
    func preview(of scene: MKLookAroundScene, at coordinate: Coordinate, size: CGSize, scale: CGFloat) async -> UIImage? {
        let key = "\(coordinate.latitude),\(coordinate.longitude),\(size.width)x\(size.height)@\(scale)" as NSString
        if let cached = previews.object(forKey: key) { return cached }
        let options = MKLookAroundSnapshotter.Options()
        options.size = size
        options.traitCollection = UITraitCollection(displayScale: scale)
        let snapshotter = MKLookAroundSnapshotter(scene: scene, options: options)
        let result = try? await withTaskCancellationHandler {
            try await snapshotter.snapshot
        } onCancel: {
            Task { @MainActor in snapshotter.cancel() }
        }
        guard let snapshot = result, !Task.isCancelled else { return nil }
        previews.setObject(snapshot.image, forKey: key)
        return snapshot.image
    }
}
