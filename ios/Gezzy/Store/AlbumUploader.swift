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
    /// Art arda başarısız işlemlerde bekleme süresi büyür (sıkı yeniden deneme döngüsü olmasın).
    @ObservationIgnored private var failures = 0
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
                self.hasNetwork = satisfied
                self.onWiFi = unmetered
                self.kick()
            }
        }
        monitor.start(queue: DispatchQueue(label: "gezzy.album-upload.path"))
        await reattach()
        kick()
    }

    /// Kısa bir beklemeyle (art arda çağrılar birleşsin) bekleyenleri değerlendirir.
    func kick() {
        schedule(after: .milliseconds(400))
    }

    private func schedule(after delay: Duration) {
        kickTask?.cancel()
        kickTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            run()
        }
    }

    private func run() {
        guard let store, started else { return }
        var waiting: [UUID: Int] = [:]
        var anyBlocked: Blocker?
        for trip in store.trips where SharedAlbum.canView(store.me.id, in: trip) {
            let pending = AlbumUploadQueue.pending(trip.albumPhotos ?? [], me: store.me.id,
                                                   uploaded: cloud.uploadedRecordNames, inFlight: inFlight)
                .filter { CoverImageStore.album.fileURL(named: $0.fileName) != nil }
            guard !pending.isEmpty else { continue }
            let network = UploadSettings.shared.network(for: trip.id)
            guard blocker != .quotaExceeded,
                  UploadPolicy.canStart(network, onWiFi: onWiFi, hasNetwork: hasNetwork) else {
                waiting[trip.id] = pending.count
                anyBlocked = blocker == .quotaExceeded ? .quotaExceeded : (hasNetwork ? .waitingForWiFi : .offline)
                continue
            }
            for start in stride(from: 0, to: pending.count, by: Self.chunk) {
                upload(Array(pending[start..<min(start + Self.chunk, pending.count)]), tripID: trip.id, network: network)
            }
        }
        self.waiting = waiting
        if blocker != .quotaExceeded { blocker = anyBlocked }
    }

    private func upload(_ photos: [AlbumPhoto], tripID: UUID, network: UploadNetwork) {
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
        guard !records.isEmpty else { return }
        records.forEach { inFlight.insert($0.recordID.recordName) }
        Task {
            // Önceki oturumun işlemi uygulama kapalıyken bitmiş olabilir (geri çağırma kaybolur): sunucuda zaten
            // olanlar yalnızca üst veriyle yoklanır, büyük dosya yeniden gönderilmez.
            var remaining = records
            if let existing = try? await database.records(for: records.map(\.recordID), desiredKeys: ["kind"]) {
                let found = Set(existing.compactMap { id, result in (try? result.get()) != nil ? id : nil })
                for id in found {
                    inFlight.remove(id.recordName)
                    if let fileName = AlbumUploadQueue.fileName(fromRecordName: id.recordName) {
                        cloud.markAlbumUploaded(fileName, tripID: tripID)
                    }
                }
                remaining = records.filter { !found.contains($0.recordID) }
            }
            guard !remaining.isEmpty else { return }
            let operation = CKModifyRecordsOperation(recordsToSave: remaining, recordIDsToDelete: nil)
            operation.savePolicy = .changedKeys
            operation.isAtomic = false
            let configuration = CKOperation.Configuration()
            configuration.allowsCellularAccess = network.allowsCellular
            configuration.isLongLived = true
            configuration.qualityOfService = .utility
            operation.configuration = configuration
            attachCallbacks(operation)
            database.add(operation)
        }
    }

    /// Kayıt başına sonuç: başarılıysa işaretle; işlem bitince kalanlar yeniden denenir.
    /// Bloklar CloudKit kuyruğundan gelir; yalnızca Sendable değerler ana aktöre taşınır.
    private func attachCallbacks(_ operation: CKModifyRecordsOperation) {
        let names = (operation.recordsToSave ?? []).map(\.recordID.recordName)
        operation.perRecordSaveBlock = { recordID, result in
            let name = recordID.recordName
            let outcome: RecordOutcome
            switch result {
            case let .success(record): outcome = .saved(parentName: record.parent?.recordID.recordName)
            case let .failure(error): outcome = .failed((error as? CKError)?.code)
            }
            Task { @MainActor in AlbumUploader.shared.recordFinished(name, outcome: outcome) }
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

    private func recordFinished(_ name: String, outcome: RecordOutcome) {
        inFlight.remove(name)
        guard let fileName = AlbumUploadQueue.fileName(fromRecordName: name) else { return }
        switch outcome {
        case let .saved(parentName):
            if let tripID = parentName.flatMap(UUID.init(uuidString:)) ?? trip(containing: fileName) {
                cloud.markAlbumUploaded(fileName, tripID: tripID)
            }
        case let .failed(code):
            if code == .serverRecordChanged, let tripID = trip(containing: fileName) {
                // Kayıt zaten var (önceki oturumda yüklenmiş): yüklenmiş say.
                cloud.markAlbumUploaded(fileName, tripID: tripID)
            } else if code == .quotaExceeded {
                blocker = .quotaExceeded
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
        guard let failure else {
            failures = 0
            kick()
            return
        }
        if failure == .quotaExceeded { blocker = .quotaExceeded }
        failures += 1
        let backoff = min(600, 15 * pow(2, Double(min(failures - 1, 6))))
        schedule(after: .seconds(max(retryAfter ?? 0, backoff)))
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
            attachCallbacks(operation)
            // Veritabanı işlemle birlikte saklanır (özel ya da paylaşılan); yoksa kapsayıcı varsayılanı.
            if let database = operation.database {
                database.add(operation)
            } else {
                container.add(operation)
            }
        }
    }

    /// Kullanıcı iCloud alanını boşalttıktan sonra (albüm ekranındaki düğme) tekrar dene.
    func retryAfterQuota() {
        blocker = nil
        failures = 0
        kick()
    }
}
