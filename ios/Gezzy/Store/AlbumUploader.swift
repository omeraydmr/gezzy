import CloudKit
import Foundation
import Network
import Observation
import os
import GezzyKit

/// Kendi ortak albüm dosyalarımı ağ politikasına göre, sistem tarafından sürdürülen (long-lived) CloudKit
/// işlemleriyle yükler. Uygulama askıya alınsa ya da kapansa da yükleme iCloud tarafından tamamlanır.
@MainActor @Observable
final class AlbumUploader {
    static let shared = AlbumUploader()

    enum Blocker: Equatable { case waitingForWiFi, offline, quotaExceeded }

    /// Seyahat → bekleyen (henüz başlatılmamış) dosya sayısı.
    private(set) var waiting: [UUID: Int] = [:]
    private(set) var blocker: Blocker?

    @ObservationIgnored private weak var store: TripStore?
    @ObservationIgnored private var inFlight: Set<String> = []
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var onWiFi = false
    @ObservationIgnored private var hasNetwork = false
    @ObservationIgnored private var started = false
    @ObservationIgnored private var kickTask: Task<Void, Never>?
    /// Art arda başarısız işlemlerde bekleme süresi büyür; `kick()` bu tarihten önce çalıştırmaz.
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var nextAllowedRun: Date?
    /// Kalıcı hatayla (ör. yetki yok) reddedilen dosyalar: bu oturumda, seyahatteki yetkimiz değişene kadar
    /// yeniden denenmez. Seyahat → (hata anındaki yetki, kayıt adları).
    @ObservationIgnored private var rejected: [UUID: (access: ShareAccess?, names: Set<String>)] = [:]
    private static let chunk = 12
    private static let log = Logger(subsystem: "com.omeraydemir.gezzy", category: "AlbumUploader")

    private var cloud: CloudSync { .shared }

