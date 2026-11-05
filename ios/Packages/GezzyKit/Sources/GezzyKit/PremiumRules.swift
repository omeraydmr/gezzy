import Foundation

/// Premium kuralları: ücretsiz kullanıcı ömür boyu 2 seyahat oluşturabilir; silmek hakkı geri vermez.
public enum PremiumRules {
    public static let freeTripLimit = 2
    public static let yearlyID = "gezzy.premium.yearly"
    public static let monthlyID = "gezzy.premium.monthly"
    /// İlk sefere özel indirimli yıllık; yalnızca 24 saatlik teklif süresince satılır.
    public static let offerYearlyID = "gezzy.premium.yearly.offer"
    /// Paywall'daki normal planlar; sıra: yıllık önce.
    public static let planIDs = [yearlyID, monthlyID]
    /// Yüklenen ve premium hakkı veren tüm ürünler.
    public static let productIDs = planIDs + [offerYearlyID]

    /// Yıllığın 12 aylığa göre tasarruf yüzdesi (aşağı yuvarlanır); yıllık daha pahalıysa 0.
    public static func yearlySavingsPercent(yearly: Decimal, monthly: Decimal) -> Int {
        percentOff(regular: monthly * 12, discounted: yearly)
    }

    /// `discounted` fiyatın `regular`'a göre indirim yüzdesi (aşağı yuvarlanır).
    public static func percentOff(regular: Decimal, discounted: Decimal) -> Int {
        guard regular > 0, discounted < regular else { return 0 }
        let ratio = NSDecimalNumber(decimal: (regular - discounted) / regular).doubleValue
        return Int((ratio * 100).rounded(.down))
    }

    public static func canCreateTrip(created: Int, isPremium: Bool) -> Bool {
        isPremium || created < freeTripLimit
    }

    /// Kalıcı sayaç ile cihazdaki sahipli seyahatlerin büyüğü.
    public static func tripsCreated(stored: Int, owned: Int) -> Int {
        max(stored, owned)
    }

    public static func remainingFreeTrips(created: Int) -> Int {
        max(0, freeTripLimit - created)
    }
}

/// İlk sefere özel teklif: paywall satın almadan ilk kez kapatılınca başlar, 24 saat geçerlidir.
/// Başlangıç zamanı kalıcı saklanır; teklif bir kez sunulur, süresi bitince bir daha gösterilmez.
public struct FirstTimeOffer: Equatable, Sendable {
    public static let duration: TimeInterval = 24 * 60 * 60
    public static let discountPercent = 40

    public var startedAt: Date?

    public init(startedAt: Date? = nil) {
        self.startedAt = startedAt
    }

    public enum Phase: Equatable, Sendable {
        case notStarted
        case active(remaining: TimeInterval)
        case expired
    }

    public func phase(now: Date = .now) -> Phase {
        guard let startedAt else { return .notStarted }
        let remaining = startedAt.addingTimeInterval(Self.duration).timeIntervalSince(now)
        return remaining > 0 ? .active(remaining: remaining) : .expired
    }

    public var expiresAt: Date? { startedAt?.addingTimeInterval(Self.duration) }

    public func isActive(now: Date = .now) -> Bool {
        if case .active = phase(now: now) { return true }
        return false
    }

    /// Paywall satın almadan kapatılırken teklif ekranı gösterilsin mi: yalnızca hiç başlamadıysa.
    public func shouldPresentOnDismiss(isPremium: Bool) -> Bool {
        !isPremium && startedAt == nil
    }

    /// Başlatır; zaten başladıysa başlangıç değişmez (süre uzatılamaz).
    public mutating func start(now: Date = .now) {
        if startedAt == nil { startedAt = now }
    }
}
