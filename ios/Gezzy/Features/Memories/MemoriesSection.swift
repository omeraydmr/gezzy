import MapKit
import Photos
import SwiftUI
import GezzyKit

/// Paylaşım stüdyosunu açma isteği (şablon ve önceden seçili fotoğraflar).
struct StudioRequest: Identifiable {
    let id = UUID()
    let template: ShareCardConfig.Template
    let photoIDs: [String]
}

/// Anılar: seyahat tarihlerindeki fotoğraflar zamana ve konuma göre anlara ayrılır, en yakın durakla
/// adlandırılır; öne çıkanlar, harita üzerinde günlük ve paylaşım stüdyosu girişi.
struct MemoriesSection: View {
    @Environment(TripStore.self) private var store
    @Environment(\.tripTint) private var tint
    @Environment(\.tripText) private var tripText
    @Environment(\.tripPalette) private var palette
    let trip: Trip

    /// Etiketsiz anlar; durak etiketleri `rederive()` içinde güncel duraklarla uygulanır.
    @State private var moments: [PhotoClusterer.Moment]?
    @State private var viewer: PhotoViewerContext?
    @State private var studioRequest: StudioRequest?
    /// Anlardan türetilenler; her body geçişinde değil, anlar ya da tercihler değişince hesaplanır.
    @State private var derived: Derived?
    private var library: PhotoLibrary { .shared }
    private var prefs: MemoryPrefs { .shared }

    private struct Derived {
        /// Duraklarla etiketlenmiş tüm anlar (gizlenenler dahil).
        var labeled: [PhotoClusterer.Moment]
        var visible: [PhotoClusterer.Moment]
        var days: [MemoryHighlights.DayHighlight]
        var places: [PlaceMemories.Place]
        var discoveries: [PlaceMemories.Place]
        var hiddenCount: Int
    }

