import CloudKit
import SwiftUI
import GezzyKit

/// İlk açılış: uygulamanın tanıtımı, profil ("hesap") oluşturma, kısa anket ve iCloud bağlantısı.
///
/// Ayrı bir kullanıcı adı/şifre yoktur: hesap, bu cihazdaki profil ile cihazın iCloud kimliğidir.
/// Ekip paylaşımı ve eşitleme iCloud üzerinden yürür.
struct OnboardingView: View {
    @Environment(TripStore.self) private var store
    @Environment(Entitlements.self) private var entitlements
    /// Bitince ilk seyahati planlamak istendiyse true.
    let onFinish: (_ planFirstTrip: Bool) -> Void

    enum Step: Int, CaseIterable {
        case welcome, profile, survey, cloud, done
    }

    @State private var step: Step = .welcome
    @State private var surveyPage: SurveyPage = .companion
    /// Geçiş yönü: ileri giderken yeni sayfa sağdan, geri giderken soldan gelir.
    @State private var isForward = true
    /// Tek seçimli soruda seçimden sonra bekleyen otomatik geçiş; başka seçim yapılırsa iptal edilir.
    @State private var autoAdvance: Task<Void, Never>?
    /// "Hazırsın" adımına her gelişte konfeti patlar.
    @State private var confettiShots = 0
    @State private var profile: Member
    @State private var name: String
    @State private var hasPassport: Bool
    @State private var preferences: TravelPreferences
    @State private var cloudStatus: CloudStatus = .checking
    @State private var cloudUserID: String?
    /// Rota paylaşım cevabı; "Devam" ile kaydedilir. Önceden seçili değil.
    @State private var routeChoice: RouteReporter.Choice? = RouteReporter.shared.choice
    @State private var isShowingPaywall = false
    /// "Hayır" sonrası teklif bu ilk açılışta bir kez gösterilir; geri dönüp yeniden Devam'a basınca tekrar açılmaz.
    @State private var didOfferPremium = false
    @FocusState private var isNameFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum CloudStatus: Equatable {
        case checking, available, noAccount, restricted, unknown
    }

    init(store: TripStore, onFinish: @escaping (_ planFirstTrip: Bool) -> Void) {
        self.onFinish = onFinish
        let me = store.me
        _profile = State(initialValue: me)
        _name = State(initialValue: ProfileDraft.validName(me.name) ?? "")
        _hasPassport = State(initialValue: me.passport != nil)
        _preferences = State(initialValue: store.preferences)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                Group {
                    switch step {
                    case .welcome: welcome
                    case .profile: profileStep
                    case .survey: survey.id(surveyPage)
                    case .cloud: cloud
                    case .done: done
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .transition(pageTransition)
                .id(step)
            }
            .scrollDismissesKeyboard(.interactively)
            .simultaneousGesture(swipe)
            footer
        }
        .background(AmbientLight(tint: ambientTint.base, secondary: ambientSecondary.base))
        .overlay { ConfettiBurst(trigger: confettiShots).ignoresSafeArea() }
        .sensoryFeedback(.success, trigger: confettiShots)
        .task { await checkCloud() }
        .interactiveDismissDisabled()
        // "Hayır" deyip Devam'a basınca premium teklifi; satın alsa da kapatsa da anket sürer.
        .sheet(isPresented: $isShowingPaywall, onDismiss: advanceAfterPaywall) {
            PaywallSheet(reason: .dataSharingDeclined)
        }
    }

    // MARK: Çerçeve

