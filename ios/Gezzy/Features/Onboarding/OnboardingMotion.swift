import SwiftUI

// İlk açılışın hareket parçaları: gezen ışık, parlama, hale, konfeti, eğilen kart.
// Hepsi "Hareketi azalt" açıkken durur ya da sade bir belirmeye döner.

// MARK: - Gezen ışık

/// Zemin + yavaşça gezen iki renkli ışık. Renk değişince eski ışık sönerek yenisine geçer.
struct AmbientLight: View {
    let tint: Color
    var secondary: Color = Accent.purple.base
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color.canvas
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { timeline in
                let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                GeometryReader { proxy in
                    let size = proxy.size
                    ZStack {
                        blob(tint, opacity: 0.32, diameter: size.width * 1.5)
                            .position(x: size.width * (0.5 + 0.22 * sin(t / 5.3)),
                                      y: size.height * (0.12 + 0.06 * cos(t / 4.1)))
                        blob(secondary, opacity: 0.16, diameter: size.width * 1.1)
                            .position(x: size.width * (0.5 + 0.35 * cos(t / 6.7)),
                                      y: size.height * (0.55 + 0.12 * sin(t / 5.9)))
                    }
                }
            }
            .id(TintKey(tint: tint, secondary: secondary))
            .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.9), value: TintKey(tint: tint, secondary: secondary))
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func blob(_ color: Color, opacity: Double, diameter: CGFloat) -> some View {
        RadialGradient(stops: [
            .init(color: color.opacity(opacity), location: 0),
            .init(color: color.opacity(opacity * 0.45), location: 0.4),
            .init(color: color.opacity(0), location: 1),
        ], center: .center, startRadius: 0, endRadius: diameter / 2)
            .frame(width: diameter, height: diameter)
    }

    private struct TintKey: Hashable {
        let tint: Color
        let secondary: Color
    }
}

// MARK: - Parlama

/// İçeriğin üstünden çapraz bir ışık bandı geçirir. `isOn` true olunca bir kez geçer;
/// `repeatEvery` verilirse açık kaldıkça tekrarlar.
struct LightSweep<S: Shape>: ViewModifier {
    let isOn: Bool
    let shape: S
    var color: Color = .white
    var intensity: Double = 0.45
    var delay: Double = 0
    var repeatEvery: Double?
    @State private var position: CGFloat = -0.7
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { proxy in
                    LinearGradient(colors: [color.opacity(0), color.opacity(intensity), color.opacity(0)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: max(60, proxy.size.width * 0.35), height: proxy.size.height * 3)
                        .rotationEffect(.degrees(22))
                        .offset(x: position * proxy.size.width, y: -proxy.size.height)
                }
                .clipShape(shape)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .task(id: isOn) {
                guard isOn, !reduceMotion else { return }
                try? await Task.sleep(for: .seconds(delay))
                repeat {
                    guard !Task.isCancelled else { return }
                    await sweep()
                    guard let repeatEvery else { return }
                    try? await Task.sleep(for: .seconds(repeatEvery))
                } while true
            }
    }

    @MainActor private func sweep() async {
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) { position = -0.7 }
        try? await Task.sleep(for: .milliseconds(16))
        withAnimation(.easeInOut(duration: 0.85)) { position = 1.3 }
    }
}

// MARK: - Hale

/// Seçili öğenin arkasında nefes alan renkli ışık.
struct GlowHalo<S: Shape>: ViewModifier {
    let isOn: Bool
    let color: Color
    let shape: S
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.background {
            if isOn {
                Group {
                    if reduceMotion {
                        shape.fill(color.opacity(0.28)).blur(radius: 14)
                    } else {
                        shape.fill(color)
                            .phaseAnimator([false, true]) { glow, bright in
                                glow
                                    .opacity(bright ? 0.42 : 0.18)
                                    .blur(radius: bright ? 22 : 12)
                                    .scaleEffect(bright ? 1.04 : 0.98)
                            } animation: { _ in .easeInOut(duration: 1.3) }
                    }
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.35), value: isOn)
    }
}

