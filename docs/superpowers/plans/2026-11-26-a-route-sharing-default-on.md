# A · Rota paylaşımı varsayılan açık — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rota raporu herkeste (premium dahil) varsayılan açık olsun; izin sorusu kalksın, Profil'deki kapatma anahtarı kalsın.

**Architecture:** Seçimin yorumu ve rapor durumunun (eski `skippedPremium` dahil) çözümü saf koda (`GezzyKit/RouteSharing.swift`) taşınır ve test edilir. `RouteReporter` premium dallarını bırakır; arayüzde soru sayfaları bilgi notuna dönüşür, paywall'daki gizlilik vaadi kalkar.

**Tech Stack:** Swift (5 dil modu), SwiftUI, XCTest (GezzyKit SPM paketi), xcodegen.

Spec: `docs/superpowers/specs/2026-11-26-trip-feedback-memories-upload-design.md` § A.

## Global Constraints

- iOS deployment target 17.0; kullanıcıya görünen metinler Türkçe, `String(localized:)` / `LocalizedStringKey`.
- Açıkça `.no` seçmiş kullanıcının tercihi değiştirilmez.
- Kayıtlı rapor durumları (`gezzy.routeReports.v1`) okunabilir kalmalı; eski `skippedPremium` → `.pending(lastAttempt: nil)`.
- Testler: `swift test --package-path ios/Packages/GezzyKit`. Uygulama derlemesi:
  `cd ios && xcodegen generate && xcodebuild -project Gezzy.xcodeproj -scheme Gezzy -destination 'generic/platform=iOS Simulator' build -quiet`.
- Commit mesajları İngilizce, sonunda `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

---

### Task 1: Saf kural — `RouteSharing` ve `RouteReportState`

**Files:**
- Create: `ios/Packages/GezzyKit/Sources/GezzyKit/RouteSharing.swift`
- Test: `ios/Packages/GezzyKit/Tests/GezzyKitTests/RouteSharingTests.swift`

**Interfaces:**
- Produces: `RouteSharing.isEnabled(storedChoice: String?) -> Bool`; `public enum RouteReportState: Codable, Equatable, Sendable { case pending(lastAttempt: Date?), sent, rejected, withdrawn }` — JSON biçimi Swift'in sentezlediğiyle aynı (`{"sent":{}}`, `{"pending":{"lastAttempt":…}}`).

- [ ] **Step 1: Failing test**

```swift
import XCTest
@testable import GezzyKit

final class RouteSharingTests: XCTestCase {
    func testNilChoiceIsOnExplicitNoStaysOff() {
        XCTAssertTrue(RouteSharing.isEnabled(storedChoice: nil))
        XCTAssertTrue(RouteSharing.isEnabled(storedChoice: "yes"))
        XCTAssertFalse(RouteSharing.isEnabled(storedChoice: "no"))
    }

    private func decode(_ json: String) throws -> RouteReportState {
        try JSONDecoder().decode(RouteReportState.self, from: Data(json.utf8))
    }