    private var header: some View {
        HStack(spacing: 12) {
            if step != .welcome && step != .done {
                Button {
                    goBack()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.circleIcon(size: 40))
                .accessibilityLabel("Geri")
            } else {
                Color.clear.frame(width: 40, height: 40)
            }
            Spacer()
            Group {
                if step == .survey {
                    SurveyProgressTrack(fraction: surveyFraction)
                        .accessibilityElement()
                        .accessibilityLabel("Anket, soru \(surveyIndex + 1) / \(surveyPages.count)")
                } else {
                    HStack(spacing: 6) {
                        ForEach(Step.allCases, id: \.self) { item in
                            Capsule()
                                .fill(item.rawValue <= step.rawValue ? Color.ink : Color.ink3.opacity(0.4))
                                .frame(width: item == step ? 22 : 7, height: 7)
                        }
                    }
                    .accessibilityElement()
                    .accessibilityLabel("Adım \(step.rawValue + 1) / \(Step.allCases.count)")
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
            Spacer()
            Color.clear.frame(width: 40, height: 40)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            switch step {
            case .welcome:
                Button("Başlayalım") { go(.profile) }
                    .buttonStyle(.primary)
                    .lightSweep(in: Capsule(), delay: 1.2, repeatEvery: 3.5)
            case .profile:
                Button("Devam") { saveProfileDraft(); go(.survey) }
                    .buttonStyle(.primary)
                    .disabled(ProfileDraft.validName(name) == nil)
                    .opacity(ProfileDraft.validName(name) == nil ? 0.5 : 1)
                    .lightSweep(ProfileDraft.validName(name) != nil, in: Capsule())
            case .survey:
                Button("Devam") { advanceSurvey() }
                    .buttonStyle(.primary)
                    .disabled(surveyPage == .route && needsRouteChoice)
                    .opacity(surveyPage == .route && needsRouteChoice ? 0.5 : 1)
                    .lightSweep(surveyPage == .persona || (surveyPage == .route && !needsRouteChoice), in: Capsule(),
                                delay: surveyPage == .persona ? 1.8 : 0)
                // Rota tercihi boş kalır; açılışta bir kez sorulur.
                if surveyPage != .persona {
                    Button("Şimdilik geç") {
                        autoAdvance?.cancel()
                        preferences = TravelPreferences()
                        go(.cloud)
                    }
                        .font(.tBodyStrong)
                        .foregroundStyle(Color.ink2)
                }
            case .cloud:
                Button("Devam") { finishSetup(); go(.done) }
                    .buttonStyle(.primary)
                    .lightSweep(cloudStatus == .available, in: Capsule())
            case .done:
                Button("İlk seyahatimi planla") { onFinish(true) }
                    .buttonStyle(.primary)
                    .lightSweep(in: Capsule(), delay: 1.5, repeatEvery: 4)
                Button("Sonra") { onFinish(false) }
                    .font(.tBodyStrong)
                    .foregroundStyle(Color.ink2)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    private func go(_ next: Step) {
        isNameFocused = false
        if next == .survey && step.rawValue < Step.survey.rawValue { surveyPage = .companion }
        turn(forward: next.rawValue > step.rawValue) { step = next }
        if next == .done {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                confettiShots += 1
            }
        }
    }

    /// Yatay kaydırma: sağa geri, ankette sola ileri. Yolcu kartında kart kendisi sürüklendiği için kapalı.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 24).onEnded { value in
            let dx = value.translation.width
            let dy = value.translation.height
            guard abs(dx) > 80, abs(dx) > abs(dy) * 1.8 else { return }
            guard !(step == .survey && surveyPage == .persona) else { return }
            if dx > 0 {
                if step != .welcome && step != .done { goBack() }
            } else if step == .survey && !(surveyPage == .route && needsRouteChoice) {
                advanceSurvey()
            }
        }
    }

    /// Zemindeki ışığın rengi: adıma ve anket sorusuna göre değişir.
    private var ambientTint: Accent {
        switch step {
        case .welcome: .blue
        case .profile: Accent.cycle(profile.colorIndex)
        case .survey:
            switch surveyPage {
            case .companion: .green
            case .frequency: .orange
            case .interests: .purple
            case .route: .green
            case .persona: .blue
            }
        case .cloud: cloudStatus == .available ? .green : .blue
        case .done: .orange
        }
    }

    private var ambientSecondary: Accent {
        switch ambientTint {
        case .blue: .purple
        case .green: .blue
        case .orange: .purple
        case .purple: .orange
        case .gray: .blue
        }
    }

    private func goBack() {
        autoAdvance?.cancel()
        if step == .survey, let previous = surveyPage.previous(isPremium: entitlements.isPremium) {
            turn(forward: false) { surveyPage = previous }
        } else {
            go(Step(rawValue: step.rawValue - 1) ?? .welcome)
        }
    }

    /// Önce yönü ayarlar, sonraki karede geçişi başlatır; böylece çıkan sayfa da doğru yöne kayar.
    private func turn(forward: Bool, _ change: @escaping () -> Void) {
        isForward = forward
        Task { @MainActor in
            withAnimation(.spring(duration: 0.45, bounce: 0.15)) { change() }
        }
    }

    private var pageTransition: AnyTransition {
        if reduceMotion { return .opacity }
        let insertion: Edge = isForward ? .trailing : .leading
        let removal: Edge = isForward ? .leading : .trailing
        return .asymmetric(insertion: .move(edge: insertion).combined(with: .opacity),
                           removal: .move(edge: removal).combined(with: .opacity))
    }

    // MARK: 1 · Tanıtım

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 20) {
            TakeoffIcon()
                .glowHalo(true, color: Accent.blue.base, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.top, 16) // hale, kaydırma alanının üst kenarında kesilmesin
                .staggered(0)
            VStack(alignment: .leading, spacing: 8) {
                Text("Gezzy'ye hoş geldin").font(.tDisplay).foregroundStyle(Color.ink)
                    .staggered(1)
                Text("Seyahatin öncesi, sırası ve sonrası — ekibinle, tek yerde.")
                    .font(.tBody)
                    .foregroundStyle(Color.ink2)
                    .staggered(2)
            }
            VStack(spacing: 12) {
                featureRow(0, "map.fill", .green, String(localized: "Plan ve harita"),
                           String(localized: "Günlere durak ekle; rota açılış saatlerine ve en kısa yürüyüşe göre dizilsin, harita internetsiz de açılsın."))
                featureRow(1, "airplane", .blue, String(localized: "Uçuş ve konaklama"),
                           String(localized: "Uçuşu elle yaz ya da e-bilet, ekran görüntüsü veya Wallet kartından içe aktar."))
                featureRow(2, "chart.pie.fill", .orange, String(localized: "Bütçe ve hesaplaşma"),
                           String(localized: "Masrafları böl, makbuzu okut; kimin kime ne borçlu olduğu tek dokunuşta."))
                featureRow(3, "person.text.rectangle.fill", .purple, String(localized: "Vize ve belgeler"),
                           String(localized: "Pasaportuna göre vize durumu, Schengen 90/180 sayacı, belge kasası."))
                featureRow(4, "person.2.fill", .green, String(localized: "Ekip"),
                           String(localized: "Seyahati iCloud ile paylaş; herkes aynı planı anında görsün."))
            }
        }
    }

