import CoreLocation
import Photos
import GezzyKit

/// Ortak albüm fotolarını Fotoğraflar'a kaydeder, albüme ekler ve gezi albümünü aynalar. Hiçbir şey silmez.
@MainActor
final class PhotosExporter {
    static let shared = PhotosExporter()
    enum Failure: Error, Equatable {
        case denied
        /// Sınırlı erişimde kullanıcı albümleri ne getirilebilir ne oluşturulabilir.
        case limitedAccess
        case albumUnavailable
    }

    private var mirroring: Set<UUID> = []
    /// Son yazma işi. Yazmalar sırayla çalışır ki oluşturulan varlık kayıtları her yazmada güncel okunsun
    /// (ör. çift dokunuş ya da ayna sürerken "Tümünü kaydet" iki kopya yaratmasın).
    private var tail: Task<Void, Never>?

    /// PhotoKit değişiklik bloğundan yer tutucuyu dışarı taşımak için.
    private final class Box<T>: @unchecked Sendable { var value: T? }

    // MARK: İzin

    /// Kaydetmek için okuma-yazma ya da yalnızca ekleme izni yeter. Arşiv okunabiliyorsa `true` döner.
    private func ensureAddAccess() async throws -> Bool {
        let library = PhotoLibrary.shared
        library.refreshStatus()
        if library.canRead { return true }
        let add = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        library.refreshStatus()
        if library.canRead { return true }
        guard add == .authorized else { throw Failure.denied }
        return false   // yalnızca ekleme izni: mevcut varlıklara erişilemez
    }

    /// Albüm işlemleri tam erişim ister; sınırlı erişimde albüm getirilemez, oluşturulamaz.
    private func ensureAlbumAccess() async throws {
        let library = PhotoLibrary.shared
        library.refreshStatus()
        if library.status == .notDetermined { await library.requestAccess() }
        switch library.status {
        case .authorized: return
        case .limited: throw Failure.limitedAccess
        default: throw Failure.denied
        }
    }

    // MARK: Kaydet / ekle

    /// Arşive kaydeder; kendi fotom arşivde zaten varsa ya da Gezzy bu fotoyu daha önce kaydettiyse yeni kopya
    /// oluşturmaz. Kaydedilen (ya da zaten olan) sayıyı döner.
    func save(_ photos: [AlbumPhoto], trip: Trip, store: TripStore) async throws -> Int {
        let canRead = try await ensureAddAccess()
        let map = canRead ? await PhotoLibrary.shared.localIDsBySourceKey(for: trip) : [:]
        return try await write(photos, trip: trip.id, store: store, map: map, canRead: canRead, into: nil).count
    }

    func add(_ photos: [AlbumPhoto], to album: PHAssetCollection, trip: Trip, store: TripStore) async throws -> Int {
        try await transfer(photos, to: album, trip: trip, store: store).count
    }

    /// Albüme ekler; gerçekten eklenen fotoların kimliklerini döner.
    private func transfer(_ photos: [AlbumPhoto], to album: PHAssetCollection, trip: Trip, store: TripStore) async throws -> [UUID] {
        try await ensureAlbumAccess()
        let map = await PhotoLibrary.shared.localIDsBySourceKey(for: trip)
        return try await write(photos, trip: trip.id, store: store, map: map, canRead: true, into: album)
    }

    /// Yazmaları sıraya koyar: her biri öncekinin bitmesini bekler.
    private func write(_ photos: [AlbumPhoto], trip: UUID, store: TripStore, map: [String: String], canRead: Bool,
                       into album: PHAssetCollection?) async throws -> [UUID] {
        let previous = tail
        let job = Task { () async throws -> [UUID] in
            await previous?.value
            return try await self.performWrite(photos, trip: trip, store: store, map: map, canRead: canRead, into: album)
        }
        tail = Task { _ = try? await job.value }
        return try await job.value
    }

