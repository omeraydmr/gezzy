import Foundation
import Observation
import GezzyKit

/// Ortak albüm yükleme tercihleri; yalnızca bu cihazda (her kişinin veri planı farklı).
@MainActor @Observable
final class UploadSettings {
    static let shared = UploadSettings()

    private static let networkKey = "gezzy.upload.network"
    private static let qualityKey = "gezzy.upload.quality"
    private static let overridesKey = "gezzy.upload.tripNetwork"

    var network: UploadNetwork {
        didSet { UserDefaults.standard.set(network.rawValue, forKey: Self.networkKey); changed() }
    }
    var quality: UploadQuality {
        didSet { UserDefaults.standard.set(quality.rawValue, forKey: Self.qualityKey) }
    }
    private var overrides: [String: String] {
        didSet { UserDefaults.standard.set(overrides, forKey: Self.overridesKey); changed() }
    }
    /// Ağ politikası değişince çağrılır (yükleyici yeniden değerlendirir).
    @ObservationIgnored var onChange: (() -> Void)?

    private init() {
        let defaults = UserDefaults.standard
        network = defaults.string(forKey: Self.networkKey).flatMap(UploadNetwork.init) ?? .wifiOnly
        quality = defaults.string(forKey: Self.qualityKey).flatMap(UploadQuality.init) ?? .optimized
        overrides = defaults.dictionary(forKey: Self.overridesKey) as? [String: String] ?? [:]
    }

    func override(for trip: UUID) -> UploadNetwork? { overrides[trip.uuidString].flatMap(UploadNetwork.init) }
    func setOverride(_ value: UploadNetwork?, for trip: UUID) { overrides[trip.uuidString] = value?.rawValue }
    func network(for trip: UUID) -> UploadNetwork { UploadPolicy.network(global: network, override: override(for: trip)) }

    private func changed() { onChange?() }
}

extension UploadNetwork {
    var title: String {
        switch self {
        case .wifiOnly: String(localized: "Yalnızca Wi-Fi")
        case .wifiAndCellular: String(localized: "Wi-Fi ve hücresel")
        }
    }
}

extension UploadQuality {
    var title: String {
        switch self {
        case .optimized: String(localized: "Optimize")
        case .original: String(localized: "Orijinal")
        }
    }
}
