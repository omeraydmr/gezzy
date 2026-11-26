import CoreLocation
import Photos
import GezzyKit

/// Ortak albüm fotolarını Fotoğraflar'a kaydeder, albüme ekler ve gezi albümünü aynalar. Hiçbir şey silmez.
@MainActor
final class PhotosExporter {
    static let shared = PhotosExporter()
    enum Failure: Error { case denied, albumUnavailable }

    private var mirroring: Set<UUID> = []

    /// PhotoKit değişiklik bloğundan yer tutucuyu dışarı taşımak için.
    private final class Box<T>: @unchecked Sendable { var value: T? }

    // MARK: İzin

    private func ensureAddAccess() async throws -> Bool {
        let readWrite = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if readWrite == .authorized || readWrite == .limited { return true }
        let add = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard add == .authorized else { throw Failure.denied }
        return false   // yalnızca ekleme izni: mevcut varlıklara erişilemez
    }

    private func ensureReadWrite() async throws {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        guard status == .authorized || status == .limited else { throw Failure.denied }
    }

    // MARK: Kaydet / ekle

    /// Arşive kaydeder; kendi fotom arşivde zaten varsa yeni kopya oluşturmaz. Kaydedilen (ya da zaten olan) sayıyı döner.
    func save(_ photos: [AlbumPhoto], trip: Trip, store: TripStore) async throws -> Int {
        let canRead = try await ensureAddAccess()
        let map = canRead ? await PhotoLibrary.shared.localIDsBySourceKey(for: trip) : [:]
        return try await write(photos, me: store.me.id, map: map, into: nil)
    }

    func add(_ photos: [AlbumPhoto], to album: PHAssetCollection, trip: Trip, store: TripStore) async throws -> Int {
        try await ensureReadWrite()
        let map = await PhotoLibrary.shared.localIDsBySourceKey(for: trip)
        return try await write(photos, me: store.me.id, map: map, into: album)
    }

    private func write(_ photos: [AlbumPhoto], me: UUID, map: [String: String], into album: PHAssetCollection?) async throws -> Int {
        var existingIDs: [String] = []
        var files: [(URL, AlbumPhoto)] = []
        for photo in photos {
            switch AlbumMirror.source(for: photo, me: me, localIDBySourceKey: map) {
            case let .existingAsset(id): existingIDs.append(id)
            case let .file(name):
                if let url = CoverImageStore.album.fileURL(named: name) { files.append((url, photo)) }
            }
        }
        let existing = PHAsset.fetchAssets(withLocalIdentifiers: existingIDs, options: nil)
        let fileItems = files.map { (url: $0.0, date: $0.1.takenAt, coordinate: $0.1.coordinate) }
        try await PHPhotoLibrary.shared().performChanges {
            var placeholders: [PHObjectPlaceholder] = []
            for item in fileItems {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, fileURL: item.url, options: nil)
                request.creationDate = item.date
                if let c = item.coordinate { request.location = CLLocation(latitude: c.latitude, longitude: c.longitude) }
                if let placeholder = request.placeholderForCreatedAsset { placeholders.append(placeholder) }
            }
            if let album, let change = PHAssetCollectionChangeRequest(for: album) {
                change.addAssets(existing)
                change.addAssets(placeholders as NSArray)
            }
        }
        return existing.count + fileItems.count
    }

    // MARK: Albümler

    func createAlbum(named title: String) async throws -> PHAssetCollection {
        try await ensureReadWrite()
        let box = Box<String>()
        try await PHPhotoLibrary.shared().performChanges {
            box.value = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                .placeholderForCreatedAssetCollection.localIdentifier
        }
        guard let id = box.value,
              let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
        else { throw Failure.albumUnavailable }
        return album
    }

    /// Fotoğraf eklenebilen kullanıcı albümleri, ada göre.
    func userAlbums() -> [PHAssetCollection] {
        var result: [PHAssetCollection] = []
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
            .enumerateObjects { collection, _, _ in
                if collection.canPerform(.addContent) { result.append(collection) }
            }
        return result.sorted { ($0.localizedTitle ?? "").localizedStandardCompare($1.localizedTitle ?? "") == .orderedAscending }
    }

    // MARK: Ayna

    /// Gezi albümünü bulur ya da (kullanıcı sildiyse yeniden) oluşturur, eksik fotoları ekler.
    func mirror(_ tripID: UUID, store: TripStore) async {
        let prefs = AlbumMirrorPrefs.shared
        guard prefs.isEnabled(tripID), let trip = store.trip(tripID), SharedAlbum.canView(store.me.id, in: trip),
              !mirroring.contains(tripID) else { return }
        mirroring.insert(tripID)
        defer { mirroring.remove(tripID) }
        do {
            var album = prefs.albumID(tripID).flatMap {
                PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [$0], options: nil).firstObject
            }
            if album == nil {
                let created = try await createAlbum(named: AlbumMirror.albumTitle(tripName: trip.name))
                // Yeni albüm: önceki aynalama kaydı geçersiz (kullanıcı eski albümü silmiş olabilir).
                prefs.remove(trip: tripID)
                prefs.setEnabled(true, trip: tripID)
                prefs.setAlbumID(created.localIdentifier, trip: tripID)
                album = created
            }
            guard let album else { return }
            let pending = AlbumMirror.pending(visible: SharedAlbum.visiblePhotos(in: trip), mirrored: prefs.mirrored(tripID),
                                              hasFile: { CoverImageStore.album.fileURL(named: $0) != nil })
            guard !pending.isEmpty else { return }
            for chunk in stride(from: 0, to: pending.count, by: 24).map({ Array(pending[$0..<min($0 + 24, pending.count)]) }) {
                _ = try await add(chunk, to: album, trip: trip, store: store)
                prefs.markMirrored(chunk.map(\.id), trip: tripID)
            }
        } catch {
            print("PhotosExporter: ayna başarısız (\(error))")
        }
    }

    func mirrorAll(store: TripStore) async {
        for id in AlbumMirrorPrefs.shared.enabledTrips { await mirror(id, store: store) }
    }
}
