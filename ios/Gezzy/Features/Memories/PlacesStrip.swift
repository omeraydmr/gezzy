import SwiftUI
import GezzyKit

/// Yer kartları şeridi ("Yerler" ya da "Keşfettiklerin"): kapak + iki önizleme, ad, tür, foto sayısı.
struct PlacesStrip: View {
    let title: LocalizedStringKey
    let places: [PlaceMemories.Place]
    /// Keşiflerde ad yoksa gösterilecek yedek ad.
    let fallbackName: (PlaceMemories.Place) -> String
    let onOpen: (PhotoViewerContext) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.tBodyStrong).foregroundStyle(Color.ink)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(places) { card($0) }
                }
                .padding(.horizontal, 2)
                .padding(.bottom, 12)
            }
            .scrollClipDisabled()
        }
    }

    private func card(_ place: PlaceMemories.Place) -> some View {
        var name = place.name ?? fallbackName(place)
        if name.isEmpty { name = place.kind?.title ?? String(localized: "Adsız durak") }
        return Button {
            onOpen(PhotoViewerContext(items: place.items.map(Self.viewerItem), index: 0))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 3) {
                    ItemThumb(item: place.items[0], side: 120)
                    VStack(spacing: 3) {
                        ForEach(Array(place.items.dropFirst().prefix(2).enumerated()), id: \.offset) { _, item in
                            ItemThumb(item: item, side: 58.5)
                        }
                    }
                }
                .accessibilityHidden(true)
                .clipShape(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
                HStack(spacing: 5) {
                    Image(systemName: place.kind?.symbol ?? "safari.fill").font(.caption2).foregroundStyle(Color.ink3)
                        .accessibilityHidden(true)
                    Text(name).font(.tCaption).foregroundStyle(Color.ink).lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text("\(place.items.count) fotoğraf").font(.caption2).foregroundStyle(Color.ink3)
                    if place.isDone {
                        Label("Gidildi", systemImage: "checkmark.circle.fill")
                            .font(.caption2.weight(.semibold)).foregroundStyle(Color.success)
                    }
                }
            }
            .frame(width: 181.5, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    static func viewerItem(_ item: PlaceMemories.Item) -> PhotoViewer.Item {
        switch item {
        case let .library(id): .library(id)
        case let .album(name): .album(name)
        }
    }
}

/// Arşiv ya da albüm fotosundan kare küçük görsel.
struct ItemThumb: View {
    let item: PlaceMemories.Item
    let side: CGFloat

    var body: some View {
        switch item {
        case let .library(id): PhotoThumb(id: id, side: side)
        case let .album(name): AlbumThumb(fileName: name, side: side)
        }
    }
}
