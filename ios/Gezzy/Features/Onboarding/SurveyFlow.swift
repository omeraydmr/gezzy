import SwiftUI
import GezzyKit

/// İlk açılış anketinin tek bir sayfası. Her soru ayrı sayfada, kendi animasyonuyla sorulur;
/// sayfa sırası ve geçişler `OnboardingView` tarafından yönetilir.
struct SurveyPageView: View {
    let page: SurveyPage
    @Binding var preferences: TravelPreferences
    @Binding var routeChoice: RouteReporter.Choice?
    /// Profil adımında seçilen ad ve renk; kişi kümelerinde kullanıcının kendisi gösterilir.
    let me: Member
    /// Tek seçimli sorularda seçim yapılınca çağrılır.
    let onPicked: () -> Void

    var body: some View {
        switch page {
        case .companion: CompanionPage(selection: $preferences.companion, me: me, onPicked: onPicked)
        case .frequency: FrequencyPage(selection: $preferences.frequency, onPicked: onPicked)
        case .interests: InterestsPage(preferences: $preferences)
        case .route: RoutePage(choice: $routeChoice)
        case .persona: PersonaPage(preferences: preferences, me: me)
        }
    }
}

// MARK: - Ortak

private struct SurveyHeading: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.tHeadline).foregroundStyle(Color.ink)
            if let subtitle {
                Text(subtitle).font(.tBody).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Seçim kartı zemini: seçilince koyu çerçeve ve köşede onay işareti.
private struct ChoiceCardStyle: ViewModifier {
    let isOn: Bool
    var accent: Color = .ink

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.tray, style: .continuous) }

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity)
            .cardBackground(Color.tray, in: shape)
            .lightSweep(isOn, in: shape, color: accent, intensity: 0.22)
            .glowHalo(isOn, color: accent, in: shape)
            .overlay {
                RoundedRectangle(cornerRadius: Radius.tray, style: .continuous)
                    .strokeBorder(Color.ink, lineWidth: isOn ? 2.5 : 0)
            }
            .overlay(alignment: .topTrailing) {
                if isOn {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Color.ink)
                        .padding(10)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .scaleEffect(isOn ? 1 : 0.97)
            .animation(.spring(duration: 0.35, bounce: 0.45), value: isOn)
            .contentShape(RoundedRectangle(cornerRadius: Radius.tray, style: .continuous))
    }
}

// MARK: - 1 · Kiminle

