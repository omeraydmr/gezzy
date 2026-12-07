import MapKit
import SwiftUI
import GezzyKit

/// Haritada seçili durağın küçük kartı: bilgiler, sokak görünümü, yol tarifi, gidildi, düzenle.
struct StopMapCard: View {
    let stop: Stop
    let hours: OpeningHours.Status?
    let canEdit: Bool
    let maxHeight: CGFloat
    let onToggleDone: () -> Void
    let onEdit: () -> Void
    let onLookAround: (MKLookAroundScene) -> Void
    let onClose: () -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.tripText) private var tintText
    @AppStorage(StopDirections.modeKey) private var mode = DirectionsMode.walking
    /// Yüklenen sahne, küçük görüntüsü ve ait olduğu yer; kart başka durağa geçince eskisi gösterilmez.
    @State private var loaded: (at: Coordinate, scene: MKLookAroundScene, image: UIImage)?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.displayScale) private var displayScale
    /// Kart açılınca ya da başka durağa geçince VoiceOver ada gelir.
    @AccessibilityFocusState private var isNameFocused: Bool
    private static let previewSize = CGSize(width: 104, height: 72)

    var body: some View {
        CappedHeight(maxHeight: maxHeight) {
            ScrollView {
                content.padding(16)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.tray, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Radius.tray, style: .continuous))
        .task(id: stop.coordinate) { await loadLookAround() }
        .task(id: stop.id) {
            isNameFocused = false
            // Kart görünüme girmeden verilen odak yok sayılır.
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { isNameFocused = true }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                info
                Spacer(minLength: 0)
                if !typeSize.isAccessibilitySize { thumbnail }
                closeButton
            }
            // Büyük yazıda görüntü metni daraltmasın diye alta iner.
            if typeSize.isAccessibilitySize { thumbnail }
            DirectionsModePicker()
            // Yan yana sığmazsa alt alta.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actions }
                VStack(spacing: 8) { actions }
            }
            .buttonStyle(.plain)
        }
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(stop.name)
                .font(.tBodyStrong)
                .foregroundStyle(Color.ink)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($isNameFocused)
            Label(detail, systemImage: stop.kind.symbol)
                .font(.tBody)
                .foregroundStyle(Color.ink2)
                .fixedSize(horizontal: false, vertical: true)
            if let address = stop.address {
                Text(address)
                    .font(.caption)
                    .foregroundStyle(Color.ink2)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let hours {
                HoursLabel(status: hours, lineLimit: nil).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let lookAround {
            Button { onLookAround(lookAround.scene) } label: {
                Image(uiImage: lookAround.image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: Self.previewSize.width, height: Self.previewSize.height)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Sokak görünümü")
        }
    }

    /// Görünen daire 32, dokunma alanı 44 pt.
    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.ink)
                .frame(width: 32, height: 32)
                .cardBackground(Color.tray, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(-6)
        .accessibilityLabel("Kapat")
    }

    @ViewBuilder
    private var actions: some View {
        Menu {
            Button("Apple Haritalar", systemImage: "map") { StopDirections.openAppleMaps(stop, mode: mode) }
            Button("Google Haritalar", systemImage: "arrow.triangle.turn.up.right.diamond") {
                if let url = StopDirections.googleMapsURL(stop, mode: mode) { openURL(url) }
            }
        } label: {
            action("Yol tarifi", "arrow.triangle.turn.up.right.diamond.fill")
        }
        if canEdit {
            Button(action: onToggleDone) {
                action(stop.isDone ? "Gidilmedi" : "Gidildi", stop.isDone ? "arrow.uturn.backward" : "checkmark")
            }
            Button(action: onEdit) { action("Düzenle", "pencil") }
        }
    }

    private var lookAround: (at: Coordinate, scene: MKLookAroundScene, image: UIImage)? {
        guard let loaded, loaded.at == stop.coordinate else { return nil }
        return loaded
    }

    private func loadLookAround() async {
        guard let coordinate = stop.coordinate, let scene = await LookAroundLoader.shared.scene(at: coordinate),
              !Task.isCancelled,
              let image = await LookAroundLoader.shared.preview(of: scene, at: coordinate, size: Self.previewSize, scale: displayScale),
              // Kart bu arada başka durağa geçtiyse geç gelen sonuç yok sayılır.
              !Task.isCancelled else { return }
        loaded = (coordinate, scene, image)
    }

    private var detail: String {
        var parts = [stop.kind.title, AppFormat.dayPill(stop.day)]
        if let start = stop.startMinutes { parts.append(AppFormat.time(minutes: start)) }
        return parts.joined(separator: " · ")
    }

    private func action(_ title: LocalizedStringKey, _ symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.system(.footnote, weight: .semibold))
            .foregroundStyle(tintText)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.track, in: Capsule())
            .contentShape(Capsule())
    }
}

/// İçeriği kadar, en çok `maxHeight` yüksekliğinde; fazlası içteki kaydırmada kalır.
private struct CappedHeight: Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) else { return .zero }
        return CGSize(width: size.width, height: min(size.height, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