extension View {
    func lightSweep<S: Shape>(_ isOn: Bool = true, in shape: S, color: Color = .white, intensity: Double = 0.45,
                              delay: Double = 0, repeatEvery: Double? = nil) -> some View {
        modifier(LightSweep(isOn: isOn, shape: shape, color: color, intensity: intensity, delay: delay,
                            repeatEvery: repeatEvery))
    }

    func glowHalo<S: Shape>(_ isOn: Bool, color: Color, in shape: S) -> some View {
        modifier(GlowHalo(isOn: isOn, color: color, shape: shape))
    }

    /// Sayfa açılınca sırayla aşağıdan kayarak gelir.
    func staggered(_ index: Int, from edge: Edge = .bottom) -> some View {
        modifier(StaggeredAppear(index: index, edge: edge))
    }
}

/// Sayfa açılınca içeriği sırayla getirir. Hareket azaltıldıysa yalnızca belirir.
struct StaggeredAppear: ViewModifier {
    let index: Int
    var edge: Edge = .bottom
    @State private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let distance: CGFloat = isShown || reduceMotion ? 0 : 22
        content
            .opacity(isShown ? 1 : 0)
            .offset(x: edge == .trailing ? distance : (edge == .leading ? -distance : 0),
                    y: edge == .bottom ? distance : (edge == .top ? -distance : 0))
            .onAppear {
                withAnimation(.spring(duration: 0.55, bounce: 0.3).delay(0.08 + Double(index) * 0.07)) { isShown = true }
            }
    }
}

// MARK: - Konfeti

/// Ekranın üst kısmından patlayıp dönerek düşen kâğıt parçaları. `trigger` her değiştiğinde yeniden patlar.
struct ConfettiBurst: View {
    let trigger: Int
    var colors: [Color] = [Accent.blue.base, Accent.orange.base, Accent.green.base, Accent.purple.base]
    var count = 70
    @State private var start: Date?
    @State private var pieces: [Piece] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let lifetime: Double = 2.6

    struct Piece {
        var x: CGFloat
        var vx: CGFloat
        var vy: CGFloat
        var spin: Double
        var flutter: Double
        var size: CGSize
        var color: Int
        var round: Bool
    }

    var body: some View {
        TimelineView(.animation(paused: start == nil)) { timeline in
            Canvas { context, size in
                guard let start else { return }
                let t = timeline.date.timeIntervalSince(start)
                let fade = max(0, min(1, (Self.lifetime - t) / 0.6))
                for piece in pieces {
                    var c = context
                    c.opacity = fade
                    let x = size.width * piece.x + piece.vx * t
                    let y = size.height * 0.3 + piece.vy * t + 0.5 * 820 * t * t
                    c.translateBy(x: x, y: y)
                    c.rotate(by: .radians(piece.spin * t))
                    c.scaleBy(x: cos(piece.flutter * t), y: 1)
                    let rect = CGRect(x: -piece.size.width / 2, y: -piece.size.height / 2,
                                      width: piece.size.width, height: piece.size.height)
                    let path = piece.round ? Path(ellipseIn: rect) : Path(roundedRect: rect, cornerRadius: 1.5)
                    c.fill(path, with: .color(colors[piece.color % colors.count]))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: trigger) { _, _ in fire() }
        .onAppear { if trigger > 0 { fire() } }
    }

    private func fire() {
        guard !reduceMotion else { return }
        pieces = (0..<count).map { index in
            Piece(x: .random(in: 0.3...0.7),
                  vx: .random(in: -240...240),
                  vy: .random(in: -620 ... -260),
                  spin: .random(in: -8...8),
                  flutter: .random(in: 4...11),
                  size: CGSize(width: .random(in: 6...10), height: .random(in: 9...15)),
                  color: index,
                  round: index % 5 == 0)
        }
        let begin = Date.now
        start = begin
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.lifetime))
            if start == begin { start = nil }
        }
    }
}