    var body: some View {
        // Tercihler body'de okunur; favori/gizle değişince türetilenler yenilenir.
        let hidden = prefs.hidden(trip.id)
        let favorites = prefs.favorites(trip.id)
        // Albüm görünürlüğü (onay, üyelik, dosyalar) değişince yer kartları yenilenir.
        let albumKey = SharedAlbum.canView(store.me.id, in: trip) ? SharedAlbum.visiblePhotos(in: trip).map(\.fileName) : []
        ModuleCard(String(localized: "Anılar"), symbol: "photo.on.rectangle.angled") {
            if !library.canRead {
                permissionPrompt
            } else if let moments {
                if moments.isEmpty {
                    EmptyHint(symbol: "photo", text: String(localized: "Seyahat tarihlerinde çekilmiş fotoğraf bulunamadı.")).tray()
                } else if let derived {
                    content(derived)
                }
                if library.isLimited { morePhotosButton }
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Fotoğraflar anlara ayrılıyor…").font(.tBody).foregroundStyle(Color.ink2)
                }
                .tray()
            }
            shareRow
            SharedAlbumCard(trip: trip)
            if CommunityService.shared.isConfigured && CommunityPlaces.canContribute(trip) {
                CommunityShareCard(trip: trip, verified: CommunityPlaces.verifiedStops(in: trip, moments: derived?.labeled ?? []))
            }
        }
        .task(id: "\(trip.id)-\(library.status.rawValue)-\(library.revision)") { await load() }
        .onChange(of: moments, initial: true) { rederive() }
        .onChange(of: hidden) { rederive() }
        .onChange(of: favorites) { rederive() }
        .onChange(of: albumKey) { rederive() }
        .onChange(of: trip.stops) { rederive() }
        // Albüm açıldıysa (ör. ekipten biri onay verdi) eksik fotoğrafları yükle; kullanılmayanları temizle.
        .task(id: "\(trip.id)-\(SharedAlbum.canView(store.me.id, in: trip))-\(library.status.rawValue)") {
            AlbumSync.shared.pruneOrphans(store: store)
            await AlbumSync.shared.sync(trip.id, store: store)
        }
        .fullScreenCover(item: $viewer) { context in
            PhotoViewer(items: context.items, index: context.index, tripID: trip.id)
                .environment(store)
        }
        .fullScreenCover(item: $studioRequest) { request in
            ShareStudioView(trip: trip, request: request, moments: derived?.labeled ?? moments)
                .environment(store)
                .environment(\.tripPalette, palette)
                .environment(\.tripTint, tint)
                .environment(\.tripText, tripText)
        }
    }

    // MARK: İzin

    private var permissionPrompt: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Seyahat tarihlerindeki fotoğraflarını yer ve zamana göre anlara ayırıp durak adlarıyla eşleştirelim. Fotoğraflar cihazdan çıkmaz.")
                .font(.tBody)
                .foregroundStyle(Color.ink2)
            if library.status == .denied || library.status == .restricted {
                Link("Ayarlar'dan fotoğraf erişimini aç", destination: URL(string: UIApplication.openSettingsURLString)!)
                    .font(.system(.subheadline, weight: .semibold))
            } else {
                Button {
                    Task { await library.requestAccess() }
                } label: {
                    Label("Fotoğraflara erişim ver", systemImage: "photo.on.rectangle")
                }
                .buttonStyle(.primary(tint))
            }
        }
        .tray()
    }

    // MARK: İçerik

    @ViewBuilder
    private func content(_ derived: Derived) -> some View {
        if !derived.days.isEmpty {
            HighlightsStrip(trip: trip, highlights: derived.days, onOpen: { viewer = $0 }, onCreateCard: openStudio)
        }
        if !derived.places.isEmpty {
            PlacesStrip(title: "Yerler", places: derived.places, fallbackName: { _ in "" }, onOpen: { viewer = $0 })
        }
        if !derived.discoveries.isEmpty {
            PlacesStrip(title: "Keşfettiklerin", places: derived.discoveries, fallbackName: discoveryName, onOpen: { viewer = $0 })
                .task(id: derived.discoveries.map(\.id)) {
                    await PlaceNamer.shared.resolve(derived.discoveries.map(\.center))
                }
        }
        MemoryJournal(trip: trip, moments: derived.visible, onOpen: { viewer = $0 },
                      hiddenCount: derived.hiddenCount) {
            // Onay sorulmaz; bu seyahatin gizlileri tek yazımda geri gelir.
            prefs.unhideAll(trip: trip.id)
        }
    }

    /// Sınırlı erişimde seçimi genişletir; kapanınca anlar yeniden yüklenir (`revision`).
    private var morePhotosButton: some View {
        Button {
            Task { await library.presentLimitedPicker() }
        } label: {
            Label("Daha fazla fotoğraf seç", systemImage: "plus.circle")
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(tripText)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    private func discoveryName(_ place: PlaceMemories.Place) -> String {
        if let name = PlaceNamer.shared.name(for: place.center) { return name }
        let number = (trip.days().firstIndex { Calendar.current.isDate($0, inSameDayAs: place.days.first ?? trip.startDate) } ?? 0) + 1
        return String(localized: "Keşif · \(number). gün")
    }

    private func rederive() {
        guard let unlabeled = moments, !unlabeled.isEmpty else { derived = nil; return }
        // Etiketler her seferinde güncel duraklarla yeniden hesaplanır (anlar × duraklar, ucuz).
        let moments = PhotoClusterer.label(unlabeled, stops: trip.stops)
        let hidden = prefs.hidden(trip.id)
        let allIDs = Set(moments.flatMap(\.photoIDs))
        let album = SharedAlbum.canView(store.me.id, in: trip) ? SharedAlbum.visiblePhotos(in: trip) : []
        derived = Derived(
            labeled: moments,
            visible: Self.visible(moments, hidden: hidden),
            days: MemoryHighlights.days(moments: moments, favorites: prefs.favorites(trip.id), hidden: hidden),
            places: PlaceMemories.places(moments: moments, stops: trip.stops, album: album, hidden: hidden),
            discoveries: PlaceMemories.discoveries(moments: moments, hidden: hidden),
            hiddenCount: hidden.intersection(allIDs).count)
    }

    /// Gizli fotoğraflar çıkarılır, boşalan anlar düşer.
    private static func visible(_ moments: [PhotoClusterer.Moment], hidden: Set<String>) -> [PhotoClusterer.Moment] {
        guard !hidden.isEmpty else { return moments }
        return moments.compactMap { moment in
            var moment = moment
            moment.photoIDs.removeAll(where: hidden.contains)
            return moment.photoIDs.isEmpty ? nil : moment
        }
    }

    // MARK: Paylaş

    private var shareRow: some View {
        Button {
            openStudio(lastTemplate ?? .postcard, [])
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(.title3, weight: .semibold))
                    .foregroundStyle(tripText)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Seyahatini paylaş").font(.tBodyStrong).foregroundStyle(Color.ink)
                    Text("5 şablon · story, gönderi, kare").font(.caption).foregroundStyle(Color.ink3)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.ink3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tray(padding: 16)
    }

    /// Son kullanılan şablon (`gezzy.shareStudio.v1`).
    private var lastTemplate: ShareCardConfig.Template? { ShareStudioStore.shared.lastTemplate(for: trip.id) }

    /// Stüdyo kancası: şablon ve önceden seçili fotoğraflarla stüdyoyu açar.
    private func openStudio(_ template: ShareCardConfig.Template, _ photoIDs: [String]) {
        studioRequest = StudioRequest(template: template, photoIDs: photoIDs)
    }

    // MARK: Yükleme

    private func load() async {
        guard library.canRead else { return }
        let photos = await library.photos(for: trip)
        let grouped = PhotoClusterer.moments(photos)
        withAnimation { moments = grouped }
    }
}

/// Fotoğraf arşivinden küçük kare görsel.
struct PhotoThumb: View {
    let id: String
    let side: CGFloat
    @State private var image: UIImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Color.track
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .task(id: id) {
                image = await PhotoLibrary.shared.thumbnail(for: id, side: side * displayScale)
            }
            .accessibilityHidden(true)
    }
}