    /// Açılışta bir kez: ağ izlenir, önceki oturumdan kalan uzun ömürlü işlemlere yeniden bağlanılır.
    func start(store: TripStore) async {
        guard !started else { return }
        started = true
        self.store = store
        UploadSettings.shared.onChange = { [weak self] in self?.kick() }
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            // Kablolu bağlantı da "pahalı değil" sayılır; Wi-Fi gibi davranır.
            let unmetered = satisfied && !path.isExpensive
            Task { @MainActor in
                guard let self else { return }
                // Bağlantı geldi ya da Wi-Fi'a geçildi: ağ kaynaklı geri çekilme sıfırlanır.
                if (satisfied && !self.hasNetwork) || (unmetered && !self.onWiFi) { self.nextAllowedRun = nil }
                self.hasNetwork = satisfied
                self.onWiFi = unmetered
                self.kick()
            }
        }
        monitor.start(queue: DispatchQueue(label: "gezzy.album-upload.path"))
        await reattach()
        kick()
    }

    /// Kısa bir beklemeyle (art arda çağrılar birleşsin) bekleyenleri değerlendirir; geri çekilme sürerken
    /// o süre dolana kadar bekler.
    func kick() {
        var delay: Duration = .milliseconds(400)
        if let next = nextAllowedRun {
            let remaining = next.timeIntervalSinceNow
            if remaining > 0.4 { delay = .milliseconds(Int(remaining * 1000)) }
        }
        kickTask?.cancel()
        kickTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            run(startUploads: true)
        }
    }

    /// Arka plan görevi bitmeden: beklemeden değerlendirir ve başlatılan yüklemelerin yoklaması bitip uzun ömürlü
    /// işlemleri iCloud kuyruğuna eklenene kadar bekler (görev erken biterse yükleme hiç başlamazdı).
    /// Geri çekilme sürüyorsa beklenmez; sonraki fırsata kalır.
    func startPendingNow() async {
        guard started else { return }
        if let next = nextAllowedRun, next > .now { return }
        kickTask?.cancel()
        kickTask = nil
        for task in run(startUploads: true) { await task.value }
    }

    /// Şu anki bağlantıda bu seyahatin albümü için ağ (iCloud'dan özgün fotoğraf indirme dahil) kullanılabilir mi.
    /// İzleme başlamadıysa bağlantı bilinmez: kullanılmaz.
    func allowsNetwork(for tripID: UUID) -> Bool {
        started && AlbumPreparation.allowsNetworkFetch(UploadSettings.shared.network(for: tripID), onWiFi: onWiFi,
                                                       hasNetwork: hasNetwork)
    }

    /// Bekleyenleri ve engeli hesaplar; `startUploads` ise başlatılabilenleri yükler. Başlatılanların görevleri döner.
    @discardableResult
    private func run(startUploads: Bool) -> [Task<Void, Never>] {
        guard let store, started else { return [] }
        var tasks: [Task<Void, Never>] = []
        var waiting: [UUID: Int] = [:]
        var anyBlocked: Blocker?
        for trip in store.trips where SharedAlbum.canView(store.me.id, in: trip) {
            // iCloud hazır değilse, paylaşılan bölge bilinmiyorsa ya da yalnızca görüntüleme yetkimiz varsa
            // yüklenmez (yanlış veritabanına/bölgeye gitmesin, reddedilecek dosya tekrar tekrar gönderilmesin).
            guard cloud.canUploadAlbum(to: trip.id) else { continue }
            if let entry = rejected[trip.id], entry.access != cloud.myAccess[trip.id] { rejected[trip.id] = nil }
            let skipped = rejected[trip.id]?.names ?? []
            let pending = AlbumUploadQueue.pending(trip.albumPhotos ?? [], me: store.me.id,
                                                   uploaded: cloud.uploadedRecordNames, inFlight: inFlight.union(skipped))
                .filter { CoverImageStore.album.fileURL(named: $0.fileName) != nil }
            guard !pending.isEmpty else { continue }
            let network = UploadSettings.shared.network(for: trip.id)
            guard blocker != .quotaExceeded,
                  UploadPolicy.canStart(network, onWiFi: onWiFi, hasNetwork: hasNetwork) else {
                waiting[trip.id] = pending.count
                anyBlocked = blocker == .quotaExceeded ? .quotaExceeded : (hasNetwork ? .waitingForWiFi : .offline)
                continue
            }
            guard startUploads else { continue }
            for start in stride(from: 0, to: pending.count, by: Self.chunk) {
                if let task = upload(Array(pending[start..<min(start + Self.chunk, pending.count)]), tripID: trip.id,
                                     network: network) {
                    tasks.append(task)
                }
            }
        }
        self.waiting = waiting
        if blocker != .quotaExceeded { blocker = anyBlocked }
        return tasks
    }

    /// Yoklamayı ve uzun ömürlü işlemin kuyruğa eklenmesini yapan görevi döner.
    private func upload(_ photos: [AlbumPhoto], tripID: UUID, network: UploadNetwork) -> Task<Void, Never>? {
        let parent = cloud.recordID(for: tripID)
        let database = cloud.database(for: tripID)
        let records: [CKRecord] = photos.compactMap { photo in
            guard let url = CoverImageStore.album.fileURL(named: photo.fileName) else { return nil }
            let record = CKRecord(recordType: "Photo",
                                  recordID: CKRecord.ID(recordName: AlbumUploadQueue.recordName(for: photo.fileName),
                                                        zoneID: parent.zoneID))
            record["name"] = photo.fileName as CKRecordValue
            record["kind"] = "album" as CKRecordValue
            record["asset"] = CKAsset(fileURL: url)
            record.setParent(parent)
            return record
        }
        guard !records.isEmpty else { return nil }
        records.forEach { inFlight.insert($0.recordID.recordName) }
        return Task {
            // Önceki oturumun işlemi uygulama kapalıyken bitmiş olabilir (geri çağırma kaybolur): sunucuda zaten
            // olanlar yalnızca üst veriyle yoklanır, büyük dosya yeniden gönderilmez.
            let found = await Self.existingIDs(records.map(\.recordID), in: database, allowsCellular: network.allowsCellular)
            for id in found {
                inFlight.remove(id.recordName)
                if let fileName = AlbumUploadQueue.fileName(fromRecordName: id.recordName) {
                    cloud.markAlbumUploaded(fileName, tripID: tripID)
                }
            }
            let remaining = records.filter { !found.contains($0.recordID) }
            guard !remaining.isEmpty else { return }
            let operation = CKModifyRecordsOperation(recordsToSave: remaining, recordIDsToDelete: nil)
            operation.savePolicy = .changedKeys
            operation.isAtomic = false
            let configuration = CKOperation.Configuration()
            configuration.allowsCellularAccess = network.allowsCellular
            configuration.isLongLived = true
            configuration.qualityOfService = .utility
            operation.configuration = configuration
            attachCallbacks(operation, tripID: tripID)
            database.add(operation)
        }
    }

    /// Sunucuda zaten bulunan kayıtlar (yalnızca üst veri; yüklemeyle aynı hücresel izniyle).
    /// Yoklama başarısızsa boş döner, yükleme yine denenir.
    private nonisolated static func existingIDs(_ ids: [CKRecord.ID], in database: CKDatabase,
                                                allowsCellular: Bool) async -> Set<CKRecord.ID> {
        await withCheckedContinuation { continuation in
            let operation = CKFetchRecordsOperation(recordIDs: ids)
            operation.desiredKeys = ["kind"]
            let configuration = CKOperation.Configuration()
            configuration.allowsCellularAccess = allowsCellular
            configuration.qualityOfService = .utility
            operation.configuration = configuration
            let found = OSAllocatedUnfairLock(initialState: Set<CKRecord.ID>())
            operation.perRecordResultBlock = { id, result in
                if case .success = result { found.withLock { _ = $0.insert(id) } }
            }
            operation.fetchRecordsResultBlock = { _ in
                continuation.resume(returning: found.withLock { $0 })
            }
            database.add(operation)
        }
    }

    /// Kayıt başına sonuç: başarılıysa işaretle; işlem bitince kalanlar yeniden denenir.
    /// Bloklar CloudKit kuyruğundan gelir; yalnızca Sendable değerler ana aktöre taşınır.
    private func attachCallbacks(_ operation: CKModifyRecordsOperation, tripID: UUID?) {
        let names = (operation.recordsToSave ?? []).map(\.recordID.recordName)
        operation.perRecordSaveBlock = { recordID, result in
            let name = recordID.recordName
            let outcome: RecordOutcome
            switch result {
            case let .success(record): outcome = .saved(parentName: record.parent?.recordID.recordName)
            case let .failure(error): outcome = .failed((error as? CKError)?.code)
            }
            Task { @MainActor in AlbumUploader.shared.recordFinished(name, outcome: outcome, tripID: tripID) }
        }
        operation.modifyRecordsResultBlock = { result in
            var code: CKError.Code?
            var retryAfter: Double?
            if case let .failure(error) = result {
                let ckError = error as? CKError
                code = ckError?.code ?? .internalError
                retryAfter = ckError?.retryAfterSeconds
            }
            Task { @MainActor in AlbumUploader.shared.operationFinished(names, failure: code, retryAfter: retryAfter) }
        }
    }

    private enum RecordOutcome: Sendable {
        case saved(parentName: String?)
        case failed(CKError.Code?)
    }

    /// Yeniden denemekle düzelmeyecek kayıt hataları.
    private static let permanentCodes: Set<CKError.Code> = [
        .permissionFailure, .invalidArguments, .constraintViolation, .assetFileNotFound,
        .badContainer, .missingEntitlement, .incompatibleVersion,
        // `.referenceViolation` (üst seyahat kaydı henüz sunucuda yok) geçicidir: seyahat itilince düzelir.
    ]

    private func recordFinished(_ name: String, outcome: RecordOutcome, tripID: UUID?) {
        inFlight.remove(name)
        guard let fileName = AlbumUploadQueue.fileName(fromRecordName: name) else { return }
        switch outcome {
        case let .saved(parentName):
            if let tripID = parentName.flatMap(UUID.init(uuidString:)) ?? tripID ?? trip(containing: fileName) {
                cloud.markAlbumUploaded(fileName, tripID: tripID)
            }
        case let .failed(code):
            // `.changedKeys` ile kayıt zaten varsa üzerine yazılır; `serverRecordChanged` gelmez.
            if code == .quotaExceeded {
                blocker = .quotaExceeded
            } else if let code, Self.permanentCodes.contains(code),
                      let tripID = tripID ?? trip(containing: fileName) {
                let access = cloud.myAccess[tripID]
                var entry = rejected[tripID].flatMap { $0.access == access ? $0 : nil } ?? (access: access, names: [])
                entry.names.insert(name)
                rejected[tripID] = entry
                Self.log.error("Album upload rejected for \(name, privacy: .public): \(code.rawValue)")
            } else {
                Self.log.error("Album upload failed for \(name, privacy: .public): \(String(describing: code), privacy: .public)")
            }
        }
    }

    private func trip(containing fileName: String) -> UUID? {
        store?.trips.first { ($0.albumPhotos ?? []).contains { $0.fileName == fileName } }?.id
    }

    private func operationFinished(_ names: [String], failure: CKError.Code?, retryAfter: Double?) {
        names.forEach { inFlight.remove($0) }
        if let failure {
            if failure == .quotaExceeded { blocker = .quotaExceeded }
            failures += 1
            let backoff = min(600, 15 * pow(2, Double(min(failures - 1, 6))))
            nextAllowedRun = Date.now.addingTimeInterval(max(retryAfter ?? 0, backoff))
        } else {
            failures = 0
            nextAllowedRun = nil
        }
        // Durum (ör. iCloud dolu) hemen görünsün; yeni yükleme geri çekilme süresine uyar.
        run(startUploads: false)
        kick()
    }

    /// Önceki oturumun uzun ömürlü işlemleri: geri çağırmalar yeniden bağlanır ve işlem kuyruğa geri eklenir.
    private func reattach() async {
        let container = cloud.container
        guard let ids = try? await container.allLongLivedOperationIDs() else { return }
        for id in ids {
            guard let operation = try? await container.longLivedOperation(for: id) as? CKModifyRecordsOperation else { continue }
            let records = operation.recordsToSave ?? []
            guard !records.isEmpty,
                  records.allSatisfy({ AlbumUploadQueue.fileName(fromRecordName: $0.recordID.recordName) != nil })
            else { continue }
            records.forEach { inFlight.insert($0.recordID.recordName) }
            let tripID = records.first?.parent.flatMap { UUID(uuidString: $0.recordID.recordName) }
            attachCallbacks(operation, tripID: tripID)
            // Veritabanı işlemle birlikte saklanır (özel ya da paylaşılan); yoksa kapsayıcı varsayılanı.
            if let database = operation.database {
                database.add(operation)
            } else {
                container.add(operation)
            }
        }
    }

    /// Seyahat kaydı buluta yazıldı: üst kayıt artık var; o seyahatin reddedilenleri ve geri çekilme sıfırlanır,
    /// bekleyenler hemen denenir.
    func tripSaved(_ tripID: UUID) {
        rejected[tripID] = nil
        failures = 0
        nextAllowedRun = nil
        kick()
    }

    /// Kullanıcı iCloud alanını boşalttıktan sonra (albüm ekranındaki düğme) tekrar dene.
    func retryAfterQuota() {
        blocker = nil
        failures = 0
        nextAllowedRun = nil
        kick()
    }
}
