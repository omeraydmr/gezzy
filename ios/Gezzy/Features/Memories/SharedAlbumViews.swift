import Photos
import SwiftUI
import GezzyKit

/// Anılar sekmesinde ortak albüm: karşılıklı onay, yükleme durumu, kişi filtresi ve fotoğraf ızgarası.
struct SharedAlbumCard: View {
    @Environment(TripStore.self) private var store
    @Environment(\.tripTint) private var tint
    @Environment(\.tripText) private var tintText
    @Environment(\.tripPalette) private var palette
    let trip: Trip
    @State private var owner: UUID?
    @State private var viewer: PhotoViewerContext?
    @State private var confirmWithdraw = false
    @State private var isSelecting = false
    @State private var selected: Set<UUID> = []
    @State private var pickerPhotos: [AlbumPhoto]?
    @State private var exportOutcome: AlbumExportOutcome?
    @State private var isExporting = false
    @State private var hideTask: Task<Void, Never>?
    private var mirror: AlbumMirrorPrefs { .shared }
    private var sync: AlbumSync { .shared }

    var body: some View {
        let me = store.me.id
        let isMember = trip.members.contains { $0.id == me }
        let consenting = SharedAlbum.consentingMembers(of: trip)
        let iConsented = consenting.contains(me)
        let others = trip.members.filter { $0.id != me && consenting.contains($0.id) }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Ortak albüm", systemImage: "photo.stack")
                    .font(.tBodyStrong)
                    .foregroundStyle(Color.ink)
                Spacer()
                if iConsented {
                    Menu {
                        if SharedAlbum.isActive(trip) {
                            Toggle(isOn: Binding(
                                get: { mirror.isEnabled(trip.id) },
                                set: { on in
                                    mirror.setIssue(nil, trip: trip.id)
                                    mirror.setEnabled(on, trip: trip.id)
                                    if on { Task { await PhotosExporter.shared.mirror(trip.id, store: store) } }
                                })) {
                                Label("Fotoğraflar'da albüm", systemImage: "photo.on.rectangle")
                            }
                            Button(isSelecting ? "Seçimi bitir" : "Seç", systemImage: "checkmark.circle") {
                                withAnimation { isSelecting.toggle(); selected = [] }
                            }
                            Button("Tümünü Fotoğraflar'a kaydet", systemImage: "square.and.arrow.down") {
                                export(SharedAlbum.visiblePhotos(in: trip))
                            }
                            .disabled(isExporting)
                            Picker(selection: Binding(
                                get: { UploadSettings.shared.override(for: trip.id) },
                                set: { UploadSettings.shared.setOverride($0, for: trip.id) })) {
                                Text("Varsayılan (\(UploadSettings.shared.network.title))").tag(UploadNetwork?.none)
                                ForEach(UploadNetwork.allCases, id: \.self) { Text($0.title).tag(UploadNetwork?.some($0)) }
                            } label: {
                                Label("Bu gezide yükleme", systemImage: "antenna.radiowaves.left.and.right")
                            }
                            Divider()
                        }
                        Button("Paylaşımı kapat", systemImage: "eye.slash", role: .destructive) { confirmWithdraw = true }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .buttonStyle(.circleIcon(size: 32))
                    .accessibilityLabel("Albüm seçenekleri")
                }
            }

            if !isMember {
                Text("Ortak albüm için önce Ekip sekmesinden kendini seyahate ekle.")
                    .font(.tBody).foregroundStyle(Color.ink2)
            } else if !iConsented {
                Text(others.isEmpty
                     ? String(localized: "Seyahat günlerinde çektiğin fotoğraflar ekiple paylaşılır. Albüm, en az iki kişi onay verince açılır; yalnızca onay verenler görür.")
                     : String(localized: "\(others.map(\.name).joined(separator: ", ")) fotoğraflarını paylaşmaya hazır. Sen de onay verince albüm açılır."))
                    .font(.tBody).foregroundStyle(Color.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    sync.consent(trip.id, store: store)
                } label: {
                    Label("Fotoğraflarımı paylaş", systemImage: "person.2.badge.plus")
                }
                .buttonStyle(PillButtonStyle(tint: tintText, soft: .soft(palette)))
                .disabled(!store.canEdit(trip))
                Text(UploadSettings.shared.quality == .original
                     ? String(localized: "Ekran görüntüleri hariç; fotoğrafların özgün halleriyle iCloud'a yüklenir. İstediğin fotoğrafı sonra çıkarabilirsin.")
                     : String(localized: "Ekran görüntüleri hariç; 2048 px'e küçültülmüş kopya iCloud'a yüklenir. İstediğin fotoğrafı sonra çıkarabilirsin."))
                    .font(.caption).foregroundStyle(Color.ink3)
            } else if !SharedAlbum.isActive(trip) {
                Label("Onayın alındı. Ekipten biri de onay verince albüm açılacak.", systemImage: "hourglass")
                    .font(.tBody).foregroundStyle(Color.ink2)
            } else {
                activeAlbum(me: me, consenting: consenting)
            }
        }
        .tray()
        .fullScreenCover(item: $viewer) { context in
            PhotoViewer(items: context.items, index: context.index, tripID: trip.id)
                .environment(store)
        }
        .confirmationDialog("Paylaşım kapatılsın mı?", isPresented: $confirmWithdraw, titleVisibility: .visible) {
            Button("Paylaşımı kapat", role: .destructive) { sync.withdraw(trip.id, store: store) }
        } message: {
            Text("Fotoğrafların albümden ve ekibin cihazlarından kalkar; sen de başkalarının fotoğraflarını göremezsin.")
        }
        .sheet(isPresented: Binding(get: { pickerPhotos != nil }, set: { if !$0 { pickerPhotos = nil } })) {
            AlbumPickerSheet(suggestedName: trip.name) { album in
                guard let photos = pickerPhotos else { return }
                run { await AlbumExportActions.add(photos, to: album, trip: trip, store: store) }
            }
        }
        .task(id: MirrorTaskKey(trip: trip.id, photos: SharedAlbum.visiblePhotos(in: trip).map(\.id),
                                enabled: mirror.isEnabled(trip.id))) {
            await PhotosExporter.shared.mirror(trip.id, store: store)
        }
    }

    @ViewBuilder
    private func activeAlbum(me: UUID, consenting: Set<UUID>) -> some View {
        let all = SharedAlbum.visiblePhotos(in: trip)
        let photos = owner.map { id in all.filter { $0.ownerID == id } } ?? all
        if let progress = sync.progress[trip.id] {
            HStack(spacing: 10) {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                Text("\(progress.done)/\(progress.total)").font(.caption.monospacedDigit()).foregroundStyle(Color.ink2)
            }
            Text("Fotoğrafların hazırlanıyor…").font(.caption).foregroundStyle(Color.ink3)
        }
        if let count = AlbumUploader.shared.waiting[trip.id], count > 0 {
            switch AlbumUploader.shared.blocker {
            case .quotaExceeded:
                HStack {
                    Label("iCloud alanı dolu · \(count) fotoğraf bekliyor", systemImage: "exclamationmark.icloud")
                    Spacer()
                    Button("Tekrar dene") { AlbumUploader.shared.retryAfterQuota() }
                }
                .font(.caption).foregroundStyle(Color.ink2)
                if UploadSettings.shared.quality == .original {
                    Text("Orijinal kalite çok yer kaplar; Profil'den Optimize'a geçebilirsin.").font(.caption).foregroundStyle(Color.ink3)
                }
            case .offline:
                Label("Bağlantı bekleniyor · \(count) fotoğraf", systemImage: "wifi.slash").font(.caption).foregroundStyle(Color.ink2)
            default:
                Label("Wi-Fi bekleniyor · \(count) fotoğraf", systemImage: "wifi").font(.caption).foregroundStyle(Color.ink2)
            }
        }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ownerChip(nil, title: String(localized: "Herkes · \(all.count)"))
                ForEach(trip.members.filter { consenting.contains($0.id) }) { member in
                    ownerChip(member.id, title: "\(member.name) · \(all.filter { $0.ownerID == member.id }.count)", member: member)
                }
            }
        }
        if photos.isEmpty {
            EmptyHint(symbol: "photo", text: String(localized: "Henüz fotoğraf yok. Yüklemeler eşitlendikçe burada görünür."))
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 4)], spacing: 4) {
                ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                    Button {
                        if isSelecting {
                            if selected.contains(photo.id) { selected.remove(photo.id) } else { selected.insert(photo.id) }
                        } else {
                            viewer = PhotoViewerContext(items: photos.map { .album($0.fileName) }, index: index)
                        }
                    } label: {
                        AlbumThumb(fileName: photo.fileName, side: 96)
                            .overlay(alignment: .bottomTrailing) {
                                if let member = trip.member(photo.ownerID) {
                                    AvatarView(member: member, size: 20).padding(4)
                                }
                            }
                            .overlay(alignment: .topTrailing) {
                                if isSelecting {
                                    Image(systemName: selected.contains(photo.id) ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(.white, selected.contains(photo.id) ? tint : .black.opacity(0.3))
                                        .padding(5)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelecting && selected.contains(photo.id) ? .isSelected : [])
                    .accessibilityHint(isSelecting ? Text("Seçime ekler ya da seçimden çıkarır") : Text(verbatim: ""))
                    .contextMenu {
                        Button("Fotoğraflar'a kaydet", systemImage: "square.and.arrow.down") { export([photo]) }
                            .disabled(isExporting)
                        Button("Albüme ekle…", systemImage: "rectangle.stack.badge.plus") { pickerPhotos = [photo] }
                            .disabled(isExporting)
                        if photo.ownerID == me {
                            Button("Albümden çıkar", systemImage: "minus.circle", role: .destructive) {
                                withAnimation { sync.remove(photo, from: trip.id, store: store) }
                            }
                        }
                    }
                }
            }
        }
        if isSelecting {
            let chosen = photos.filter { selected.contains($0.id) }
            HStack(spacing: 10) {
                Text("\(chosen.count) seçili").font(.caption.monospacedDigit()).foregroundStyle(Color.ink2)
                Spacer()
                Button("Kaydet") { export(chosen) }.disabled(chosen.isEmpty || isExporting)
                Button("Albüme ekle…") { pickerPhotos = chosen }.disabled(chosen.isEmpty || isExporting)
            }
            .font(.system(.subheadline, weight: .semibold))
            .foregroundStyle(tintText)
        }
        if let issue = mirror.issue(trip.id) {
            PhotosAccessWarning(text: issue == .limitedAccess
                                ? String(localized: "Sınırlı fotoğraf erişiminde Fotoğraflar'da albüm kullanılamaz; aynalama kapatıldı. Tam erişim için Ayarlar'ı aç.")
                                : String(localized: "Fotoğraflar erişimi kapalı; aynalama kapatıldı. İzin vermek için Ayarlar'ı aç."),
                                onDismiss: { mirror.setIssue(nil, trip: trip.id) })
        }
        if let exportOutcome {
            if exportOutcome.needsSettings {
                PhotosAccessWarning(text: exportOutcome.text, onDismiss: { withAnimation { self.exportOutcome = nil } })
            } else {
                Label(exportOutcome.text, systemImage: exportOutcome.symbol).font(.caption).foregroundStyle(Color.ink2)
                    .transition(.opacity)
            }
        }
    }

    private func export(_ photos: [AlbumPhoto]) {
        run { await AlbumExportActions.save(photos, trip: trip, store: store) }
    }

    /// Bir aktarım sürerken yenisi başlamaz; düğmeler devre dışı kalır.
    private func run(_ action: @escaping @MainActor () async -> AlbumExportOutcome) {
        guard !isExporting else { return }
        isExporting = true
        Task {
            let outcome = await action()
            isExporting = false
            show(outcome)
        }
    }

    private func show(_ outcome: AlbumExportOutcome) {
        UIAccessibility.post(notification: .announcement, argument: outcome.text)
        withAnimation {
            exportOutcome = outcome
            if !outcome.needsSettings { isSelecting = false; selected = [] }
        }
        // İzin uyarısı kullanıcı kapatana dek kalır; diğerleri kısa süre sonra kaybolur.
        hideTask?.cancel()
        guard !outcome.needsSettings else { return }
        hideTask = Task {
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            withAnimation { exportOutcome = nil }
        }
    }

    private func ownerChip(_ id: UUID?, title: String, member: Member? = nil) -> some View {
        let isOn = owner == id
        return Button {
            withAnimation(.spring(duration: 0.25)) {
                owner = id
                selected = []   // gizlenen fotolar seçili kalıp görünmeden aktarılmasın
            }
        } label: {
            HStack(spacing: 6) {
                if let member { AvatarView(member: member, size: 20) }
                Text(title)
            }
            .font(.system(.footnote, weight: .semibold))
            .foregroundStyle(isOn ? Color.white : Color.ink2)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(isOn ? tint : Color.track, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Albüm dosyasından kare küçük görsel; dosya henüz iCloud'dan gelmediyse yer tutucu.
struct AlbumThumb: View {
    let fileName: String
    let side: CGFloat
    @State private var image: UIImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Color.track
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityLabel("Fotoğraf")
            .task(id: fileName) {
                let pixels = side * displayScale
                // Dosya ekipten iCloud ile gelecekse bir süre bekle.
                for attempt in 0..<30 {
                    if let url = CoverImageStore.album.fileURL(named: fileName) {
                        image = await Task.detached(priority: .userInitiated) {
                            CoverImageStore.downsample(at: url, maxPixelSize: pixels)
                        }.value
                        return
                    }
                    try? await Task.sleep(for: .seconds(attempt < 5 ? 2 : 10))
                }
            }
    }
}

/// Tam ekran görüntüleyicinin açılış bilgisi.
struct PhotoViewerContext: Identifiable {
    let id = UUID()
    let items: [PhotoViewer.Item]
    let index: Int
}

/// Fotoğrafları tam ekran açar: kaydırarak gezilir, iki parmakla yakınlaştırılır.
struct PhotoViewer: View {
    enum Item: Hashable {
        /// Bu cihazın fotoğraf arşivinden.
        case library(String)
        /// Ortak albüm dosyası.
        case album(String)
    }

    let items: [Item]
    @State var index: Int
    /// Verilirse (ve öğe cihaz arşivindense) alt çubukta favori/kapak/gizle çıkar.
    var tripID: UUID?
    @Environment(\.dismiss) private var dismiss
    @Environment(TripStore.self) private var store
    @State private var toast: String?
    /// Toast bir izin uyarısıysa: Ayarlar düğmesiyle, kendiliğinden kaybolmadan gösterilir.
    @State private var toastNeedsSettings = false
    @State private var isExporting = false
    @State private var toastTask: Task<Void, Never>?
    @State private var pickerPhoto: AlbumPhoto?
    private var prefs: MemoryPrefs { .shared }

    init(items: [Item], index: Int, tripID: UUID? = nil) {
        self.items = items
        self._index = State(initialValue: index)
        self.tripID = tripID
    }

    var body: some View {
        TabView(selection: $index) {
            ForEach(Array(items.enumerated()), id: \.offset) { offset, item in
                PhotoPage(item: item).tag(offset)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .background(Color.black)
        .ignoresSafeArea()
        .overlay(alignment: .top) {
            HStack {
                Text("\(index + 1) / \(items.count)")
                    .font(.system(.footnote, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.4), in: Capsule())
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.black.opacity(0.4), in: Circle())
                }
                .accessibilityLabel("Kapat")
            }
            .padding(16)
        }
        .overlay(alignment: .bottom) { actionBar }
        .statusBarHidden()
    }

    @ViewBuilder
    private var actionBar: some View {
        if let tripID, items.indices.contains(index), case let .library(id) = items[index] {
            VStack(spacing: 10) {
                if let toast { toastLabel(toast) }
                HStack(spacing: 28) {
                    let isFavorite = prefs.favorites(tripID).contains(id)
                    barButton(isFavorite ? "heart.fill" : "heart", "Favori",
                              value: isFavorite ? String(localized: "Favoride") : "") {
                        prefs.toggleFavorite(id, trip: tripID)
                    }
                    if store.trip(tripID).map(store.canEdit) == true {
                        barButton("photo.badge.checkmark", "Kapak yap") { setCover(id, tripID) }
                    }
                    barButton("eye.slash", "Gizle") {
                        prefs.setHidden(id, true, trip: tripID)
                        dismiss()
                    }
                }
                .padding(.horizontal, 24).padding(.vertical, 10)
                .background(.black.opacity(0.45), in: Capsule())
            }
            .padding(.bottom, 24)
        } else if let tripID, items.indices.contains(index), case let .album(name) = items[index],
                  let trip = store.trip(tripID), let photo = SharedAlbum.visiblePhotos(in: trip).first(where: { $0.fileName == name }) {
            VStack(spacing: 10) {
                if let toast { toastLabel(toast) }
                HStack(spacing: 28) {
                    barButton("square.and.arrow.down", "Fotoğraflar'a kaydet") {
                        run { await AlbumExportActions.save([photo], trip: trip, store: store) }
                    }
                    .disabled(isExporting)
                    barButton("rectangle.stack.badge.plus", "Albüme ekle") { pickerPhoto = photo }
                        .disabled(isExporting)
                }
                .padding(.horizontal, 24).padding(.vertical, 10)
                .background(.black.opacity(0.45), in: Capsule())
            }
            .padding(.bottom, 24)
            .sheet(item: $pickerPhoto) { photo in
                AlbumPickerSheet(suggestedName: trip.name) { album in
                    run { await AlbumExportActions.add([photo], to: album, trip: trip, store: store) }
                }
            }
        }
    }

    private func toastLabel(_ text: String) -> some View {
        HStack(spacing: 10) {
            Text(text)
            if toastNeedsSettings, let url = URL(string: UIApplication.openSettingsURLString) {
                Link("Ayarlar", destination: url).underline()
                Button {
                    withAnimation { toast = nil; toastNeedsSettings = false }
                } label: {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("Kapat")
            }
        }
        .font(.system(.footnote, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.black.opacity(0.5), in: Capsule())
        .padding(.horizontal, 16)
        .transition(.opacity)
    }

    private func run(_ action: @escaping @MainActor () async -> AlbumExportOutcome) {
        guard !isExporting else { return }
        isExporting = true
        Task {
            let outcome = await action()
            isExporting = false
            flash(outcome)
        }
    }

    private func flash(_ outcome: AlbumExportOutcome) {
        guard outcome.needsSettings else { return flash(outcome.text) }
        toastTask?.cancel()
        UIAccessibility.post(notification: .announcement, argument: outcome.text)
        withAnimation { toast = outcome.text; toastNeedsSettings = true }
    }

    private func flash(_ text: String) {
        toastTask?.cancel()
        toastNeedsSettings = false
        toastTask = Task {
            UIAccessibility.post(notification: .announcement, argument: text)
            withAnimation { toast = text }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation { toast = nil }
        }
    }

    private func barButton(_ symbol: String, _ label: LocalizedStringKey, value: String = "",
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(label)
        .accessibilityValue(Text(value))
    }

    private func setCover(_ photoID: String, _ tripID: UUID) {
        toastTask?.cancel()
        toastTask = Task {
            var ok = false
            if let data = await PhotoLibrary.shared.albumJPEG(for: photoID, allowNetwork: true) {
                ok = (try? store.setCoverPhoto(data, for: tripID)) != nil
            }
            guard !Task.isCancelled else { return }
            flash(ok ? String(localized: "Kapak yapıldı") : String(localized: "Kapak değiştirilemedi"))
        }
    }
}

private struct PhotoPage: View {
    let item: PhotoViewer.Item
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                ZoomableImage(image: image)
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: item) {
            switch item {
            case let .library(id): image = await PhotoLibrary.shared.fullImage(for: id)
            case let .album(name): image = CoverImageStore.album.image(named: name)
            }
        }
    }
}

/// Kaydet / albüme ekle işleminin sonucu: metin, simge ve Ayarlar'a yönlendirme gerekip gerekmediği.
struct AlbumExportOutcome: Equatable {
    enum Kind: Equatable { case success, partial, failure, denied, limitedAccess }
    let kind: Kind
    let text: String

    /// İzin sorunu: kalıcı uyarı ve Ayarlar düğmesi.
    var needsSettings: Bool { kind == .denied || kind == .limitedAccess }
    var symbol: String {
        switch kind {
        case .success: "checkmark.circle"
        case .partial, .failure: "exclamationmark.triangle"
        case .denied, .limitedAccess: "lock"
        }
    }
}

/// Kaydet / albüme ekle işlemlerinin sonucu.
@MainActor
enum AlbumExportActions {
    static func save(_ photos: [AlbumPhoto], trip: Trip, store: TripStore) async -> AlbumExportOutcome {
        do {
            let count = try await PhotosExporter.shared.save(photos, trip: trip, store: store)
            return outcome(done: count, total: photos.count, success: String(localized: "\(count) fotoğraf kaydedildi"))
        } catch {
            return failure(error)
        }
    }

    static func add(_ photos: [AlbumPhoto], to album: PHAssetCollection, trip: Trip, store: TripStore) async -> AlbumExportOutcome {
        do {
            let count = try await PhotosExporter.shared.add(photos, to: album, trip: trip, store: store)
            return outcome(done: count, total: photos.count, success: String(localized: "\(count) fotoğraf albüme eklendi"))
        } catch {
            return failure(error)
        }
    }

    static func failure(_ error: Error) -> AlbumExportOutcome {
        switch error as? PhotosExporter.Failure {
        case .denied:
            AlbumExportOutcome(kind: .denied, text: String(localized: "Fotoğraflar erişimi kapalı. İzin vermek için Ayarlar'ı aç."))
        case .limitedAccess:
            AlbumExportOutcome(kind: .limitedAccess,
                               text: String(localized: "Sınırlı fotoğraf erişiminde albümler kullanılamaz. Tam erişim için Ayarlar'ı aç; Kaydet yine çalışır."))
        default:
            AlbumExportOutcome(kind: .failure, text: String(localized: "Aktarılamadı. Lütfen tekrar dene."))
        }
    }

    private static func outcome(done: Int, total: Int, success: String) -> AlbumExportOutcome {
        let missing = total - done
        if missing <= 0 { return AlbumExportOutcome(kind: .success, text: success) }
        let failed = String(localized: "\(missing) fotoğraf aktarılamadı")
        return done == 0
            ? AlbumExportOutcome(kind: .failure, text: failed)
            : AlbumExportOutcome(kind: .partial, text: "\(success), \(failed)")
    }
}

/// İzin uyarısı: kalıcı metin, Ayarlar bağlantısı ve kapatma düğmesi.
struct PhotosAccessWarning: View {
    let text: String
    var onDismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.ink2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(text).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Link("Ayarlar", destination: url).font(.caption.weight(.semibold))
                }
            }
            .accessibilityElement(children: .contain)
            Spacer(minLength: 0)
            if let onDismiss {
                Button(action: onDismiss) { Image(systemName: "xmark").foregroundStyle(Color.ink3) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Kapat")
            }
        }
        .font(.caption)
        .transition(.opacity)
    }
}

/// Ayna görevinin kimliği: görünür fotolar değişince (sayı aynı kalsa da) yeniden çalışır.
private struct MirrorTaskKey: Equatable {
    let trip: UUID
    let photos: [UUID]
    let enabled: Bool
}
