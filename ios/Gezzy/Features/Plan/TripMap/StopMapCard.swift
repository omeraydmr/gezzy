import MapKit
import SwiftUI
import GezzyKit

/// Haritada seçili durağın küçük kartı: bilgiler, sokak görünümü, yol tarifi, gidildi, düzenle.
struct StopMapCard: View {
    let stop: Stop
    let hours: OpeningHours.Status?
    let canEdit: Bool
    let onToggleDone: () -> Void
    let onEdit: () -> Void
    let onClose: () -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.tripText) private var tintText
    @AppStorage(StopDirections.modeKey) private var mode = DirectionsMode.walking
    /// Yüklenen sahne ve ait olduğu yer; kart başka durağa geçince eski sahne gösterilmez.
    @State private var lookAround: (at: Coordinate, scene: MKLookAroundScene)?
    @State private var isShowingLookAround = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(stop.name).font(.tBodyStrong).foregroundStyle(Color.ink).lineLimit(2)
                    Label(detail, systemImage: stop.kind.symbol).font(.tBody).foregroundStyle(Color.ink2)
                    if let address = stop.address {
                        Text(address).font(.caption).foregroundStyle(Color.ink2).lineLimit(1)
                    }
                    if let hours { HoursLabel(status: hours) }
                }
                Spacer(minLength: 0)
                if let scene {
                    Button { isShowingLookAround = true } label: {
                        LookAroundPreview(initialScene: scene, allowsNavigation: false)
                            // Önizleme yalnızca ilk sahneyi alır; yer değişince yeniden kurulur.
                            .id(stop.coordinate)
                            .allowsHitTesting(false)
                            .frame(width: 104, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Sokak görünümü")
                }
                Button(action: onClose) { Image(systemName: "xmark") }
                    .buttonStyle(.circleIcon(size: 32))
                    .accessibilityLabel("Kapat")
            }
            DirectionsModePicker()
            HStack(spacing: 8) {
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
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.tray, style: .continuous))
        .task(id: stop.coordinate) {
            guard let coordinate = stop.coordinate else { return }
            let loaded = await LookAroundLoader.shared.scene(at: coordinate)
            // Kart bu arada başka durağa geçtiyse geç gelen sonuç yok sayılır.
            if !Task.isCancelled { lookAround = loaded.map { (coordinate, $0) } }
        }
        .lookAroundViewer(isPresented: $isShowingLookAround, initialScene: scene)
    }

    private var scene: MKLookAroundScene? {
        guard let lookAround, lookAround.at == stop.coordinate else { return nil }
        return lookAround.scene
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
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.track, in: Capsule())
            .contentShape(Capsule())
    }
}