    func testLegacySkippedPremiumBecomesPending() throws {
        XCTAssertEqual(try decode(#"{"skippedPremium":{}}"#), .pending(lastAttempt: nil))
    }

    func testDecodesSynthesizedFormat() throws {
        XCTAssertEqual(try decode(#"{"sent":{}}"#), .sent)
        XCTAssertEqual(try decode(#"{"rejected":{}}"#), .rejected)
        XCTAssertEqual(try decode(#"{"withdrawn":{}}"#), .withdrawn)
        XCTAssertEqual(try decode(#"{"pending":{}}"#), .pending(lastAttempt: nil))
        XCTAssertEqual(try decode(#"{"pending":{"lastAttempt":100}}"#), .pending(lastAttempt: Date(timeIntervalSinceReferenceDate: 100)))
    }

    func testRoundTrip() throws {
        for state in [RouteReportState.sent, .rejected, .withdrawn, .pending(lastAttempt: nil),
                      .pending(lastAttempt: Date(timeIntervalSinceReferenceDate: 42))] {
            let data = try JSONEncoder().encode(state)
            XCTAssertEqual(try JSONDecoder().decode(RouteReportState.self, from: data), state)
        }
    }

    func testUnknownThrows() {
        XCTAssertThrowsError(try decode(#"{"other":{}}"#))
    }
}
```

- [ ] **Step 2: Run, expect FAIL** — `swift test --package-path ios/Packages/GezzyKit --filter RouteSharingTests` → "cannot find 'RouteSharing' in scope".

- [ ] **Step 3: Implement**

```swift
import Foundation

/// Rota raporu izni: seçim yapılmamışsa açık sayılır; yalnızca açıkça "Hayır" kapatır.
public enum RouteSharing {
    public static func isEnabled(storedChoice: String?) -> Bool { storedChoice != "no" }
}

/// Bir seyahatin rota raporu durumu. Eski sürümlerin `skippedPremium` kaydı `pending` olarak okunur
/// (premium artık rapordan muaf değil).
public enum RouteReportState: Codable, Equatable, Sendable {
    case pending(lastAttempt: Date?), sent, rejected, withdrawn

    private enum CodingKeys: String, CodingKey { case pending, sent, rejected, withdrawn, skippedPremium }
    private enum PendingKeys: String, CodingKey { case lastAttempt }
    private enum EmptyKeys: CodingKey {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.pending) {
            let pending = try container.nestedContainer(keyedBy: PendingKeys.self, forKey: .pending)
            self = .pending(lastAttempt: try pending.decodeIfPresent(Date.self, forKey: .lastAttempt))
        } else if container.contains(.sent) {
            self = .sent
        } else if container.contains(.rejected) {
            self = .rejected
        } else if container.contains(.withdrawn) {
            self = .withdrawn
        } else if container.contains(.skippedPremium) {
            self = .pending(lastAttempt: nil)
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bilinmeyen rapor durumu"))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .pending(let lastAttempt):
            var pending = container.nestedContainer(keyedBy: PendingKeys.self, forKey: .pending)
            try pending.encodeIfPresent(lastAttempt, forKey: .lastAttempt)
        case .sent: _ = container.nestedContainer(keyedBy: EmptyKeys.self, forKey: .sent)
        case .rejected: _ = container.nestedContainer(keyedBy: EmptyKeys.self, forKey: .rejected)
        case .withdrawn: _ = container.nestedContainer(keyedBy: EmptyKeys.self, forKey: .withdrawn)
        }
    }
}
```

- [ ] **Step 4: Run, expect PASS** — same command.

- [ ] **Step 5: Commit**

```bash
git add ios/Packages/GezzyKit/Sources/GezzyKit/RouteSharing.swift ios/Packages/GezzyKit/Tests/GezzyKitTests/RouteSharingTests.swift
git commit -m "Add default-on route sharing rule and legacy-tolerant report state"
```

---

### Task 2: `RouteReporter` premium dallarını bırakır

**Files:**
- Modify: `ios/Gezzy/Store/RouteReporter.swift`

**Interfaces:**
- Consumes: `RouteSharing.isEnabled(storedChoice:)`, `RouteReportState` (Task 1).
- Produces: `RouteReporter.isEnabled: Bool` (hesaplanan), `RouteReporter.explanation: LocalizedStringKey` (static), `typealias State = RouteReportState`. `Choice` ve `setChoice(_:)` kalır. `State.skippedPremium` artık yok.

- [ ] **Step 1: Durum tipini değiştir.** `enum State: Codable, Equatable { … }` bloğunu sil, yerine:

```swift
    typealias State = RouteReportState

    /// Seçim yapılmamışsa açık; yalnızca açıkça "Hayır" kapatır.
    var isEnabled: Bool { RouteSharing.isEnabled(storedChoice: choice?.rawValue) }

    /// Her yerde aynı açıklama (tek yerelleştirme anahtarı).
    static let explanation: LocalizedStringKey = "Seyahat bitince — daha önce bitmiş seyahatlerin dahil — gittiğin yerler, sırası ve saatleri, kaç gece ve kaç kişi olduğun, harcama tutarların Gezzy'ye gider. Adın, otelin, uçuşun ve harcama başlıkların gitmez. Profil'den istediğin zaman kapatabilirsin."
```

Dosyanın başına `import SwiftUI` ekle (`LocalizedStringKey` için). Sınıf açıklamasını "Biten seyahatlerin anonim rota raporunu, kullanıcı kapatmadıysa sunucuya gönderir." yap.

- [ ] **Step 2: `run(store:)` başını değiştir:**

```swift
    func run(store: TripStore) async {
        guard !isRunning, !entriesUnreadable, isEnabled else { return }
        isRunning = true
        defer { isRunning = false }
```

(`entitlements` / `hasLoaded` / premium dalı silinir.) Döngüdeki `case .sent, .rejected, .withdrawn, .skippedPremium: continue` → `case .sent, .rejected, .withdrawn: continue`. `catch` içindeki `if isExcluded(trip) || Entitlements.shared.isPremium` → `if isExcluded(trip)`.

- [ ] **Step 3: Premium yardımcılarını sil / sadeleştir:**
  - `skipEndedTrips(in:)` fonksiyonunu tamamen sil.
  - `stopUnwanted` gövdesi yalnızca `await undoIfWithdrawn(trip, reportID: reportID, contribution: contribution)`.
  - `isExcluded`: `excludedThisSession.contains(trip.id) || state(for: trip.id) == .withdrawn`
  - `isStillWanted`: `isEnabled && !isExcluded(trip)`
  - Yorumlardaki "premium" ifadelerini temizle.

- [ ] **Step 4: Derleme hatalarını göreceğin yerleri listele:** `grep -rn "skippedPremium\|RouteSharingPrompt.explanation\|reporter.choice == .yes" ios/Gezzy` — Task 3 bunları düzeltir; bu task'ta yalnızca `RouteReporter.swift` değişir. Commit'i Task 3 ile birlikte at (tek derlenebilir durum).

---

### Task 3: Arayüz — soru kalkar, bilgi notu, Profil anahtarı, paywall vaadi

**Files:**
- Delete: `ios/Gezzy/Features/Premium/RouteSharingPrompt.swift`
- Modify: `ios/Gezzy/Features/Profile/ProfileView.swift` (`privacyCard`)
- Modify: `ios/Gezzy/Features/Memories/CommunityShareCard.swift:30-41`
- Modify: `ios/Gezzy/Features/Trips/TripsView.swift:29-43, 161-185`
- Modify: `ios/Gezzy/Features/Onboarding/OnboardingView.swift` (route seçimi ve paywall)
- Modify: `ios/Gezzy/Features/Onboarding/SurveyFlow.swift` (`SurveyPageView`, `RoutePage`)
- Modify: `ios/Gezzy/Features/Premium/PaywallSheet.swift` (`Reason`, `title`, `benefitList`, `highlightedBenefit`)
- Modify: `ios/Packages/GezzyKit/Sources/GezzyKit/Onboarding.swift:84-106`
- Test: `ios/Packages/GezzyKit/Tests/GezzyKitTests/OnboardingTests.swift:38-44`

**Interfaces:**
- Consumes: `RouteReporter.isEnabled`, `RouteReporter.explanation` (Task 2).
- Produces: `SurveyPage.pages: [SurveyPage]` (static, parametresiz), `SurveyPage.next() -> SurveyPage?`, `SurveyPage.previous() -> SurveyPage?`.

- [ ] **Step 1: OnboardingTests'i güncelle (failing):** 38-44. satırları şununla değiştir:

```swift
        XCTAssertEqual(SurveyPage.pages, [.companion, .frequency, .interests, .route, .persona])
        XCTAssertEqual(SurveyPage.interests.next(), .route)
        XCTAssertEqual(SurveyPage.persona.previous(), .route)
        XCTAssertNil(SurveyPage.persona.next())
        XCTAssertNil(SurveyPage.companion.previous())
```

Run `swift test --package-path ios/Packages/GezzyKit --filter OnboardingTests` → FAIL (derleme).

- [ ] **Step 2: `SurveyPage`'i sadeleştir** (`Onboarding.swift`):

```swift
public enum SurveyPage: Int, CaseIterable, Sendable {
    case companion, frequency, interests, route, persona

    /// Rota sayfası herkese gösterilir (bilgi notu; soru değil).
    public static var pages: [SurveyPage] { allCases }

    public func next() -> SurveyPage? {
        guard let index = Self.pages.firstIndex(of: self), index + 1 < Self.pages.count else { return nil }
        return Self.pages[index + 1]
    }

    public func previous() -> SurveyPage? {
        guard let index = Self.pages.firstIndex(of: self), index > 0 else { return nil }
        return Self.pages[index - 1]
    }

    /// Tek seçimli sorularda seçim yapılınca kendiliğinden sonraki sayfaya geçilir.
    public var advancesOnSelection: Bool { self == .companion || self == .frequency }
}
```

Run tests → PASS.

- [ ] **Step 3: Onboarding route sayfası bilgi notu olur** (`SurveyFlow.swift`):
  - `SurveyPageView`'dan `@Binding var routeChoice` sil; `case .route: RoutePage()`.
  - `RoutePage` gövdesi:

```swift
private struct RoutePage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            RouteSketch()
                .frame(height: 150)
                .frame(maxWidth: .infinity)
                .tray(padding: 0)
                .staggered(0)
            VStack(alignment: .leading, spacing: 10) {
                Label("Rotan başkalarına ilham olur", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    .font(.tBodyStrong)
                    .foregroundStyle(Color.ink)
                Text(RouteReporter.explanation)
                    .font(.caption)
                    .foregroundStyle(Color.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .staggered(1)
        }
    }
}
```

- [ ] **Step 4: `OnboardingView.swift`:**
  - Sil: `routeChoice`, `isShowingPaywall`, `didOfferPremium` state'leri; `.sheet(isPresented: $isShowingPaywall …) { PaywallSheet(reason: .dataSharingDeclined) }` bloğu ve yorumu; `advanceAfterPaywall()`; `needsRouteChoice`; `saveRouteChoice()`.
  - `SurveyPageView(page: surveyPage, preferences: $preferences, me: previewMember, onPicked: scheduleAutoAdvance)`.
  - `surveyPages` → `SurveyPage.pages`; `surveyPage.next(isPremium: …)` → `surveyPage.next()`; `previous(isPremium:)` → `previous()` (`grep -n "isPremium:" ios/Gezzy/Features/Onboarding/OnboardingView.swift` ile hepsini bul).
  - `advanceSurvey()`:

```swift
    private func advanceSurvey() {
        autoAdvance?.cancel()
        if let next = surveyPage.next() {
            turn(forward: true) { surveyPage = next }
        } else {
            // Daha önce bitmiş seyahatler de gönderilsin (kullanıcı kapatmadıysa).
            Task { await RouteReporter.shared.run(store: store) }
            go(.cloud)
        }
    }
```

  - 144-146 ve 196. satırlardaki `needsRouteChoice` koşullarını kaldır: `.disabled(false)` / `.opacity(1)` satırlarını sil, `.lightSweep(surveyPage == .persona || surveyPage == .route, …)`, `else if step == .survey {`.

- [ ] **Step 5: `TripsView.swift`:** `routeSharingPrompted`, `isAskingRouteSharing`, `paywallAfterRoutePrompt`, `isShowingSharingPaywall`, `shouldAskRouteSharing` ve 161-185 arasındaki `.task { … shouldAskRouteSharing … }`, `.sheet(isPresented: $isAskingRouteSharing …)`, `.sheet(isPresented: $isShowingSharingPaywall …)` bloklarını sil. (`.task` yalnızca bu iş için varsa tamamen gider.)

- [ ] **Step 6: Profil anahtarı** (`ProfileView.privacyCard`):

```swift
    /// Gizlilik: rota raporu. Varsayılan açık; kapatılabilir.
    private var privacyCard: some View {
        let reporter = RouteReporter.shared
        return VStack(alignment: .leading, spacing: 10) {
            Text("Gizlilik").font(.tCaption).foregroundStyle(Color.ink2)
            Toggle(isOn: Binding(
                get: { reporter.isEnabled },
                set: { isOn in
                    reporter.setChoice(isOn ? .yes : .no)
                    if isOn { Task { await reporter.run(store: store) } }
                })) {
                Text("Rotamı Gezzy ile paylaş").font(.tBodyStrong).foregroundStyle(Color.ink)
            }
            .tint(Color.success)
            Text(RouteReporter.explanation)
                .font(.caption)
                .foregroundStyle(Color.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .tray()
    }
```

`entitlements` yalnızca burada kullanılıyorsa (`grep -n entitlements ProfileView.swift`) dokunma; başka yerde kullanılıyor olabilir.

- [ ] **Step 7: `CommunityShareCard.reportStatus`:**

```swift
        case .sent: return .sent
        case .withdrawn: return .notSent
        case .rejected: return nil
        case .pending, nil:
            guard reporter.isEnabled, RouteReport.willSend(trip: trip, me: store.me.id) else { return nil }
            return .pending
```

`entitlements` artık kullanılmıyorsa `@Environment(Entitlements.self)` satırını sil.

- [ ] **Step 8: Paywall:**
  - `enum Reason { case tripLimit, offlineMaps, autoPlan, profile, branding }`
  - `title` ve `highlightedBenefit` switch'lerinden `.dataSharingDeclined` kollarını sil.
  - `benefitList`:

```swift
    private var benefitList: [Benefit] {
        [
            Benefit(id: "trips", symbol: "infinity", title: String(localized: "Sınırsız seyahat"), accent: .blue),
            Benefit(id: "maps", symbol: "map.fill", title: String(localized: "Çevrimdışı harita"), accent: .green),
            Benefit(id: "route", symbol: "wand.and.stars", title: String(localized: "Otomatik rota"), accent: .purple),
            Benefit(id: "branding", symbol: "sparkles", title: String(localized: "İşaretsiz kartlar"), accent: .orange),
        ]
    }
```

  - `grep -rn "dataSharingDeclined\|\"privacy\"" ios/Gezzy` → boş olmalı.

- [ ] **Step 9: Sil ve derle:**

```bash
git rm ios/Gezzy/Features/Premium/RouteSharingPrompt.swift
grep -rn "RouteSharingPrompt\|skippedPremium\|routeChoice" ios/Gezzy   # boş olmalı
cd ios && xcodegen generate && xcodebuild -project Gezzy.xcodeproj -scheme Gezzy -destination 'generic/platform=iOS Simulator' build -quiet
swift test --package-path Packages/GezzyKit
```

Expected: BUILD SUCCEEDED, tüm testler PASS.

- [ ] **Step 10: Simülatörde elle doğrula:** temiz kurulumda onboarding'in rota sayfası bilgi notu gösterir ve Devam aktiftir; Profil → Gizlilik anahtarı açık gelir; kapatınca kapalı kalır (uygulamayı yeniden başlatıp kontrol et).

- [ ] **Step 11: Commit**

```bash
git add -A ios/Gezzy ios/Packages/GezzyKit
git commit -m "Make route sharing default-on for everyone and drop the opt-in prompt"
```