private struct CompanionPage: View {
    @Binding var selection: TravelPreferences.Companion?
    let me: Member
    let onPicked: () -> Void

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SurveyHeading(title: String(localized: "Genelde kiminle?"),
                          subtitle: String(localized: "Birkaç kısa soru; uygulamayı sana göre açarız. Tercihlerin cihazında kalır."))
                .staggered(0)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(Array(TravelPreferences.Companion.allCases.enumerated()), id: \.element) { index, value in
                    card(value, accent: Accent.cycle(index).base)
                        .staggered(index + 1, from: index.isMultiple(of: 2) ? .leading : .trailing)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func card(_ value: TravelPreferences.Companion, accent: Color) -> some View {
        let isOn = selection == value
        return Button {
            let picked = selection != value
            selection = picked ? value : nil
            if picked { onPicked() }
        } label: {
            VStack(spacing: 14) {
                AvatarCluster(members: cluster(for: value), hop: isOn)
                    .frame(height: 62)
                Text(Self.title(value))
                    .font(.tBodyStrong)
                    .foregroundStyle(Color.ink)
            }
            .padding(.vertical, 22)
            .modifier(ChoiceCardStyle(isOn: isOn, accent: accent))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.title(value))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Kümenin ilk kişisi kullanıcının kendisi; diğerleri temsili.
    private func cluster(for value: TravelPreferences.Companion) -> [Member] {
        let others: [(String, Int)] = switch value {
        case .solo: []
        case .partner: [("E", me.colorIndex + 3)]
        case .friends: [("D", me.colorIndex + 1), ("A", me.colorIndex + 4)]
        case .family: [("A", me.colorIndex + 2), ("B", me.colorIndex + 5), ("Ç", me.colorIndex + 1)]
        }
        return [me] + others.map { Member(name: $0.0, colorIndex: $0.1) }
    }

    static func title(_ value: TravelPreferences.Companion) -> String {
        switch value {
        case .solo: String(localized: "Yalnız")
        case .partner: String(localized: "Partnerimle")
        case .friends: String(localized: "Arkadaşlarla")
        case .family: String(localized: "Ailemle")
        }
    }
}

/// Üst üste binen avatarlar; seçilince sırayla zıplarlar.
private struct AvatarCluster: View {
    let members: [Member]
    let hop: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hops = 0

    var body: some View {
        HStack(spacing: -14) {
            ForEach(Array(members.enumerated()), id: \.element.id) { index, member in
                AvatarView(member: member, size: index == 0 ? 50 : 42)
                    .zIndex(Double(members.count - index))
                    .keyframeAnimator(initialValue: CGFloat(0), trigger: hops) { content, lift in
                        content.offset(y: lift)
                    } keyframes: { _ in
                        KeyframeTrack {
                            LinearKeyframe(0, duration: 0.07 * Double(index) + 0.01)
                            SpringKeyframe(-14, duration: 0.16, spring: .snappy)
                            SpringKeyframe(0, duration: 0.45, spring: .bouncy(extraBounce: 0.2))
                        }
                    }
            }
        }
        .accessibilityHidden(true)
        .onChange(of: hop) { _, isOn in
            if isOn && !reduceMotion { hops += 1 }
        }
    }
}

// MARK: - 2 · Sıklık

private struct FrequencyPage: View {
    @Binding var selection: TravelPreferences.Frequency?
    let onPicked: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SurveyHeading(title: String(localized: "Yılda kaç kez yurt dışına çıkıyorsun?"),
                          subtitle: String(localized: "Pasaportuna kaç damga eklediğini düşün."))
                .staggered(0)
            VStack(spacing: 12) {
                ForEach(Array(TravelPreferences.Frequency.allCases.enumerated()), id: \.element) { index, value in
                    row(value).staggered(index + 1, from: .trailing)
                }
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: selection)
    }

    private func row(_ value: TravelPreferences.Frequency) -> some View {
        let isOn = selection == value
        return Button {
            let picked = selection != value
            selection = picked ? value : nil
            if picked { onPicked() }
        } label: {
            HStack(spacing: 12) {
                Text(Self.title(value))
                    .font(.tBodyStrong)
                    .foregroundStyle(Color.ink)
                Spacer(minLength: 8)
                StampRow(count: Self.stampCount(value), isOn: isOn)
                    .padding(.trailing, 40)
            }
            .padding(.leading, 18)
            .frame(minHeight: 78)
            .modifier(ChoiceCardStyle(isOn: isOn, accent: Self.accent(value)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.title(value))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private static func accent(_ value: TravelPreferences.Frequency) -> Color {
        switch value {
        case .once: Accent.blue.base
        case .fewTimes: Accent.orange.base
        case .often: Accent.green.base
        }
    }

    private static func stampCount(_ value: TravelPreferences.Frequency) -> Int {
        switch value {
        case .once: 1
        case .fewTimes: 3
        case .often: 4
        }
    }

    static func title(_ value: TravelPreferences.Frequency) -> String {
        switch value {
        case .once: String(localized: "1 kez ya da daha az")
        case .fewTimes: String(localized: "2–3 kez")
        case .often: String(localized: "4 ve üzeri")
        }
    }
}

/// Pasaport damgaları: seçilince tek tek yukarıdan inip basılır.
private struct StampRow: View {
    let count: Int
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var presses = 0

    private static let codes = ["LIS", "ROM", "TYO", "NYC"]
    private static let colors: [Accent] = [.blue, .orange, .green, .purple]
    private static let tilts: [Double] = [0, 10, -6, 14]

    var body: some View {
        HStack(spacing: -10) {
            ForEach(0..<count, id: \.self) { index in
                StampImprint(title: Self.codes[index], subtitle: "2026",
                             color: isOn ? Self.colors[index].base : Color.ink3, scale: 0.42)
                    .rotationEffect(.degrees(Self.tilts[index]))
                    .opacity(isOn ? 1 : 0.45)
                    .keyframeAnimator(initialValue: StampDrop(), trigger: presses) { content, drop in
                        content.scaleEffect(drop.scale).opacity(drop.opacity)
                    } keyframes: { _ in
                        let delay = 0.11 * Double(index) + 0.01
                        KeyframeTrack(\.scale) {
                            LinearKeyframe(1.8, duration: delay)
                            CubicKeyframe(0.86, duration: 0.14)
                            SpringKeyframe(1, duration: 0.3, spring: .bouncy)
                        }
                        KeyframeTrack(\.opacity) {
                            LinearKeyframe(0, duration: delay)
                            LinearKeyframe(1, duration: 0.1)
                        }
                    }
            }
        }
        .accessibilityHidden(true)
        .onChange(of: isOn) { _, isOn in
            if isOn && !reduceMotion { presses += 1 }
        }
    }
}

private struct StampDrop {
    var scale: CGFloat = 1
    var opacity: Double = 1
}

// MARK: - 3 · İlgi alanları

private struct InterestsPage: View {
    @Binding var preferences: TravelPreferences

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SurveyHeading(title: String(localized: "En çok neyde yardım istersin?"),
                          subtitle: String(localized: "Birden fazla seçebilirsin."))
                .staggered(0)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(Array(TravelPreferences.Interest.allCases.enumerated()), id: \.element) { index, value in
                    tile(value).staggered(index + 1)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: preferences.interests)
    }

    private func tile(_ value: TravelPreferences.Interest) -> some View {
        let isOn = preferences.interests.contains(value)
        let accent = Self.accent(value)
        return Button {
            withAnimation(.spring(duration: 0.35, bounce: 0.4)) { preferences.toggle(value) }
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: Self.symbol(value))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(isOn ? Color.onInk : accent.base)
                    .symbolEffect(.bounce, value: isOn)
                    .frame(width: 46, height: 46)
                    .background(isOn ? accent.base : accent.tint,
                                in: RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
                Text(Self.title(value))
                    .font(.tBodyStrong)
                    .foregroundStyle(Color.ink)
                    .lineLimit(2, reservesSpace: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .cardBackground(Color.tray, in: RoundedRectangle(cornerRadius: Radius.tray, style: .continuous))
            .lightSweep(isOn, in: RoundedRectangle(cornerRadius: Radius.tray, style: .continuous), color: accent.base, intensity: 0.25)
            .glowHalo(isOn, color: accent.base, in: RoundedRectangle(cornerRadius: Radius.tray, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.tray, style: .continuous)
                    .strokeBorder(Color.ink, lineWidth: isOn ? 2.5 : 0)
            }
            .overlay(alignment: .topTrailing) {
                if isOn {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Color.ink)
                        .padding(12)
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                }
            }
            .scaleEffect(isOn ? 1 : 0.97)
            .contentShape(RoundedRectangle(cornerRadius: Radius.tray, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.title(value))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    static func title(_ value: TravelPreferences.Interest) -> String {
        switch value {
        case .planning: String(localized: "Rota ve plan")
        case .money: String(localized: "Bütçe ve masraf")
        case .visa: String(localized: "Vize ve belgeler")
        case .packing: String(localized: "Valiz")
        case .memories: String(localized: "Anılar")
        }
    }

    static func symbol(_ value: TravelPreferences.Interest) -> String {
        switch value {
        case .planning: "map.fill"
        case .money: "chart.pie.fill"
        case .visa: "person.text.rectangle.fill"
        case .packing: "bag.fill"
        case .memories: "photo.on.rectangle.angled"
        }
    }

    static func accent(_ value: TravelPreferences.Interest) -> Accent {
        switch value {
        case .planning: .green
        case .money: .orange
        case .visa: .purple
        case .packing: .blue
        case .memories: .orange
        }
    }
}

// MARK: - 4 · Rota paylaşımı

private struct RoutePage: View {
    @Binding var choice: RouteReporter.Choice?
    @Environment(Entitlements.self) private var entitlements
    private var isPremium: Bool { entitlements.isPremium }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            RouteSketch()
                .frame(height: 150)
                .frame(maxWidth: .infinity)
                .tray(padding: 0)
                .staggered(0)
            RouteSharingPrompt(choice: $choice)
                .staggered(1)
            if choice == .no && !isPremium {
                Label {
                    Text("Sorun değil. Paylaşmadan kullanmak Premium ile mümkün; Devam'a basınca seçenekleri gösteririz, istersen geçebilirsin.")
                        .font(.caption)
                        .foregroundStyle(Color.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "crown.fill").foregroundStyle(Accent.orange.base)
                }
                .tray(padding: 14)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.spring(duration: 0.35), value: choice)
    }
}

/// Üç durak arasında kendini çizen kesikli rota; her durağa varınca pin düşer.
private struct RouteSketch: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0

    private static let stops: [CGPoint] = [CGPoint(x: 0.14, y: 0.7), CGPoint(x: 0.5, y: 0.32), CGPoint(x: 0.86, y: 0.62)]
    private static let accents: [Accent] = [.green, .blue, .orange]

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let points = Self.stops.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
            ZStack {
                RoutePath(points: points)
                    .trim(from: 0, to: progress)
                    .stroke(Color.ink2, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [2, 7]))
                ForEach(points.indices, id: \.self) { index in
                    let reached = progress >= CGFloat(index) / CGFloat(points.count - 1) - 0.02
                    Image(systemName: "mappin.circle.fill")
                        .font(.system(size: 28))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Self.accents[index].base)
                        .scaleEffect(reached ? 1 : 0.2)
                        .opacity(reached ? 1 : 0)
                        .offset(y: reached ? 0 : -14)
                        .animation(.spring(duration: 0.4, bounce: 0.5), value: reached)
                        .background { if reached && !reduceMotion { PinRipple(color: Self.accents[index].base) } }
                        .position(points[index])
                }
            }
        }
        .accessibilityHidden(true)
        .onAppear {
            if reduceMotion {
                progress = 1
            } else {
                withAnimation(.easeInOut(duration: 1.4).delay(0.25)) { progress = 1 }
            }
        }
    }
}