    private func featureRow(_ index: Int, _ symbol: String, _ accent: Accent, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(accent.base)
                .symbolEffect(.bounce, value: step == .welcome)
                .frame(width: 40, height: 40)
                .background(accent.tint, in: RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.tBodyStrong).foregroundStyle(Color.ink)
                Text(text).font(.tBody).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .staggered(3 + index, from: .trailing)
    }

    // MARK: 2 · Profil

    private var profileStep: some View {
        VStack(alignment: .leading, spacing: 20) {
            stepTitle(String(localized: "Profilini oluştur"),
                      String(localized: "Ekibin seni bu adla görür. Ayrı bir şifre yok: hesabın bu profil ve cihazının iCloud'u."))

            HStack(spacing: 16) {
                AvatarView(member: previewMember, size: 64)
                    .keyframeAnimator(initialValue: CGFloat(1), trigger: profile.colorIndex) { avatar, scale in
                        avatar.scaleEffect(scale)
                    } keyframes: { _ in
                        KeyframeTrack {
                            CubicKeyframe(1.18, duration: 0.12)
                            SpringKeyframe(1, duration: 0.45, spring: .bouncy)
                        }
                    }
                    .glowHalo(true, color: Accent.cycle(profile.colorIndex).base, in: Circle())
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Adın", text: $name)
                        .font(.tTitle)
                        .textContentType(.givenName)
                        .submitLabel(.done)
                        .focused($isNameFocused)
                    Rectangle().fill(Color.ink3.opacity(0.4)).frame(height: 1)
                }
            }
            .tray(padding: 16)

            VStack(alignment: .leading, spacing: 10) {
                Text("Renk").font(.tCaption).foregroundStyle(Color.ink2)
                HStack(spacing: 12) {
                    ForEach(0..<6, id: \.self) { index in
                        Button {
                            profile.colorIndex = index
                        } label: {
                            AvatarView(member: Member(name: name.isEmpty ? "?" : name, colorIndex: index), size: 40)
                                .overlay(Circle().strokeBorder(Color.ink, lineWidth: profile.colorIndex == index ? 3 : 0).padding(-4))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Renk \(index + 1)")
                        .accessibilityAddTraits(profile.colorIndex == index ? .isSelected : [])
                    }
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: $hasPassport) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("T.C. pasaportum var").font(.tBodyStrong).foregroundStyle(Color.ink)
                        Text("Vize durumunu ve pasaport geçerliliğini senin için kontrol ederiz.")
                            .font(.caption).foregroundStyle(Color.ink2)
                    }
                }
                .tint(Color.success)
                if hasPassport {
                    Picker("Pasaport türü", selection: Binding(
                        get: { profile.passport?.type ?? .ordinary },
                        set: { type in
                            var passport = profile.passport ?? Passport(expiresOn: Self.defaultExpiry)
                            passport.type = type
                            profile.passport = passport
                        })) {
                        ForEach(PassportType.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    DatePicker("Geçerlilik bitişi", selection: Binding(
                        get: { profile.passport?.expiresOn ?? Self.defaultExpiry },
                        set: { date in
                            var passport = profile.passport ?? Passport(expiresOn: date)
                            passport.expiresOn = date
                            profile.passport = passport
                        }), displayedComponents: .date)
                }
            }
            .tray(padding: 16)

            Text("Pasaport bilgisi ve IBAN yalnızca senin cihazında ve paylaştığın seyahatlerde durur; sonra Profil'den değiştirebilirsin.")
                .font(.caption)
                .foregroundStyle(Color.ink3)
        }
        .onAppear { if name.isEmpty { isNameFocused = true } }
    }