// MARK: - Eğilen kart

/// Parmakla sürüklenince kart 3B eğilir, parmağın altında ışık parlar; bırakınca yerine yaylanır.
struct TiltCard<S: Shape>: ViewModifier {
    let shape: S
    var maxAngle: Double = 12
    @State private var size: CGSize = .zero
    @State private var tilt: CGSize = .zero
    @State private var touch: UnitPoint = .center
    @State private var isTouching = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { size = proxy.size }
                        .onChange(of: proxy.size) { _, new in size = new }
                }
            }
            .overlay {
                RadialGradient(colors: [.white.opacity(0.55), .white.opacity(0)], center: touch,
                               startRadius: 0, endRadius: max(size.width, 1) * 0.6)
                    .blendMode(.softLight)
                    .clipShape(shape)
                    .opacity(isTouching ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .rotation3DEffect(.degrees(Double(tilt.height) * maxAngle), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
            .rotation3DEffect(.degrees(Double(-tilt.width) * maxAngle), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .gesture(reduceMotion ? nil : DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let nx = min(max(value.location.x / max(size.width, 1), 0), 1)
                    let ny = min(max(value.location.y / max(size.height, 1), 0), 1)
                    withAnimation(.interactiveSpring(duration: 0.25)) {
                        isTouching = true
                        touch = UnitPoint(x: nx, y: ny)
                        tilt = CGSize(width: (0.5 - nx) * 2, height: (0.5 - ny) * 2)
                    }
                }
                .onEnded { _ in
                    withAnimation(.spring(duration: 0.6, bounce: 0.45)) {
                        isTouching = false
                        tilt = .zero
                    }
                })
    }
}

extension View {
    func tiltCard<S: Shape>(in shape: S) -> some View {
        modifier(TiltCard(shape: shape))
    }
}

// MARK: - Kalkan uçak

/// Hoş geldin ikonu: uçak sağ üste kalkıp kaybolur, sol alttan yeniden girer.
struct TakeoffIcon: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Flight {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var opacity: Double = 1
        var angle: Double = 0
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Accent.blue.tint)
            if reduceMotion {
                plane
            } else {
                plane
                    .keyframeAnimator(initialValue: Flight(), repeating: true) { view, f in
                        view.offset(x: f.x, y: f.y).opacity(f.opacity).rotationEffect(.degrees(f.angle))
                    } keyframes: { _ in
                        KeyframeTrack(\.x) {
                            LinearKeyframe(0, duration: 1.6)
                            CubicKeyframe(46, duration: 0.7)
                            LinearKeyframe(-46, duration: 0.01)
                            CubicKeyframe(0, duration: 0.6)
                        }
                        KeyframeTrack(\.y) {
                            LinearKeyframe(0, duration: 1.6)
                            CubicKeyframe(-34, duration: 0.7)
                            LinearKeyframe(30, duration: 0.01)
                            SpringKeyframe(0, duration: 0.6, spring: .bouncy)
                        }
                        KeyframeTrack(\.opacity) {
                            LinearKeyframe(1, duration: 1.9)
                            LinearKeyframe(0, duration: 0.4)
                            LinearKeyframe(0, duration: 0.01)
                            LinearKeyframe(1, duration: 0.35)
                        }
                        KeyframeTrack(\.angle) {
                            LinearKeyframe(0, duration: 1.5)
                            CubicKeyframe(-10, duration: 0.8)
                            LinearKeyframe(6, duration: 0.01)
                            SpringKeyframe(0, duration: 0.6)
                        }
                    }
            }
        }
        .frame(width: 72, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityHidden(true)
    }

    private var plane: some View {
        Image(systemName: "airplane.departure")
            .font(.system(size: 34, weight: .semibold))
            .foregroundStyle(Accent.blue.base)
    }
}
