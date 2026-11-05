import Foundation
import Observation
import StoreKit
import GezzyKit

/// StoreKit 2 premium durumu: ürünler, satın alma, geri yükleme.
@MainActor @Observable
final class Entitlements {
    static let shared = Entitlements()

    private static let cacheKey = "gezzy.premium.cached"

    private(set) var isPremium: Bool {
        didSet { UserDefaults.standard.set(isPremium, forKey: Self.cacheKey) }
    }
    private(set) var products: [Product] = []
    /// StoreKit bu açılışta en az bir kez cevap verdi mi; o zamana kadar rota raporu gönderilmez.
    private(set) var hasLoaded = false
    /// Son ürün yüklemesi hata verdiyse true (paywall hata durumunu gösterir).
    private(set) var productsFailed = false
    /// İlk sefere özel %40 teklif; başlangıcı anahtar zincirinde kalıcıdır.
    private(set) var offer = FirstOfferClock.load()

    /// Paywall'daki normal planlar (yıllık, aylık).
    var plans: [Product] { products.filter { PremiumRules.planIDs.contains($0.id) } }
    var yearly: Product? { products.first { $0.id == PremiumRules.yearlyID } }
    var monthly: Product? { products.first { $0.id == PremiumRules.monthlyID } }
    /// Teklif süresi içindeyse indirimli yıllık ürün.
    var activeOfferProduct: Product? {
        guard offer.isActive() else { return nil }
        return products.first { $0.id == PremiumRules.offerYearlyID }
    }

    enum PurchaseOutcome { case purchased, pending, cancelled }

    @ObservationIgnored private var updatesTask: Task<Void, Never>?

    enum PurchaseError: Error { case unverified }

    private init() {
        // Son bilinen değer; StoreKit cevabı gelene kadar kullanılır.
        isPremium = UserDefaults.standard.bool(forKey: Self.cacheKey)
        // Başka cihazda ya da App Store'da yapılan işlemleri dinle.
        updatesTask = Task.detached { [weak self] in
            for await result in Transaction.updates {
                guard case .verified(let transaction) = result else { continue }
                await transaction.finish()
                await self?.refresh()
            }
        }
    }

    func load() async {
        await loadProducts()
        await refresh()
    }

    func loadProducts() async {
        productsFailed = false
        do {
            let fetched = try await Product.products(for: PremiumRules.productIDs)
            // Boş cevap da hata: ürünler App Store'da yoksa paywall sonsuza kadar yükleniyor görünmesin.
            if fetched.isEmpty { productsFailed = true }
            products = fetched.sorted { lhs, rhs in
                (PremiumRules.productIDs.firstIndex(of: lhs.id) ?? .max) < (PremiumRules.productIDs.firstIndex(of: rhs.id) ?? .max)
            }
        } catch {
            productsFailed = true
        }
    }

    /// Paywall satın almadan ilk kez kapatılırken çağrılır; teklif 24 saatlik süresini başlatır.
    func startOffer() {
        guard !offer.isActive(), offer.startedAt == nil else { return }
        offer.start()
        FirstOfferClock.save(offer)
    }

    /// Beklemede: aile onayı (Satın Almayı Sor) ya da ödeme sorunu; onaylanınca `Transaction.updates` ile gelir.
    func purchase(_ product: Product) async throws -> PurchaseOutcome {
        switch try await product.purchase() {
        case .success(.verified(let transaction)):
            await transaction.finish()
            await refresh()
            return .purchased
        case .success(.unverified):
            throw PurchaseError.unverified
        case .pending:
            return .pending
        case .userCancelled:
            return .cancelled
        @unknown default:
            return .cancelled
        }
    }

    /// Geri yüklemeden sonra premium etkinse `true`.
    @discardableResult
    func restore() async -> Bool {
        try? await AppStore.sync()
        await refresh()
        return isPremium
    }

    /// Geçerli haklardan premium durumunu yeniden hesaplar.
    func refresh() async {
        var active = false
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  PremiumRules.productIDs.contains(transaction.productID),
                  transaction.revocationDate == nil else { continue }
            if let expiration = transaction.expirationDate, expiration <= .now { continue }
            active = true
        }
        if isPremium != active { isPremium = active }
        hasLoaded = true
    }
}
