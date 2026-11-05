# Onboarding survey motion + animated in-app hints

**Date:** 2026-11-05 · **Branch suggestion:** `feature/onboarding-motion`
**Target:** iOS 17.0 (from `ios/project.yml`) — everything below uses iOS 17 APIs; iOS 18-only effects are gated with `if #available`.

## Why

- Survey today (`OnboardingView.survey`) is one scrolling page: three chip groups + route prompt. Works, but flat — no sense of progress inside the step, no payoff for answering.
- After onboarding, the only guidance is three static `tip(...)` rows on the "done" step. Gestures people don't discover on their own (deck swipe, stop reorder / check-off, map picker bubble, share-sheet import, receipt scan) have no in-context hint.
- App already has strong motion language (stamp ceremony, trip deck, tint glow). Onboarding and hints should speak the same language.

## Note on Remotion

Remotion renders **videos** with React; it can't drive SwiftUI screens. All in-app work below is native SwiftUI. Where Remotion fits: an **App Store preview video / social clip** of the new onboarding (Phase 4, optional), built from the finished screens' design tokens (`design/tokens.json`).

---

## Phase 1 — Survey redesign (one question per screen)

Split `.survey` into sub-pages inside the same step so the top progress bar stays at 5 steps.

```
OnboardingView.Step.survey
 └─ SurveyFlow (new file: Features/Onboarding/SurveyFlow.swift)
     ├─ .companion   "Genelde kiminle?"
     ├─ .frequency   "Yılda kaç kez yurt dışına çıkıyorsun?"
     ├─ .interests   "En çok neyde yardım istersin?"
     ├─ .route       RouteSharingPrompt (non-premium only)
     └─ .persona     result card (reward screen)
```