/// Durağa varınca pinin çevresinden yayılan halka.
private struct PinRipple: View {
    let color: Color

    var body: some View {
        Circle()
            .stroke(color, lineWidth: 2)
            .frame(width: 30, height: 30)
            .phaseAnimator([false, true]) { ring, out in
                ring.scaleEffect(out ? 2.2 : 0.8).opacity(out ? 0 : 0.7)
            } animation: { out in out ? .easeOut(duration: 1.4) : .linear(duration: 0.01) }
    }
}

private struct RoutePath: Shape {
    let points: [CGPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for (from, to) in zip(points, points.dropFirst()) {
            let mid = CGPoint(x: (from.x + to.x) / 2, y: min(from.y, to.y) - 26)
            path.addQuadCurve(to: to, control: mid)
        }
        return path
    }
}

// MARK: - 5 · Yolcu kartı

private struct PersonaPage: View {
    let preferences: TravelPreferences
    let me: Member
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Kartın kaç satırının göründüğü; sonuncusu damga.
    @State private var revealed = 0
    @State private var isStamped = false

    private var persona: TravelPersona { preferences.persona }
    private var rows: [(String, String)] {
        [
            (String(localized: "Kiminle"), preferences.companion.map(CompanionPage.title) ?? "—"),
            (String(localized: "Sıklık"), preferences.frequency.map(FrequencyPage.title) ?? "—"),
            (String(localized: "İlgi"), interestsSummary),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SurveyHeading(title: String(localized: "Yolcu kartın hazır"),
                          subtitle: String(localized: "Cevapların yalnızca bu cihazda kalır."))
            card
            Label("Kartı parmağınla sürükleyip çevir", systemImage: "hand.draw")
                .font(.caption)
                .foregroundStyle(Color.ink3)
                .frame(maxWidth: .infinity)
                .opacity(isStamped && !reduceMotion ? 1 : 0)
                .animation(.easeOut(duration: 0.4).delay(0.6), value: isStamped)
        }
        .sensoryFeedback(.impact(weight: .heavy, intensity: 1), trigger: isStamped) { _, new in new }
        .task { await reveal() }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                AvatarView(member: me, size: 34)
                Text("GEZZY · YOLCU KARTI")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .tracking(1.5)
                    .foregroundStyle(Color.ink3)
                Spacer()
            }
            HStack(spacing: 14) {
                Image(systemName: Self.symbol(persona.archetype))
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Accent.blue.base)
                    .symbolEffect(.bounce, value: revealed > 0)
                    .frame(width: 52, height: 52)
                    .background(Accent.blue.tint, in: RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.title(persona.archetype)).font(.tTitle).foregroundStyle(Color.ink)
                    Text(Self.blurb(persona.archetype)).font(.caption).foregroundStyle(Color.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .modifier(Reveal(isShown: revealed >= 1, reduceMotion: reduceMotion))

            // Bilet koçanı gibi kesikli ayraç.
            Line()
                .stroke(Color.ink3.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .frame(height: 1)

            VStack(spacing: 12) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    HStack {
                        Text(row.0.uppercased(with: AppFormat.locale))
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .tracking(1)
                            .foregroundStyle(Color.ink3)
                        Spacer()
                        Text(row.1).font(.tBodyStrong).foregroundStyle(Color.ink)
                    }
                    .accessibilityElement(children: .combine)
                    .modifier(Reveal(isShown: revealed >= index + 2, reduceMotion: reduceMotion))
                }
            }
        }
        .padding(20)
        .cardBackground(Color.tray, in: RoundedRectangle(cornerRadius: Radius.tray, style: .continuous))
        .lightSweep(isStamped, in: RoundedRectangle(cornerRadius: Radius.tray, style: .continuous),
                    color: Accent.blue.base, intensity: 0.2, delay: 0.5, repeatEvery: 3.5)
        .overlay(alignment: .topTrailing) {
            // Başlık satırının sağı boş; damga oraya basılır, satırların üstüne binmez.
            StampImprint(subtitle: Date.now.formatted(.dateTime.day(.twoDigits).month(.abbreviated).year()
                .locale(AppFormat.locale)).uppercased(with: AppFormat.locale), scale: 0.55)
                .scaleEffect(isStamped ? 1 : 1.7)
                .blur(radius: isStamped || reduceMotion ? 0 : 3)
                .opacity(isStamped ? 1 : 0)
                .offset(x: 6, y: -16)
                .allowsHitTesting(false)
        }
        .glowHalo(isStamped, color: Accent.blue.base, in: RoundedRectangle(cornerRadius: Radius.tray, style: .continuous))
        .tiltCard(in: RoundedRectangle(cornerRadius: Radius.tray, style: .continuous))
        .scaleEffect(revealed == 0 && !reduceMotion ? 0.94 : 1)
    }

    private func reveal() async {
        guard revealed == 0 else { return }
        if reduceMotion {
            revealed = rows.count + 1
            isStamped = true
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        for step in 1...(rows.count + 1) {
            withAnimation(.spring(duration: 0.45, bounce: 0.3)) { revealed = step }
            try? await Task.sleep(for: .milliseconds(220))
        }
        try? await Task.sleep(for: .milliseconds(200))
        withAnimation(.spring(duration: 0.28, bounce: 0.25)) { isStamped = true }
    }

    /// Seçilen ilgilerin kısa adları; ikiden fazlası "+n" olarak gösterilir.
    private var interestsSummary: String {
        let names = preferences.interests.map(Self.shortTitle)
        guard !names.isEmpty else { return "—" }
        let shown = names.prefix(2).joined(separator: ", ")
        return names.count > 2 ? "\(shown) +\(names.count - 2)" : shown
    }

    static func shortTitle(_ value: TravelPreferences.Interest) -> String {
        switch value {
        case .planning: String(localized: "Plan")
        case .money: String(localized: "Bütçe")
        case .visa: String(localized: "Vize")
        case .packing: String(localized: "Valiz")
        case .memories: String(localized: "Anılar")
        }
    }

    static func title(_ archetype: TravelPersona.Archetype) -> String {
        switch archetype {
        case .explorer: String(localized: "Yalnız kâşif")
        case .duo: String(localized: "İkili macera")
        case .crewCaptain: String(localized: "Ekip kaptanı")
        case .familyLead: String(localized: "Aile rotacısı")
        case .wanderer: String(localized: "Özgür gezgin")
        }
    }

    static func blurb(_ archetype: TravelPersona.Archetype) -> String {
        switch archetype {
        case .explorer: String(localized: "Rotayı sen çizersin; biz yol arkadaşın oluruz.")
        case .duo: String(localized: "İki kişilik plan, tek ortak bütçe.")
        case .crewCaptain: String(localized: "Herkes aynı planda, hesaplar tek dokunuşta.")
        case .familyLead: String(localized: "Valizden vizeye herkesin işi senin listende.")
        case .wanderer: String(localized: "Akışına bırakanlardansın; ihtiyaç olunca buradayız.")
        }
    }

    static func symbol(_ archetype: TravelPersona.Archetype) -> String {
        switch archetype {
        case .explorer: "figure.walk"
        case .duo: "heart.fill"
        case .crewCaptain: "person.3.fill"
        case .familyLead: "figure.2.and.child.holdinghands"
        case .wanderer: "globe.europe.africa.fill"
        }
    }
}

private struct Reveal: ViewModifier {
    let isShown: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .opacity(isShown ? 1 : 0)
            .offset(x: isShown || reduceMotion ? 0 : -16)
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

// MARK: - İlerleme

/// Anket sırasında başlıktaki ilerleme: kesikli rotada ilerleyen küçük uçak.
struct SurveyProgressTrack: View {
    /// 0…1
    let fraction: Double
    var width: CGFloat = 132

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule()
                .stroke(Color.ink3.opacity(0.6), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 6]))
                .frame(height: 2)
            Capsule()
                .fill(Color.ink)
                .frame(width: max(0, width * fraction), height: 3)
            Image(systemName: "airplane")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.ink)
                .offset(x: width * fraction - 8)
        }
        .frame(width: width, height: 20)
        .animation(.spring(duration: 0.55, bounce: 0.3), value: fraction)
    }
}
