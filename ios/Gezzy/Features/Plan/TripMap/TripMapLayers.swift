import MapKit
import SwiftUI
import GezzyKit

extension Coordinate {
    var clLocation: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

extension MapStyle {
    /// Pin ve rotanın öne çıktığı soluk stil.
    static var quiet: MapStyle { .standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll) }
}

/// Plan önizlemesi ve tam ekran haritanın ortak içeriği: rota, oteller/havalimanı, numaralı duraklar.
struct TripMapLayers: MapContent {
    let content: TripMapContent
    let palette: TripPalette
    let tint: Color
    /// Tümü görünümü: gidilen duraklar gri değil, gün renginde yarı saydam; adlar yalnızca seçilince.
    var isAll = false
    var selectedID: Stop.ID?

    var body: some MapContent {
        ForEach(content.routes) { route in
            MapPolyline(coordinates: route.points.map(\.clLocation))
                .stroke(isAll ? palette.pin(route.colorIndex) : tint,
                        style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [0.5, 8]))
        }
        ForEach(anchors, id: \.self) { anchor in
            if let coordinate = anchor.coordinate {
                Annotation(anchor.name, coordinate: coordinate.clLocation, anchor: .center) { AnchorBadge(anchor: anchor) }
                    .annotationTitles(isAll ? .hidden : .automatic)
            }
        }
        ForEach(content.pins) { pin in
            let isSelected = pin.id == selectedID
            Annotation(pin.stop.name, coordinate: pin.coordinate.clLocation, anchor: .bottom) {
                NumberedPin(number: pin.number, color: color(pin), size: 28)
                    .opacity(isAll && pin.stop.isDone ? 0.5 : 1)
                    .scaleEffect(isSelected ? 1.25 : 1, anchor: .bottom)
                    .animation(.spring(duration: 0.25), value: isSelected)
                    .accessibilityLabel(Text("\(pin.number). \(pin.stop.name)"))
                    .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
            .annotationTitles(isAll && !isSelected ? .hidden : .automatic)
            .tag(pin.id)
        }
    }

    /// Başlangıç ve bitiş aynı otelse tek işaret.
    private var anchors: [DayAnchor] {
        if isAll { return content.lodgings.map(DayAnchor.lodging) }
        var list = [content.start, content.end].compactMap { $0 }
        if case .lodging(let a)? = content.start, case .lodging(let b)? = content.end, a.id == b.id { list.removeLast() }
        return list
    }

    private func color(_ pin: TripMapContent.Pin) -> Color {
        !isAll && pin.stop.isDone ? .ink3 : palette.pin(pin.colorIndex)
    }
}

private struct AnchorBadge: View {
    let anchor: DayAnchor

    var body: some View {
        let airport: Bool = { if case .airport = anchor { true } else { false } }()
        Image(systemName: airport ? "airplane" : "bed.double.fill")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(airport ? Accent.blue.base : Accent.green.base, in: Circle())
            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
            .accessibilityLabel(anchor.name)
    }
}
