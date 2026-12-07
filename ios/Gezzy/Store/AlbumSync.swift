import Foundation
import Observation
import GezzyKit
import UIKit

/// Ortak albüm: kişi onay verdiyse ve albüm açıksa (en az iki onay) seyahat günlerindeki fotoğraflarını
/// seçilen kalitede (Optimize: 2048 px JPEG, Orijinal: özgün dosya) hazırlar ve albüme ekler; dosyalar iCloud eşitlemesiyle ekibe gider.
@MainActor
@Observable
final class AlbumSync {
    static let shared = AlbumSync()

    /// Seyahat → (hazırlanan, toplam) ilerleme; yükleme sürerken dolu.
    private(set) var progress: [UUID: (done: Int, total: Int)] = [:]
    @ObservationIgnored private var running: Set<UUID> = []

    func isRunning(_ tripID: UUID) -> Bool { running.contains(tripID) }

    /// Bir arka plan görevinin (BGProcessingTask / BGContinuedProcessingTask) sürdürdüğü seyahatler (görev sayısıyla);
    /// bunlarda kısa arka plan süresinin (beginBackgroundTask, ~30 sn) dolması hazırlamayı durdurmaz.
    @ObservationIgnored private var backgroundOwners: [UUID: Int] = [:]

    func isBackgroundOwned(_ tripID: UUID) -> Bool { backgroundOwners[tripID] != nil }
    /// `AlbumBackground` görev başlarken çağırır; her `claim` için bir `release`.
    func claimBackground(_ tripID: UUID) { backgroundOwners[tripID, default: 0] += 1 }
    func releaseBackground(_ tripID: UUID) {
        guard let count = backgroundOwners[tripID] else { return }
        backgroundOwners[tripID] = count > 1 ? count - 1 : nil
    }

    /// Uygulama arka plana geçerken hazırlamayı kısa süre sürdürür; süre biterse kalanlar sonraki fırsata kalır.
    @MainActor private final class BackgroundToken {
        private var id: UIBackgroundTaskIdentifier = .invalid
        private(set) var expired = false
        init(name: String) {
            id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
                self?.expired = true
                self?.end()
            }
        }
        func end() {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
    }

    private static let excludedKey = "gezzy.album.excluded"

    /// Kişinin albümden çıkardığı fotoğraflar (seyahat → kaynak özetleri); tekrar eklenmez. Yalnızca bu cihazda.
    private var excluded: [String: [String]] {
        get { UserDefaults.standard.dictionary(forKey: Self.excludedKey) as? [String: [String]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: Self.excludedKey) }
    }

    func excludedSources(for tripID: UUID) -> Set<String> {
        Set(excluded[tripID.uuidString] ?? [])
    }

