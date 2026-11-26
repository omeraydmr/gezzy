import SwiftUI
import GezzyKit

/// Öne çıkanlar şeridi: her günden bir fotoğraf; başlıktan kolaj kartı oluşturulur.
struct HighlightsStrip: View {
    let trip: Trip
    let highlights: [MemoryHighlights.DayHighlight]
    let onOpen: (PhotoViewerContext) -> Void
    let onCreateCard: (ShareCardConfig.Template, [String]) -> Void
    @Environment(\.tripText) private var tripText

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Öne çıkanlar").font(.tBodyStrong).foregroundStyle(Color.ink)
                Spacer()
                Button {
                    onCreateCard(.collage, Array(highlights.flatMap(\.photoIDs).prefix(9)))
                } label: {
                    Text("Kart oluştur").font(.system(.subheadline, weight: .semibold)).foregroundStyle(tripText)
                }
                .buttonStyle(.plain)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(highlights, id: \.day) { tile($0) }
                }
                .padding(.horizontal, 2)
                .padding(.bottom, 12)
            }
            // Kart gölgeleri kaydırma alanının kenarında kesilmesin.
            .scrollClipDisabled()
        }
    }

    private func tile(_ highlight: MemoryHighlights.DayHighlight) -> some View {
        Button {
            onOpen(PhotoViewerContext(items: highlight.photoIDs.map { .library($0) }, index: 0))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                DayMosaic(ids: highlight.photoIDs, width: 150, height: 190)
                Text(label(highlight))
                    .font(.tCaption)
                    .foregroundStyle(Color.ink2)
                    .lineLimit(1)
                    .frame(width: 150, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label(highlight)))
        .accessibilityValue(Text("\(highlight.photoIDs.count) fotoğraf"))
    }

    private func label(_ highlight: MemoryHighlights.DayHighlight) -> String {
        let number = (trip.days().firstIndex { Calendar.current.isDate($0, inSameDayAs: highlight.day) } ?? 0) + 1
        if let stop = highlight.stopName { return String(localized: "\(number). gün · \(stop)") }
        return String(localized: "\(number). gün")
    }
}

/// 1 foto: tek karo; 2: yan yana; 3: büyük + iki küçük; 4: 2×2.
private struct DayMosaic: View {
    let ids: [String]
    let width: CGFloat
    let height: CGFloat
    private let gap: CGFloat = 3

    var body: some View {
        Group {
            switch ids.count {
            case 1:
                PhotoTile(id: ids[0], width: width, height: height)
            case 2:
                HStack(spacing: gap) {
                    ForEach(ids, id: \.self) { PhotoTile(id: $0, width: (width - gap) / 2, height: height, corner: 0) }
                }
            case 3:
                HStack(spacing: gap) {
                    PhotoTile(id: ids[0], width: width * 0.6, height: height, corner: 0)
                    VStack(spacing: gap) {
                        PhotoTile(id: ids[1], width: width * 0.4 - gap, height: (height - gap) / 2, corner: 0)
                        PhotoTile(id: ids[2], width: width * 0.4 - gap, height: (height - gap) / 2, corner: 0)
                    }
                }
            default:
                let w = (width - gap) / 2, h = (height - gap) / 2
                VStack(spacing: gap) {
                    HStack(spacing: gap) { PhotoTile(id: ids[0], width: w, height: h, corner: 0); PhotoTile(id: ids[1], width: w, height: h, corner: 0) }
                    HStack(spacing: gap) { PhotoTile(id: ids[2], width: w, height: h, corner: 0); PhotoTile(id: ids[3], width: w, height: h, corner: 0) }
                }
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
    }
}

/// Fotoğraf arşivinden dikdörtgen görsel (öne çıkanlar karosu).
private struct PhotoTile: View {
    let id: String
    let width: CGFloat
    let height: CGFloat
    var corner: CGFloat = Radius.thumb
    @State private var image: UIImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let base = Color.track
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .frame(width: width, height: height)
            .clipShape(shape)
        return Group {
            if corner == 0 { base } else { base.cardBackground(Color.tray, in: shape) }
        }
            .task(id: id) {
                image = await PhotoLibrary.shared.thumbnail(for: id, side: max(width, height) * displayScale)
            }
            .accessibilityHidden(true)
    }
}
