import SwiftUI
import StoreKit
import GezzyKit

/// Paywall'a özgü bileşen değerleri; Theme'deki anlamsal renklerin üstüne kurulur.
private enum PaywallTokens {
    static let hero = Accent.blue
    static let heroSecondary = Accent.purple
    static let offer = Accent.orange
    static let planRadius: CGFloat = 22
    static let planStroke: CGFloat = 2.5
    static let sectionSpacing: CGFloat = 18
}

/// Premium satın alma ekranı; her zaman kapatılabilir. Satın almadan ilk kez kapatılırken
/// 24 saat geçerli, ilk sefere özel %40 indirim teklifi gösterilir.
struct PaywallSheet: View {
    enum Reason { case dataSharingDeclined, tripLimit, offlineMaps, autoPlan, profile, branding }

    let reason: Reason
    let onPurchased: () -> Void

    @Environment(Entitlements.self) private var entitlements
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedID: String?
    @State private var isPurchasing = false
    @State private var isRestoring = false
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var restoreFoundNothing = false
    @State private var isPending = false
    @State private var isShowingOffer = false
    @State private var didSucceed = false
    @State private var confetti = 0
    /// Ücretsiz deneme hakkı olan ürünler (deneme kullanıldıysa rozet gösterilmez).
    @State private var trialEligible: Set<String> = []

    init(reason: Reason, onPurchased: @escaping () -> Void = {}) {
        self.reason = reason
        self.onPurchased = onPurchased
    }

