import CoreLocation
import Observation

/// Kullanıcının konumu; yalnızca tam ekran harita görünürken çalışır. Konum saklanmaz ve cihazdan çıkmaz.
@MainActor @Observable
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private(set) var status: CLAuthorizationStatus
    private(set) var location: CLLocation?
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var isActive = false
    /// Bundan eski konum kullanılmaz (saniye). Duran kullanıcıda CoreLocation yenisini göndermeyebilir.
    private static let maxAge: TimeInterval = 300

    var isAuthorized: Bool { status == .authorizedWhenInUse || status == .authorizedAlways }
    var isDenied: Bool { status == .denied || status == .restricted }

    override init() {
        status = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = 20
    }

    /// Harita göründü: izin zaten varsa başlar, izin sormaz.
    func activate() {
        isActive = true
        status = manager.authorizationStatus
        startIfAllowed()
    }

    /// Harita kapandı ya da uygulama arka plana geçti.
    func deactivate() {
        isActive = false
        manager.stopUpdatingLocation()
        location = nil
    }

    func requestAccess() {
        guard status == .notDetermined else { return }
        manager.requestWhenInUseAuthorization()
    }

    private func startIfAllowed() {
        guard isActive, isAuthorized else { return }
        manager.startUpdatingLocation()
    }

    // CLLocationManager ana iş parçacığında kuruldu; geri çağrılar da orada gelir.
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            status = self.manager.authorizationStatus
            if isAuthorized { startIfAllowed() } else { self.manager.stopUpdatingLocation(); location = nil }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            guard isActive, let last = locations.last,
                  -last.timestamp.timeIntervalSinceNow <= Self.maxAge else { return }
            location = last
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            // Konum henüz bilinmiyorsa beklenir; izin kalktıysa durum yeniden okunur.
            if (error as? CLError)?.code == .denied { status = self.manager.authorizationStatus }
        }
    }
}