    /// Kaynağı belirler (arşivdeki kendi fotom → Gezzy'nin daha önce oluşturduğu varlık → dosya), dosyadan
    /// oluşturulanların kimliğini kaydeder. Aktarılan fotoların kimliklerini döner. Yalnızca `write` sırasıyla çağrılır.
    private func performWrite(_ photos: [AlbumPhoto], trip: UUID, store: TripStore, map: [String: String], canRead: Bool,
                              into album: PHAssetCollection?) async throws -> [UUID] {
        let me = store.me.id
        let prefs = AlbumMirrorPrefs.shared
        let made = prefs.createdAssets(trip)
        let exists: (String) -> Bool
        if canRead {
            var found = Set<String>()
            let candidates = AlbumMirror.candidateIdentifiers(for: photos, me: me, localIDBySourceKey: map, createdByPhotoID: made)
            if !candidates.isEmpty {
                PHAsset.fetchAssets(withLocalIdentifiers: candidates, options: nil)
                    .enumerateObjects { asset, _, _ in found.insert(asset.localIdentifier) }
            }
            exists = { found.contains($0) }
        } else {
            // Yalnızca ekleme izni: varlık denetlenemez. Kopya oluşturmamak için kayıtlı varlığa güvenilir.
            exists = { _ in true }
        }
        var existingIDs: [String] = []
        var done: [UUID] = []
        var files: [(URL, AlbumPhoto)] = []
        for photo in photos {
            switch AlbumMirror.source(for: photo, me: me, localIDBySourceKey: map, createdByPhotoID: made, assetExists: exists) {
            case let .existingAsset(id):
                existingIDs.append(id)
                done.append(photo.id)
            case let .file(name):
                if let url = CoverImageStore.album.fileURL(named: name) { files.append((url, photo)) }
            }
        }
        let existing = album == nil || existingIDs.isEmpty
            ? PHFetchResult<PHAsset>()
            : PHAsset.fetchAssets(withLocalIdentifiers: existingIDs, options: nil)
        let fileItems = files.map { (id: $0.1.id, url: $0.0, date: $0.1.takenAt, coordinate: $0.1.coordinate) }
        guard !fileItems.isEmpty || existing.count > 0 else { return done }
        let createdBox = Box<[UUID: String]>()
        try await PHPhotoLibrary.shared().performChanges {
            var placeholders: [PHObjectPlaceholder] = []
            var createdIDs: [UUID: String] = [:]
            for item in fileItems {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, fileURL: item.url, options: nil)
                request.creationDate = item.date
                if let c = item.coordinate { request.location = CLLocation(latitude: c.latitude, longitude: c.longitude) }
                if let placeholder = request.placeholderForCreatedAsset {
                    placeholders.append(placeholder)
                    createdIDs[item.id] = placeholder.localIdentifier
                }
            }
            createdBox.value = createdIDs
            if let album, let change = PHAssetCollectionChangeRequest(for: album) {
                change.addAssets(existing)
                change.addAssets(placeholders as NSArray)
            }
        }
        // Seyahat bu sırada silindiyse kaydı yeniden oluşturma.
        if store.trip(trip) != nil { prefs.recordCreated(createdBox.value ?? [:], trip: trip) }
        return done + fileItems.map(\.id)
    }

    // MARK: Albümler

    func createAlbum(named title: String) async throws -> PHAssetCollection {
        try await ensureAlbumAccess()
        guard let album = fetchAlbum(try await createAlbumID(named: title)) else { throw Failure.albumUnavailable }
        return album
    }

    private func createAlbumID(named title: String) async throws -> String {
        let box = Box<String>()
        try await PHPhotoLibrary.shared().performChanges {
            box.value = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                .placeholderForCreatedAssetCollection.localIdentifier
        }
        guard let id = box.value else { throw Failure.albumUnavailable }
        return id
    }

    /// Tam bu ada sahip, fotoğraf eklenebilen kullanıcı albümü.
    private func existingAlbum(titled title: String) -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title == %@", title)
        var match: PHAssetCollection?
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options)
            .enumerateObjects { collection, _, stop in
                if collection.localizedTitle == title, collection.canPerform(.addContent) {
                    match = collection
                    stop.pointee = true
                }
            }
        return match
    }

    private func fetchAlbum(_ id: String) -> PHAssetCollection? {
        PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
    }

    /// Fotoğraf eklenebilen kullanıcı albümleri, ada göre.
    func userAlbums() -> [PHAssetCollection] {
        PhotoLibrary.shared.refreshStatus()
        guard PhotoLibrary.shared.status == .authorized else { return [] }
        var result: [PHAssetCollection] = []
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
            .enumerateObjects { collection, _, _ in
                if collection.canPerform(.addContent) { result.append(collection) }
            }
        return result.sorted { ($0.localizedTitle ?? "").localizedStandardCompare($1.localizedTitle ?? "") == .orderedAscending }
    }

    // MARK: Ayna

    /// Gezi albümünü bulur ya da (kullanıcı sildiyse yeniden) oluşturur, eksik fotoları ekler. İzin yoksa ya da
    /// sınırlıysa aynayı kapatır ve nedenini `AlbumMirrorPrefs.issue` ile bildirir.
    @discardableResult
    func mirror(_ tripID: UUID, store: TripStore) async -> Failure? {
        let prefs = AlbumMirrorPrefs.shared
        guard prefs.isEnabled(tripID), let trip = store.trip(tripID), SharedAlbum.canView(store.me.id, in: trip),
              !mirroring.contains(tripID) else { return nil }
        mirroring.insert(tripID)
        defer { mirroring.remove(tripID) }
        do {
            try await ensureAlbumAccess()
            prefs.setIssue(nil, trip: tripID)
            var album = prefs.albumID(tripID).flatMap(fetchAlbum)
            if album == nil {
                // Yeni albüm: aynalama kaydı sıfırlanır; kimlik getirmeden önce kaydedilir ki tekrar oluşturulmasın.
                // Gezzy'nin oluşturduğu varlıklar korunur, yeni albüme kopyasız eklenir.
                // Aynı adlı albüm zaten varsa (yeniden kurulum, tercih kaybı) onu benimse.
                let title = AlbumMirror.albumTitle(tripName: trip.name)
                let id: String
                if let existing = existingAlbum(titled: title) {
                    id = existing.localIdentifier
                } else {
                    id = try await createAlbumID(named: title)
                }
                prefs.resetMirror(trip: tripID, albumID: id)
                album = fetchAlbum(id)
            }
            guard let album else { throw Failure.albumUnavailable }
            let pending = AlbumMirror.pending(visible: SharedAlbum.visiblePhotos(in: trip), mirrored: prefs.mirrored(tripID),
                                              hasFile: { CoverImageStore.album.fileURL(named: $0) != nil })
            for chunk in stride(from: 0, to: pending.count, by: 24).map({ Array(pending[$0..<min($0 + 24, pending.count)]) }) {
                // Anahtar kapatıldıysa ya da seyahat silindiyse dur; arada aynalananları tekrar ekleme.
                guard prefs.isEnabled(tripID), store.trip(tripID) != nil else { break }
                let mirrored = prefs.mirrored(tripID)
                let chunk = chunk.filter { !mirrored.contains($0.id) }
                guard !chunk.isEmpty else { continue }
                let added = try await transfer(chunk, to: album, trip: trip, store: store)
                prefs.markMirrored(added, trip: tripID)
            }
            return nil
        } catch let failure as Failure where failure == .denied || failure == .limitedAccess {
            prefs.setEnabled(false, trip: tripID)
            prefs.setIssue(failure == .denied ? .denied : .limitedAccess, trip: tripID)
            return failure
        } catch {
            print("PhotosExporter: ayna başarısız (\(error))")
            return error as? Failure ?? .albumUnavailable
        }
    }

    func mirrorAll(store: TripStore) async {
        for id in AlbumMirrorPrefs.shared.enabledTrips { await mirror(id, store: store) }
    }
}