    /// Albüm açıksa ve bu kişi onay verdiyse eksik fotoğrafları ekler. Görev iptaliyle durmaz (ekrandan çıkılsa da
    /// hazırlama sürer); arka plan görevi `shouldStop` ile durdurur.
    func sync(_ tripID: UUID, store: TripStore, library: PhotoLibrary = .shared,
              shouldStop: @MainActor () -> Bool = { false }) async {
        guard let trip = store.trip(tripID), SharedAlbum.canView(store.me.id, in: trip), store.canEdit(trip),
              library.canRead, !running.contains(tripID) else { return }
        running.insert(tripID)
        let token = BackgroundToken(name: "album-sync")
        defer {
            token.end()
            running.remove(tripID)
            progress[tripID] = nil
        }

        let candidates = await library.albumCandidates(for: trip)
        let bySource = Dictionary(candidates.map { (SharedAlbum.sourceKey(for: $0.id), $0) }, uniquingKeysWith: { a, _ in a })
        let pending = SharedAlbum.pendingSources(candidates.map { SharedAlbum.sourceKey(for: $0.id) }, owner: store.me.id,
                                                 in: trip, excluded: excludedSources(for: tripID))
        guard !pending.isEmpty else { return }

        var batch: [AlbumPhoto] = []
        for (index, source) in pending.enumerated() {
            // Arka plan süresi doldu (seyahat bir arka plan görevine ait değilse) ya da arka plan görevi durdurdu:
            // kalanlar sonraki fırsata.
            if AlbumPreparation.shouldStop(stopRequested: shouldStop(), shortBackgroundExpired: token.expired,
                                           ownedByBackgroundTask: isBackgroundOwned(tripID)) { break }
            progress[tripID] = (index, pending.count)
            // Kullanıcı bu sırada onayını geri çektiyse dur.
            guard let current = store.trip(tripID), SharedAlbum.canView(store.me.id, in: current),
                  let photo = bySource[source] else { break }
            // Wi-Fi bekleyen gezide iCloud'daki özgün fotoğraf hücresel veriyle indirilmez; cihazda olmayanlar
            // hazırlanamaz ama beklemede kalır (dışlanmaz), sonraki taramada yeniden denenir.
            let allowNetwork = AlbumUploader.shared.allowsNetwork(for: tripID)
            let prepared: (data: Data, fileExtension: String)?
            switch UploadSettings.shared.quality {
            case .optimized: prepared = await library.albumJPEG(for: photo.id, allowNetwork: allowNetwork).map { ($0, "jpg") }
            case .original: prepared = await library.albumOriginal(for: photo.id, allowNetwork: allowNetwork)
            }
            guard let prepared,
                  let name = try? CoverImageStore.album.saveRaw(prepared.data, fileExtension: prepared.fileExtension) else { continue }
            batch.append(AlbumPhoto(ownerID: store.me.id, fileName: name, takenAt: photo.date, coordinate: photo.coordinate,
                                    sourceKey: source))
            // Az az ekle: ekip ilk fotoğrafları beklemeden görür, eşitleme küçük parçalarla ilerler.
            if batch.count == 12 || index == pending.count - 1 {
                commit(batch, to: tripID, store: store)
                batch.removeAll()
            }
        }
        if !batch.isEmpty { commit(batch, to: tripID, store: store) }
    }

    private func commit(_ photos: [AlbumPhoto], to tripID: UUID, store: TripStore) {
        store.update(tripID) { trip in
            guard SharedAlbum.canView(store.me.id, in: trip) else { return }
            trip.albumPhotos = (trip.albumPhotos ?? []) + photos
        }
    }

    /// Kendi fotoğrafını albümden çıkarır; aynı fotoğraf bir daha eklenmez.
    func remove(_ photo: AlbumPhoto, from tripID: UUID, store: TripStore) {
        guard photo.ownerID == store.me.id else { return }
        var list = excluded
        list[tripID.uuidString, default: []].append(photo.sourceKey)
        excluded = list
        store.update(tripID) { trip in
            trip.albumPhotos?.removeAll { $0.id == photo.id }
            if trip.albumPhotos?.isEmpty == true { trip.albumPhotos = nil }
        }
        CoverImageStore.album.delete(named: photo.fileName)
    }

    /// Hiçbir seyahatin albümünde kalmayan (ör. onayını geri çeken kişinin) dosyaları bu cihazdan siler.
    func pruneOrphans(store: TripStore) {
        let used = Set(store.trips.flatMap { $0.albumPhotos ?? [] }.map(\.fileName))
        for name in CoverImageStore.album.allFileNames() where !used.contains(name) && !name.hasPrefix(".") {
            CoverImageStore.album.delete(named: name)
        }
    }

    /// Onay ver; albüm açıldıysa yüklemeyi başlat.
    func consent(_ tripID: UUID, store: TripStore) {
        store.update(tripID) { SharedAlbum.consent(store.me.id, in: &$0) }
        // İlk onaylayan için albüm henüz açık değil, hazırlanacak bir şey yok: sistem ilerlemesi boşuna görünmesin.
        if let trip = store.trip(tripID), SharedAlbum.canView(store.me.id, in: trip) {
            AlbumBackground.continueInBackground(tripID: tripID, tripName: trip.name)
        }
        Task { await sync(tripID, store: store) }
    }

    /// Onayı geri çek: kendi fotoğrafların albümden ve bu cihazdan silinir.
    func withdraw(_ tripID: UUID, store: TripStore) {
        let mine = (store.trip(tripID)?.albumPhotos ?? []).filter { $0.ownerID == store.me.id }
        store.update(tripID) { SharedAlbum.withdraw(store.me.id, in: &$0) }
        mine.forEach { CoverImageStore.album.delete(named: $0.fileName) }
    }
}