    private static var defaultExpiry: Date { Calendar.current.date(byAdding: .year, value: 5, to: .now) ?? .now }

    private var previewMember: Member {
        var member = profile
        member.name = name.isEmpty ? "?" : name
        return member
    }

    private func saveProfileDraft() {
        profile.name = ProfileDraft.validName(name) ?? profile.name
        if hasPassport {
            if profile.passport == nil { profile.passport = Passport(expiresOn: Self.defaultExpiry) }
        } else {
            profile.passport = nil
        }
    }

    // MARK: 3 · Anket

    private var survey: some View {
        SurveyPageView(page: surveyPage, preferences: $preferences, routeChoice: $routeChoice,
                       me: previewMember, onPicked: scheduleAutoAdvance)
            .transition(pageTransition)
    }

    private var surveyPages: [SurveyPage] { SurveyPage.pages(isPremium: entitlements.isPremium) }
    private var surveyIndex: Int { surveyPages.firstIndex(of: surveyPage) ?? 0 }
    private var surveyFraction: Double { Double(surveyIndex) / Double(max(1, surveyPages.count - 1)) }

    private func advanceSurvey() {
        autoAdvance?.cancel()
        if surveyPage == .route, routeChoice == .no, !entitlements.isPremium, !didOfferPremium {
            didOfferPremium = true
            isShowingPaywall = true
            return
        }
        if let next = surveyPage.next(isPremium: entitlements.isPremium) {
            turn(forward: true) { surveyPage = next }
        } else {
            saveRouteChoice()
            go(.cloud)
        }
    }

    private func advanceAfterPaywall() {
        guard step == .survey, surveyPage == .route else { return }
        advanceSurvey()
    }

