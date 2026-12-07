import Foundation

/// Arka plan görevlerinin de (sahne açılmadan) aynı seyahat deposunu kullanması için tek örnek.
@MainActor
enum AppServices {
    static let store = TripStore()
}