    var body: some View {
        ZStack {
            if didSucceed {
                success.transition(.scale(scale: 0.9).combined(with: .opacity))
            } else if isShowingOffer {
                offerScreen.transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                main.transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.5, bounce: 0.2), value: isShowingOffer)
        .animation(.spring(duration: 0.5, bounce: 0.3), value: didSucceed)
        .background(AmbientLight(tint: backgroundTint.base, secondary: PaywallTokens.heroSecondary.base))
        .overlay { ConfettiBurst(trigger: confetti).ignoresSafeArea() }
        .sensoryFeedback(.success, trigger: confetti)
        // Teklif gösterilecekse aşağı kaydırıp kapatma kapalı: kapatma düğmesi teklifi bir kez gösterir.
        .interactiveDismissDisabled(willOfferOnClose || didSucceed)
        .alert("Satın alma tamamlanamadı", isPresented: Binding(get: { errorMessage != nil },
                                                                set: { if !$0 { errorMessage = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .task {
            if entitlements.products.isEmpty { await reload() }
        }
        .task(id: entitlements.products.map(\.id)) {
            var eligible: Set<String> = []
            for product in entitlements.products where product.subscription?.introductoryOffer != nil {
                if await product.subscription?.isEligibleForIntroOffer == true { eligible.insert(product.id) }
            }
            trialEligible = eligible
        }
    }

    private var backgroundTint: Accent {
        if didSucceed { return .green }
        return isShowingOffer || entitlements.activeOfferProduct != nil ? PaywallTokens.offer : PaywallTokens.hero
    }

    // MARK: Ana ekran

    private var main: some View {
        VStack(spacing: 0) {
            closeBar(action: close)
            ScrollView {
                VStack(spacing: PaywallTokens.sectionSpacing) {
                    hero
                    benefits
                    if let offerProduct = entitlements.activeOfferProduct, let expiry = entitlements.offer.expiresAt {
                        OfferBanner(expiresAt: expiry, percent: offerPercent(offerProduct))
                            .staggered(6)
                    }
                    plans
                    if isPending { pendingNote }
                    trustRow
                    footer
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
            if !entitlements.products.isEmpty { purchaseBar }
        }
    }

    private func closeBar(action: @escaping () -> Void) -> some View {
        HStack {
            Spacer()
            Button(action: action) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.circleIcon(size: 34))
            .accessibilityLabel(Text("Kapat"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var hero: some View {
        VStack(spacing: 10) {
            PremiumBadge()
                .staggered(0)
            Text(title)
                .font(.tHeadline)
                .foregroundStyle(Color.ink)
                .multilineTextAlignment(.center)
                .staggered(1)
            Text("Sınırsız seyahat, internet olmadan da.")
                .font(.tBody)
                .foregroundStyle(Color.ink2)
                .multilineTextAlignment(.center)
                .staggered(2)
        }
        .frame(maxWidth: .infinity)
    }

    private var title: String {
        switch reason {
        case .dataSharingDeclined: String(localized: "Verini paylaşmadan Gezzy'yi destekle")
        case .tripLimit: String(localized: "2 ücretsiz seyahatini kullandın")
        case .offlineMaps, .autoPlan: String(localized: "Bu bir Premium özelliği")
        case .profile: String(localized: "Gezzy Premium")
        case .branding: String(localized: "Kartlardan Gezzy işaretini kaldır")
        }
    }

    // MARK: Avantajlar

    private struct Benefit: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let accent: Accent
    }

    private var benefitList: [Benefit] {
        var list = [
            Benefit(id: "trips", symbol: "infinity", title: String(localized: "Sınırsız seyahat"), accent: .blue),
            Benefit(id: "maps", symbol: "map.fill", title: String(localized: "Çevrimdışı harita"), accent: .green),
            Benefit(id: "route", symbol: "wand.and.stars", title: String(localized: "Otomatik rota"), accent: .purple),
            Benefit(id: "privacy", symbol: "lock.shield.fill", title: String(localized: "Rotan paylaşılmaz"), accent: .orange),
        ]
        if reason == .branding {
            list[3] = Benefit(id: "branding", symbol: "sparkles", title: String(localized: "İşaretsiz kartlar"), accent: .orange)
        }
        return list
    }

    /// Paywall'ın açılma sebebine denk gelen avantaj öne çıkar.
    private var highlightedBenefit: String? {
        switch reason {
        case .tripLimit: "trips"
        case .offlineMaps: "maps"
        case .autoPlan: "route"
        case .dataSharingDeclined: "privacy"
        case .branding: "branding"
        case .profile: nil
        }
    }

    private var benefits: some View {
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(Array(benefitList.enumerated()), id: \.element.id) { index, benefit in
                let isHighlighted = benefit.id == highlightedBenefit
                HStack(spacing: 10) {
                    Image(systemName: benefit.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(benefit.accent.base)
                        .symbolEffect(.bounce, options: .nonRepeating, value: isHighlighted)
                        .frame(width: 30, height: 30)
                        .background(benefit.accent.tint, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Text(benefit.title)
                        .font(.system(.subheadline, weight: .medium))
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                .padding(10)
                .cardBackground(Color.tray, in: shape)
                .overlay { shape.strokeBorder(benefit.accent.base, lineWidth: isHighlighted ? 2 : 0) }
                .glowHalo(isHighlighted, color: benefit.accent.base, in: shape)
                .accessibilityElement(children: .combine)
                .staggered(3 + index / 2, from: index.isMultiple(of: 2) ? .leading : .trailing)
            }
        }
    }

    // MARK: Planlar

    /// Gösterilen planlar: teklif süresindeyse indirimli yıllık normal yıllığın yerini alır.
    private var shownPlans: [Product] {
        let plans = entitlements.plans
        guard let offerProduct = entitlements.activeOfferProduct else { return plans }
        return plans.map { $0.id == PremiumRules.yearlyID ? offerProduct : $0 }
    }

    private var defaultSelection: String? {
        entitlements.activeOfferProduct?.id ?? entitlements.yearly?.id ?? shownPlans.first?.id
    }

    private var selectedProduct: Product? {
        let id = selectedID ?? defaultSelection
        return shownPlans.first { $0.id == id } ?? shownPlans.first
    }

    @ViewBuilder private var plans: some View {
        if entitlements.products.isEmpty {
            if isLoading || !entitlements.productsFailed {
                VStack(spacing: 12) {
                    PlanSkeleton()
                    PlanSkeleton()
                }
                .accessibilityLabel(Text("Abonelikler yükleniyor"))
            } else {
                loadFailed
            }
        } else {
            VStack(spacing: 10) {
                ForEach(Array(shownPlans.enumerated()), id: \.element.id) { index, product in
                    planCard(product).staggered(7 + index, from: .bottom)
                }
            }
        }
    }

    private var loadFailed: some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Accent.orange.base)
                .symbolEffect(.pulse)
            Text("Abonelikler yüklenemedi")
                .font(.tBodyStrong)
                .foregroundStyle(Color.ink)
            Text("İnternet bağlantını kontrol edip tekrar dene. App Store'a ulaşılamıyor olabilir.")
                .font(.tBody)
                .foregroundStyle(Color.ink2)
                .multilineTextAlignment(.center)
            Button {
                Task { await reload() }
            } label: {
                Label("Tekrar dene", systemImage: "arrow.clockwise")
            }
            .font(.tBodyStrong)
            .foregroundStyle(Color.ink)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .tray()
    }

    private func planCard(_ product: Product) -> some View {
        let isSelected = product.id == selectedProduct?.id
        let isYearly = product.subscription?.subscriptionPeriod.unit == .year
        let isOffer = product.id == PremiumRules.offerYearlyID
        let accent = isOffer ? PaywallTokens.offer.base : PaywallTokens.hero.base
        let shape = RoundedRectangle(cornerRadius: PaywallTokens.planRadius, style: .continuous)
        return Button {
            withAnimation(.spring(duration: 0.35, bounce: 0.35)) { selectedID = product.id }
        } label: {
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    Circle().strokeBorder(isSelected ? Color.ink : Color.ink3, lineWidth: 2)
                    Circle().fill(Color.ink).padding(5).scaleEffect(isSelected ? 1 : 0.1).opacity(isSelected ? 1 : 0)
                }
                .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(isYearly ? String(localized: "Yıllık") : String(localized: "Aylık"))
                            .font(.tBodyStrong)
                            .foregroundStyle(Color.ink)
                        if isYearly, trialEligible.contains(product.id) {
                            Tag(text: String(localized: "7 gün ücretsiz"), accent: .green)
                        }
                    }
                    if isYearly {
                        Text("Aylık \((product.price / 12).formatted(product.priceFormatStyle))")
                            .font(.tCaption)
                            .foregroundStyle(Color.ink2)
                    } else {
                        Text("İstediğin ay bırak")
                            .font(.tCaption)
                            .foregroundStyle(Color.ink2)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    if isOffer, let yearly = entitlements.yearly {
                        Text(verbatim: yearly.displayPrice)
                            .font(.tCaption)
                            .strikethrough()
                            .foregroundStyle(Color.ink3)
                    }
                    Text(verbatim: product.displayPrice)
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .foregroundStyle(Color.ink)
                    Text(isYearly ? String(localized: "/yıl") : String(localized: "/ay"))
                        .font(.tCaption)
                        .foregroundStyle(Color.ink3)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground(Color.tray, in: shape)
            .overlay { shape.strokeBorder(isSelected ? Color.ink : Color.clear, lineWidth: PaywallTokens.planStroke) }
            .lightSweep(isSelected, in: shape, color: accent, intensity: 0.2)
            .glowHalo(isSelected, color: accent, in: shape)
            .overlay(alignment: .topTrailing) {
                if let ribbon = ribbon(for: product) {
                    Text(ribbon)
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .tracking(0.6)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(isOffer ? PaywallTokens.offer.base : Color.ink, in: Capsule())
                        .offset(x: -16, y: -11)
                }
            }
            .scaleEffect(isSelected ? 1 : 0.98)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .padding(.top, ribbon(for: product) == nil ? 0 : 8)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Yıllık kartın üst rozeti: teklifte indirim yüzdesi, normalde aylığa göre tasarruf.
    private func ribbon(for product: Product) -> String? {
        if product.id == PremiumRules.offerYearlyID {
            return String(localized: "İLK SEFERE ÖZEL · %\(offerPercent(product)) İNDİRİM")
        }
        guard product.id == PremiumRules.yearlyID, let monthly = entitlements.monthly else { return nil }
        let savings = PremiumRules.yearlySavingsPercent(yearly: product.price, monthly: monthly.price)
        return savings > 0 ? String(localized: "EN POPÜLER · %\(savings) TASARRUF") : String(localized: "EN POPÜLER")
    }

    private func offerPercent(_ offerProduct: Product) -> Int {
        guard let yearly = entitlements.yearly else { return FirstTimeOffer.discountPercent }
        let percent = PremiumRules.percentOff(regular: yearly.price, discounted: offerProduct.price)
        return percent > 0 ? percent : FirstTimeOffer.discountPercent
    }

    // MARK: Satın alma

    private var purchaseBar: some View {
        VStack(spacing: 8) {
            Button {
                Task { await buy(selectedProduct) }
            } label: {
                if isPurchasing {
                    ProgressView().tint(Color.onInk)
                } else {
                    Text(ctaTitle)
                        .contentTransition(.interpolate)
                }
            }
            .buttonStyle(.primary)
            .lightSweep(!isPurchasing, in: Capsule(), delay: 1.4, repeatEvery: 3.5)
            .disabled(isPurchasing || selectedProduct == nil)
            Text(renewalNote)
                .font(.tCaption)
                .foregroundStyle(Color.ink3)
                .multilineTextAlignment(.center)
                .contentTransition(.interpolate)
        }
        .animation(.easeInOut(duration: 0.25), value: selectedProduct?.id)
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }

    private var ctaTitle: String {
        guard let product = selectedProduct else { return String(localized: "Devam et") }
        if trialEligible.contains(product.id) { return String(localized: "7 gün ücretsiz başla") }
        if product.id == PremiumRules.offerYearlyID { return String(localized: "İndirimli Premium'a geç") }
        return String(localized: "Premium'a geç")
    }

    private var renewalNote: String {
        guard let product = selectedProduct else { return "" }
        let isYearly = product.subscription?.subscriptionPeriod.unit == .year
        let price = product.displayPrice + (isYearly ? String(localized: "/yıl") : String(localized: "/ay"))
        if trialEligible.contains(product.id) {
            return String(localized: "7 gün ücretsiz, sonra \(price). Deneme bitmeden iptal edersen ücret alınmaz.")
        }
        return String(localized: "\(price), dönem sonunda yenilenir. İstediğin zaman iptal edebilirsin.")
    }

    private var pendingNote: some View {
        Label {
            Text("Satın alma onay bekliyor. Onaylanınca Premium kendiliğinden açılır; bu ekranı kapatabilirsin.")
                .font(.tBody)
                .foregroundStyle(Color.ink)
        } icon: {
            Image(systemName: "hourglass").foregroundStyle(Accent.orange.base)
        }
        .tray(padding: 16)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var trustRow: some View {
        HStack(spacing: 18) {
            Label("Apple ile güvenli ödeme", systemImage: "checkmark.shield.fill")
            Label("İstediğin an iptal", systemImage: "arrow.uturn.backward.circle.fill")
        }
        .font(.tCaption)
        .foregroundStyle(Color.ink2)
        .labelStyle(TrustLabelStyle())
    }

    private var footer: some View {
        VStack(spacing: 12) {
            Button {
                Task { await restore() }
            } label: {
                if isRestoring { ProgressView() } else { Text("Satın alımları geri yükle") }
            }
            .font(.tBodyStrong)
            .foregroundStyle(Color.ink)
            .disabled(isRestoring)

            if restoreFoundNothing {
                Text("Geri yüklenecek satın alma bulunamadı.")
                    .font(.tCaption)
                    .foregroundStyle(Color.ink2)
                    .transition(.opacity)
            }

            HStack(spacing: 16) {
                Link("Kullanım koşulları", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                Link("Gizlilik", destination: URL(string: "https://gezzy.app/privacy")!)
            }
            .font(.tCaption)
            .foregroundStyle(Color.ink2)

            Text("Abonelik, dönem bitmeden 24 saat önce iptal edilmezse otomatik yenilenir. App Store ayarlarından yönetebilirsin.")
                .font(.tCaption)
                .foregroundStyle(Color.ink3)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Teklif

    /// Geliştirme sürümünde indirimli ürün App Store'da yokken de teklif ekranı önizlenir (satın alma kapalı).
    /// Mağaza sürümünde ürün yoksa teklif hiç gösterilmez: olmayan bir indirim vaat edilmesin.
    #if DEBUG
    private static let previewsOfferWithoutProduct = true
    #else
    private static let previewsOfferWithoutProduct = false
    #endif

    /// Teklif ekranının fiyatları: indirimli ürün varsa ondan, yoksa (önizlemede) normal yıllıktan hesaplanır.
    private var offerPricing: OfferPricing? {
        if let product = entitlements.products.first(where: { $0.id == PremiumRules.offerYearlyID }) {
            return OfferPricing(product: product, price: product.displayPrice,
                                monthly: (product.price / 12).formatted(product.priceFormatStyle),
                                regular: entitlements.yearly?.displayPrice, percent: offerPercent(product))
        }
        guard Self.previewsOfferWithoutProduct, let yearly = entitlements.yearly else { return nil }
        let discounted = yearly.price * Decimal(100 - FirstTimeOffer.discountPercent) / 100
        return OfferPricing(product: nil, price: discounted.formatted(yearly.priceFormatStyle),
                            monthly: (discounted / 12).formatted(yearly.priceFormatStyle),
                            regular: yearly.displayPrice, percent: FirstTimeOffer.discountPercent)
    }

    private var willOfferOnClose: Bool {
        entitlements.offer.shouldPresentOnDismiss(isPremium: entitlements.isPremium) && offerPricing != nil
    }

    /// İlk kapatışta teklif ekranına geçer (süre o an başlar); sonrakilerde kapatır.
    private func close() {
        if willOfferOnClose && !isShowingOffer {
            entitlements.startOffer()
            isShowingOffer = true
        } else {
            dismiss()
        }
    }

    @ViewBuilder private var offerScreen: some View {
        if entitlements.offer.isActive(), let expiry = entitlements.offer.expiresAt, let pricing = offerPricing {
            VStack(spacing: 0) {
                closeBar { dismiss() }
                ScrollView {
                    FirstTimeOfferView(pricing: pricing, expiresAt: expiry)
                        .padding(.horizontal, 20)
                }
                VStack(spacing: 10) {
                    Button {
                        Task { await buy(pricing.product) }
                    } label: {
                        if isPurchasing { ProgressView().tint(Color.onInk) } else { Text("Teklifi al") }
                    }
                    .buttonStyle(.primary(PaywallTokens.offer.base))
                    .lightSweep(!isPurchasing && pricing.product != nil, in: Capsule(), delay: 0.8, repeatEvery: 3)
                    .disabled(isPurchasing || pricing.product == nil)
                    .opacity(pricing.product == nil ? 0.5 : 1)
                    Button("Hayır, teşekkürler") { dismiss() }
                        .font(.tBodyStrong)
                        .foregroundStyle(Color.ink2)
                    if pricing.product == nil {
                        Text("Önizleme: indirimli ürün App Store Connect'te açılınca satın alınabilir.")
                            .font(.tCaption)
                            .foregroundStyle(Accent.orange.base)
                            .multilineTextAlignment(.center)
                    } else {
                        Text("\(pricing.price)/yıl, dönem sonunda aynı fiyattan yenilenir. İstediğin zaman iptal edebilirsin.")
                            .font(.tCaption)
                            .foregroundStyle(Color.ink3)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
        } else {
            // Ürün kaybolduysa (ör. süre doldu) ana ekrana dön.
            main.onAppear { isShowingOffer = false }
        }
    }

    // MARK: Başarı

    private var success: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 72, weight: .semibold))
                .foregroundStyle(.white, Accent.green.base)
                .symbolRenderingMode(.palette)
                .symbolEffect(.bounce, value: didSucceed)
                .glowHalo(true, color: Accent.green.base, in: Circle())
            Text("Premium'a hoş geldin!")
                .font(.tHeadline)
                .foregroundStyle(Color.ink)
            Text("Sınırsız seyahat, çevrimdışı haritalar ve otomatik rota artık açık.")
                .font(.tBody)
                .foregroundStyle(Color.ink2)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Kutlamayı gösterir, sonra kapatıp bekleyen işi sürdürür.
    private func celebrateAndClose() async {
        withAnimation { didSucceed = true }
        confetti += 1
        try? await Task.sleep(for: .seconds(reduceMotion ? 1.0 : 1.8))
        onPurchased()
        dismiss()
    }

    // MARK: İşlemler

    private func reload() async {
        isLoading = true
        await entitlements.loadProducts()
        isLoading = false
    }

    private func buy(_ product: Product?) async {
        guard let product, !isPurchasing else { return }
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            switch try await entitlements.purchase(product) {
            case .purchased:
                await celebrateAndClose()
            case .pending:
                withAnimation { isPending = true }
                if isShowingOffer { isShowingOffer = false }
            case .cancelled:
                break
            }
        } catch {
            errorMessage = Self.message(for: error)
        }
    }

    private func restore() async {
        isRestoring = true
        restoreFoundNothing = false
        let restored = await entitlements.restore()
        isRestoring = false
        if restored {
            await celebrateAndClose()
        } else {
            withAnimation { restoreFoundNothing = true }
        }
    }

    static func message(for error: Error) -> String {
        if let storeError = error as? StoreKitError {
            switch storeError {
            case .networkError:
                return String(localized: "İnternet bağlantısı yok gibi görünüyor. Bağlanıp tekrar dene.")
            case .notAvailableInStorefront:
                return String(localized: "Bu abonelik bulunduğun ülkenin App Store'unda satılmıyor.")
            case .notEntitled:
                return String(localized: "Bu hesapla satın alma yapılamıyor. Ayarlar > Ekran Süresi'ndeki kısıtlamaları kontrol et.")
            default:
                break
            }
        }
        if let purchaseError = error as? Product.PurchaseError {
            switch purchaseError {
            case .purchaseNotAllowed:
                return String(localized: "Bu cihazda satın alma kapalı. Ayarlar > Ekran Süresi'nden açabilirsin.")
            case .ineligibleForOffer:
                return String(localized: "Bu teklif hesabın için geçerli değil.")
            default:
                break
            }
        }
        if error is Entitlements.PurchaseError {
            return String(localized: "App Store satın almayı doğrulayamadı. Biraz sonra tekrar dene ya da satın alımları geri yükle.")
        }
        return String(localized: "Bir şeyler ters gitti. Ücret alındıysa \"Satın alımları geri yükle\" ile Premium'u açabilirsin.")
    }
}

// MARK: - Parçalar

/// Kahraman rozeti: gradyan zeminde taç, yavaşça süzülür ve parlar.
private struct PremiumBadge: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        Image(systemName: "crown.fill")
            .font(.system(size: 28, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 64, height: 64)
            .background(LinearGradient(colors: [PaywallTokens.hero.base, PaywallTokens.heroSecondary.base],
                                       startPoint: .topLeading, endPoint: .bottomTrailing), in: shape)
            .lightSweep(in: shape, intensity: 0.55, delay: 0.6, repeatEvery: 2.8)
            .glowHalo(true, color: PaywallTokens.hero.base, in: shape)
            .phaseAnimator(reduceMotion ? [false] : [false, true]) { badge, up in
                badge.offset(y: up ? -5 : 3).rotationEffect(.degrees(up ? -3 : 2))
            } animation: { _ in .easeInOut(duration: 1.8) }
            .padding(.top, 14) // hale kesilmesin
            .accessibilityHidden(true)
    }
}

/// Yüklenirken plan kartı yer tutucusu; üstünden ışık geçer.
private struct PlanSkeleton: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PaywallTokens.planRadius, style: .continuous)
        HStack(spacing: 14) {
            Circle().fill(Color.ink3.opacity(0.25)).frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 8) {
                Capsule().fill(Color.ink3.opacity(0.25)).frame(width: 90, height: 12)
                Capsule().fill(Color.ink3.opacity(0.18)).frame(width: 130, height: 10)
            }
            Spacer()
            Capsule().fill(Color.ink3.opacity(0.25)).frame(width: 70, height: 18)
        }
        .padding(18)
        .cardBackground(Color.tray, in: shape)
        .lightSweep(in: shape, color: Color.ink3, intensity: 0.18, repeatEvery: 0.6)
        .accessibilityHidden(true)
    }
}

/// Teklif süresindeyken ana ekranda gösterilen geri sayım şeridi.
private struct OfferBanner: View {
    let expiresAt: Date
    let percent: Int

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "gift.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(PaywallTokens.offer.base, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("İlk sefere özel %\(percent) indirim").font(.tBodyStrong).foregroundStyle(Color.ink)
                Text("Teklifin süresi doluyor").font(.tCaption).foregroundStyle(Color.ink2)
            }
            Spacer(minLength: 8)
            Countdown(expiresAt: expiresAt, compact: true)
        }
        .tray(padding: 14)
        .overlay {
            RoundedRectangle(cornerRadius: Radius.tray, style: .continuous)
                .strokeBorder(PaywallTokens.offer.base.opacity(0.6), lineWidth: 1.5)
        }
    }
}

/// Kalan süre; her saniye güncellenir.
private struct Countdown: View {
    let expiresAt: Date
    var compact = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, Int(expiresAt.timeIntervalSince(context.date)))
            let parts = [remaining / 3600, remaining % 3600 / 60, remaining % 60]
            Group {
                if compact {
                    Text(String(format: "%02d:%02d:%02d", parts[0], parts[1], parts[2]))
                        .font(.system(.subheadline, design: .monospaced, weight: .bold))
                        .foregroundStyle(PaywallTokens.offer.base)
                        .contentTransition(.numericText(countsDown: true))
                } else {
                    HStack(spacing: 8) {
                        unit(parts[0], String(localized: "saat"))
                        colon
                        unit(parts[1], String(localized: "dk"))
                        colon
                        unit(parts[2], String(localized: "sn"))
                    }
                }
            }
            .animation(.snappy, value: remaining)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Kalan süre \(parts[0]) saat \(parts[1]) dakika"))
        }
    }

    private var colon: some View {
        Text(":").font(.system(.title2, design: .rounded, weight: .bold)).foregroundStyle(Color.ink3)
    }

    private func unit(_ value: Int, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(String(format: "%02d", value))
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.ink)
                .contentTransition(.numericText(countsDown: true))
            Text(label).font(.tCaption).foregroundStyle(Color.ink3)
        }
        .frame(width: 68, height: 70)
        .cardBackground(Color.tray, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Teklif ekranının gösterdiği fiyatlar; `product` nil ise önizlemedir (satın alınamaz).
private struct OfferPricing {
    let product: Product?
    let price: String
    let monthly: String
    let regular: String?
    let percent: Int
}

/// Kapatırken gösterilen ilk sefere özel teklif.
private struct FirstTimeOfferView: View {
    let pricing: OfferPricing
    let expiresAt: Date
    private var percent: Int { pricing.percent }
    @State private var shownPercent = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 20) {
            Text("İLK SEFERE ÖZEL")
                .font(.system(size: 12, weight: .heavy, design: .rounded))
                .tracking(1.5)
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(PaywallTokens.offer.base, in: Capsule())
                .staggered(0)
            GiftBadge()
                .staggered(1)
            VStack(spacing: 4) {
                Text("Gitmeden önce bir hediye")
                    .font(.tHeadline)
                    .foregroundStyle(Color.ink)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("%\(shownPercent)")
                        .font(.system(size: 64, weight: .heavy, design: .rounded))
                        .foregroundStyle(PaywallTokens.offer.base)
                        .contentTransition(.numericText())
                    Text("indirim")
                        .font(.tTitle)
                        .foregroundStyle(Color.ink)
                }
            }
            .multilineTextAlignment(.center)
            .staggered(2)

            HStack(spacing: 10) {
                if let regular = pricing.regular {
                    Text(verbatim: regular)
                        .font(.tBodyStrong)
                        .strikethrough(true, color: Color.ink3)
                        .foregroundStyle(Color.ink3)
                }
                Image(systemName: "arrow.right").foregroundStyle(Color.ink3)
                Text("\(pricing.price)/yıl")
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.ink)
            }
            .staggered(3)
            Text("Aylık yalnızca \(pricing.monthly)")
                .font(.tCaption)
                .foregroundStyle(Color.ink2)
                .staggered(3)

            VStack(spacing: 10) {
                Text("Bu teklif yalnızca 24 saat geçerli")
                    .font(.tCaption)
                    .foregroundStyle(Color.ink2)
                Countdown(expiresAt: expiresAt)
            }
            .padding(.top, 6)
            .staggered(4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .task {
            if reduceMotion {
                shownPercent = percent
                return
            }
            try? await Task.sleep(for: .milliseconds(350))
            // Sayı 0'dan hedefe hızlıca sayar.
            let steps = 12
            for step in 1...steps {
                withAnimation(.snappy(duration: 0.12)) { shownPercent = percent * step / steps }
                try? await Task.sleep(for: .milliseconds(45))
            }
        }
    }
}

/// Teklif ikonu: hediye kutusu sallanır, çevresinde ışık nefes alır.
private struct GiftBadge: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "gift.fill")
            .font(.system(size: 44, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 96, height: 96)
            .background(LinearGradient(colors: [PaywallTokens.offer.base, PaywallTokens.heroSecondary.base],
                                       startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
            .glowHalo(true, color: PaywallTokens.offer.base, in: Circle())
            .keyframeAnimator(initialValue: 0.0, repeating: !reduceMotion) { gift, angle in
                gift.rotationEffect(.degrees(angle))
            } keyframes: { _ in
                KeyframeTrack {
                    LinearKeyframe(0, duration: 1.4)
                    SpringKeyframe(-12, duration: 0.12)
                    SpringKeyframe(10, duration: 0.12)
                    SpringKeyframe(-6, duration: 0.12)
                    SpringKeyframe(0, duration: 0.3)
                }
            }
            .padding(.vertical, 12)
            .accessibilityHidden(true)
    }
}

private struct TrustLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.foregroundStyle(Accent.green.base)
            configuration.title
        }
    }
}