    /// Tek seçimli soruda seçimin animasyonu görünsün diye kısa bir bekleyişten sonra ilerler.
    private func scheduleAutoAdvance() {
        guard surveyPage.advancesOnSelection else { return }
        autoAdvance?.cancel()
        let page = surveyPage
        autoAdvance = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 300 : 650))
            guard !Task.isCancelled, step == .survey, surveyPage == page else { return }
            advanceSurvey()
        }
    }

    /// Premium değilse rota sorusu cevaplanmadan devam edilmez.
    private var needsRouteChoice: Bool { !entitlements.isPremium && routeChoice == nil }

    private func saveRouteChoice() {
        guard !entitlements.isPremium, let routeChoice else { return }
        RouteReporter.shared.setChoice(routeChoice)
        if routeChoice == .yes {
            // Daha önce bitmiş seyahatler de gönderilsin.
            Task { await RouteReporter.shared.run(store: store) }
        }
    }

    // MARK: 4 · iCloud

    private var cloud: some View {
        VStack(alignment: .leading, spacing: 20) {
            stepTitle(String(localized: "iCloud ile bağlan"), String(localized: "Seyahatlerin cihazların arasında eşitlenir ve ekibini davet edebilirsin. Veriler Apple'ın iCloud'unda, senin hesabında durur; ayrı bir sunucumuz yok."))

            HStack(spacing: 14) {
                Image(systemName: cloudSymbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(cloudStatus == .available ? Accent.green.base : Color.food)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.pulse, isActive: cloudStatus == .checking)
                    .frame(width: 44, height: 44)
                    .background((cloudStatus == .available ? Accent.green.tint : Accent.orange.tint), in: Circle())
                    .glowHalo(cloudStatus == .available, color: Accent.green.base, in: Circle())
                    .sensoryFeedback(.success, trigger: cloudStatus == .available) { _, isOn in isOn }
                VStack(alignment: .leading, spacing: 2) {
                    Text(cloudTitle).font(.tBodyStrong).foregroundStyle(Color.ink)
                    Text(cloudDetail).font(.caption).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if cloudStatus == .checking { ProgressView() }
            }
            .tray(padding: 16)

            if cloudStatus == .noAccount || cloudStatus == .unknown {
                Button {
                    Task { await checkCloud() }
                } label: {
                    Label("Tekrar kontrol et", systemImage: "arrow.clockwise")
                }
                .font(.tBodyStrong)
                .foregroundStyle(Color.ink)
            }

            notificationsRow
        }
    }

    private var notificationsRow: some View {
        let scheduler = NotificationScheduler.shared
        return Toggle(isOn: Binding(get: { scheduler.isEnabled }, set: { value in
            Task { await scheduler.setEnabled(value) }
        })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Hatırlatmalar").font(.tBodyStrong).foregroundStyle(Color.ink)
                Text(scheduler.authorizationDenied
                     ? String(localized: "Bildirim izni kapalı; Ayarlar > Gezzy'den açabilirsin.")
                     : String(localized: "Valiz, uçuş, günün planı ve ekipten gelen değişiklikler."))
                    .font(.caption)
                    .foregroundStyle(Color.ink2)
            }
        }
        .tint(Color.success)
        .tray(padding: 16)
    }

    private var cloudSymbol: String {
        switch cloudStatus {
        case .available: "checkmark.icloud.fill"
        case .checking: "icloud"
        default: "exclamationmark.icloud.fill"
        }
    }

    private var cloudTitle: String {
        switch cloudStatus {
        case .checking: "iCloud kontrol ediliyor…"
        case .available: String(localized: "iCloud bağlı")
        case .noAccount: String(localized: "iCloud'a giriş yapılmamış")
        case .restricted: String(localized: "iCloud bu cihazda kısıtlı")
        case .unknown: String(localized: "iCloud'a ulaşılamadı")
        }
    }

    private var cloudDetail: String {
        switch cloudStatus {
        case .checking: "Bir saniye."
        case .available: String(localized: "Hesabın bu iCloud kimliğine bağlandı; seyahatlerin eşitlenecek ve paylaşabileceksin.")
        case .noAccount: String(localized: "Ayarlar > [adın] > iCloud'dan giriş yap. O zamana kadar uygulama yalnızca bu cihazda çalışır.")
        case .restricted: String(localized: "Ekran Süresi ya da kurum ayarları iCloud'u kısıtlıyor; uygulama yalnızca bu cihazda çalışır.")
        case .unknown: String(localized: "İnternet bağlantını kontrol edip tekrar dene; uygulama bu sırada yerel çalışır.")
        }
    }

    private func checkCloud() async {
        cloudStatus = .checking
        do {
            switch try await CloudConfig.container.accountStatus() {
            case .available:
                cloudStatus = .available
                cloudUserID = try? await CloudConfig.container.userRecordID().recordName
            case .noAccount: cloudStatus = .noAccount
            case .restricted: cloudStatus = .restricted
            default: cloudStatus = .unknown
            }
        } catch {
            cloudStatus = .unknown
        }
    }

    private func finishSetup() {
        store.completeOnboarding(profile: profile, preferences: preferences, cloudUserID: cloudUserID)
        // Açılışta iCloud yoktu ama şimdi bağlandıysa eşitlemeyi başlat.
        if cloudStatus == .available && !CloudSync.shared.isAvailable {
            Task { await CloudSync.shared.start(with: store) }
        }
    }

    // MARK: 5 · Hazır

    private var done: some View {
        VStack(alignment: .leading, spacing: 20) {
            AvatarView(member: store.me, size: 72)
                .glowHalo(true, color: Accent.orange.base, in: Circle())
                .padding(.top, 16)
                .staggered(0)
            stepTitle(String(localized: "Hazırsın, \(store.me.name)!"),
                      cloudStatus == .available
                        ? String(localized: "Profilin iCloud hesabına bağlandı. İlk seyahatini planla ya da bir arkadaşının davetini aç.")
                        : String(localized: "Profilin bu cihazda hazır. iCloud'a giriş yapınca seyahatlerin kendiliğinden eşitlenmeye başlar."))
            .staggered(1)
            VStack(alignment: .leading, spacing: 10) {
                tip("hand.tap.fill", String(localized: "Bir seyahat kartına dokun; plan, bütçe, valiz ve vize sekmeleri açılır."))
                tip("person.crop.circle", String(localized: "Sağ üstteki avatarından profiline, pasaportuna ve gezdiğin ülkelere ulaşırsın."))
                tip("square.and.arrow.up", String(localized: "Ekip sekmesinden seyahati iCloud ile paylaşıp arkadaşlarını davet et."))
            }
            .tray(padding: 16)
            .staggered(2)
        }
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Color.ink2).frame(width: 22)
            Text(text).font(.tBody).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stepTitle(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.tHeadline).foregroundStyle(Color.ink)
            Text(subtitle).font(.tBody).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
        }
    }
}