### 1.1 Companion — avatar cluster cards
- 2×2 grid of large cards. Each card shows an animated avatar cluster: solo = 1, partner = 2, friends = 3, family = 4 (uses `AvatarView` with the user's color from the profile step, so it feels personal).
- On select: card scales 1.0 → 1.04 → 1.0 (spring), avatars "hop" in order via `PhaseAnimator`, `.sensoryFeedback(.selection, trigger:)`.
- Single choice → auto-advance after 450 ms (cancel if the user taps another card).

### 1.2 Frequency — passport stamps counter
- Three options shown as a stack of passport stamps (reuse `StampImprint` look at small size): 1, 2–3, 4+ stamps.
- Selecting stamps them down one by one (`KeyframeAnimator`: drop, squash, settle) with `.impact(weight: .light)` per stamp.
- Auto-advance like 1.1.

### 1.3 Interests — ranked tiles
- Five tiles with SF Symbol per interest (`map.fill`, `chart.pie.fill`, `person.text.rectangle.fill`, `suitcase.fill`, `photo.stack.fill`).
- On toggle: symbol `.symbolEffect(.bounce, value:)` and a checkmark badge. (Selection order no longer matters: trips always open on Plan — decided 2026-11-05.)
- Multi-choice → explicit "Devam" button (no auto-advance).

### 1.4 Route sharing
- Keep `RouteSharingPrompt` logic and paywall-on-"Hayır" behavior untouched; only wrap it in the same page transition.

### 1.5 Persona card (new reward screen)
- Builds a ticket-style card from the answers, e.g. *"Ekip kaptanı · 2–3 kez · İlgi: Bütçe, Valiz"*.
- Animation: card slides up, lines of text type in one by one (`PhaseAnimator`), then the stamp ceremony stamps it with the first interest's icon (reuse `StampCeremony` in a compact mode, heavy haptic).

### 1.6 Header progress
- Replace the capsule dots during the survey with a small plane moving along a dotted line (sub-page progress), dots return on other steps. Plane position animates with `.spring(duration: 0.5)`.

### 1.7 Transitions
- Sub-page transition: push with slight 3D tilt (`rotation3DEffect` 8°) + opacity; back reverses direction (track a `direction` state — current code always moves trailing→leading, even on back).
- Fix same issue for the main `go(_:)` steps.

### Logic (GezzyKit, testable)
- `TravelPreferences.persona` → `TravelPersona { title, subtitle, symbol }`, pure function of answers. Add tests in `OnboardingTests.swift` for each companion × first-interest combo + empty answers.
- `SurveyPage` enum + `next(after:isPremium:)` so page order (route page skipped for premium) is unit-tested, not buried in the view.

---

## Phase 2 — Animated hints system (TipKit + coach gestures)

### 2.1 Infrastructure
- `Tips.configure([.displayFrequency(.daily), .datastoreLocation(.applicationDefault)])` in `GezzyApp.init`.
- `GezzyTipStyle: TipViewStyle` matching the tray look (`.tray`, `Color.ink`, `tBodyStrong`) — default TipKit style clashes with the design system.
- New folder `Features/Hints/` with one file per tip group.
- `CoachGesture` view: animated ghost hand (`hand.point.up.left.fill`) that loops a gesture (swipe / long-press-drag / tap) over the target via `KeyframeAnimator`. Used inside or beside tips. With Reduce Motion: static arrow + text, no loop.
- Profile → "İpuçlarını yeniden göster" row calls `Tips.resetDatastore()` (needs relaunch; show a note).
- Debug: `-showAllTips` launch arg → `Tips.showAllTipsForTesting()`.

### 2.2 Tips (first wave)

| Tip | Where | Trigger rule | Animation |
|---|---|---|---|
| Swipe the deck | `TripDeck` | ≥ 2 trips, never swiped | ghost hand swipes left, top card nudges 12 pt and springs back |
| Reorder & check off stops | `PlanSection` | ≥ 3 stops in a day, no reorder event | long-press-drag ghost on 2nd row; checkmark draws itself |
| Map picker bubble | `PlacePickerSheet` | first time sheet opens | pin drops, bubble pops (scale from anchor) |
| Import from share sheet | Trips / reservations | no flight added after 2 days | phone glyph → share icon → ticket flies in |
| Scan a receipt | `ExpenseSheets` | 3 manual expenses entered | camera frame corners sweep in |
| Invite crew | Crew tab | `companion` is friends/family and trip unshared | avatars slide together |

- Rules via TipKit `#Rule` with `Tips.Event` (e.g. `stopReordered`, `deckSwiped`, `expenseAddedManually`) and `@Parameter` (e.g. `tripCount`). Donate events at the existing action sites.
- Survey answers set priority: first interest's tip shows first; other tips wait (`displayFrequency` + `Tips.MaxDisplayCount(1)` for gesture tips).
- Replace the static tips on the "done" step with a short animated preview of the first 2 tips the user will see.

### 2.3 Rules for not being annoying
- Max one tip on screen; never during the stamp ceremony or a sheet transition.
- A tip invalidates itself the moment the user does the action (`tip.invalidate(reason: .actionPerformed)`).
- No tips in the first 10 s of a session after onboarding.

---

## Phase 3 — Polish & accessibility
- Every new animation reads `@Environment(\.accessibilityReduceMotion)`; fallback = crossfade, no loops, no 3D tilt.
- VoiceOver: cards announce selected state + rank ("Bütçe ve masraf, 1. sırada"); coach gestures hidden from accessibility, tip text carries the meaning.
- Dynamic Type: card grid falls back to a single column at accessibility sizes.
- Localize new strings in the string catalog (Turkish source, existing `String(localized:)` pattern).
- Performance: no `TimelineView` loops off-screen; `PhaseAnimator` with `trigger:` only, not infinite, except the coach hand (stops when tip hides).

## Phase 4 — Optional: Remotion promo video
- Small Remotion project in `design/promo/` (separate from the iOS app) recreating the survey → persona stamp flow from `design/tokens.json` for an App Store preview (886×1920, ≤ 30 s) and a social cut.

---

## Order of work & checkpoints
1. GezzyKit: `TravelPersona`, `SurveyPage` + tests → `swift test` in `ios/Packages/GezzyKit`.
2. `SurveyFlow` scaffolding with plain transitions; wire into `OnboardingView`; keep save/route/paywall behavior identical. ✔ build + run in simulator.
3. Per-page animations (1.1 → 1.3), then persona card (1.5), then header plane (1.6). ✔ simulator check with Reduce Motion on/off.
4. TipKit infra + `GezzyTipStyle` + `CoachGesture`.
5. Tips one at a time, donating events at action sites. ✔ `-showAllTips` pass.
6. Accessibility pass, string catalog.
7. (Optional) Remotion promo.

## Files touched
- New: `Features/Onboarding/SurveyFlow.swift`, `Features/Onboarding/SurveyCards.swift`, `Features/Onboarding/PersonaCard.swift`, `Features/Hints/*.swift`, `DesignSystem/CoachGesture.swift`
- Edit: `OnboardingView.swift`, `GezzyApp.swift`, `TripDeck.swift`, `TripDetailView.swift`, `PlanSection.swift`, `PlacePickerSheet.swift`, `ExpenseSheets.swift`, Crew view, Profile view, `GezzyKit/Onboarding.swift`, `OnboardingTests.swift`
- No CloudKit schema change (preferences + tip state stay on device).

## Open questions
- Auto-advance on single-choice pages: yes (faster) or always explicit "Devam"?
- Persona titles: playful ("Ekip kaptanı") or plain ("Arkadaşlarla seyahat")?
- Should "Şimdilik geç" skip the whole survey (current) or only the current question?
