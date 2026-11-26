import BackgroundTasks
import Foundation
import GezzyKit
import UIKit

/// Ortak albüm için arka plan görevleri: periyodik tarama (BGProcessingTask) ve iOS 26'da kullanıcının başlattığı
/// hazırlamanın sistem ilerlemesiyle sürmesi (BGContinuedProcessingTask).
@MainActor
enum AlbumBackground {
    static let processingID = "com.omeraydemir.gezzy.album-sync"
    static let preparePrefix = "com.omeraydemir.gezzy.album-prepare"

    /// Aynı kimliği ikinci kez kaydetmek uygulamayı sonlandırır; kaydedilenler burada tutulur.
    private static var registered: Set<String> = []

    /// `didFinishLaunching` içinde, dönmeden önce çağrılmalı.
    static func register() {
        guard registered.insert(processingID).inserted else { return }
        // Ana kuyrukta çalışır: depo ve eşitleme ana aktörde.
        BGTaskScheduler.shared.register(forTaskWithIdentifier: processingID, using: .main) { task in
            guard let task = task as? BGProcessingTask else { return }
            MainActor.assumeIsolated {
                _ = Task { await handle(task) }
            }
        }
    }

    /// Albümü açık ve tarama döneminde gezi varsa bir sonraki taramayı ister.
    static func schedule(now: Date = .now) {
        let store = AppServices.store
        // Depo okunamadıysa (cihaz kilitli) seyahatler bilinmiyor: mevcut istek iptal edilmez, yenisi istenir.
        guard store.isLoaded else {
            submit(now: now)
            return
        }
        let active = store.trips.contains { trip in
            SharedAlbum.canView(store.me.id, in: trip)
                && AlbumUploadQueue.isScanWindow(start: trip.startDate, end: trip.endDate, now: now)
        }
        guard active else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: processingID)
            return
        }
        submit(now: now)
    }

    private static func submit(now: Date) {
        let request = BGProcessingTaskRequest(identifier: processingID)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        request.earliestBeginDate = now.addingTimeInterval(30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func handle(_ task: BGProcessingTask) async {
        // Cihaz kilitli: trips.json ve albüm dosyaları `.completeFileProtection` ile korunuyor, okunamaz.
        // Boş görünen depoyla eşitleme ya da planlama yapılırsa yerel seyahatler kaybolabilir; sonraya bırakılır.
        let store = AppServices.store
        if UIApplication.shared.isProtectedDataAvailable { store.reloadIfNeeded() }
        guard UIApplication.shared.isProtectedDataAvailable, store.isLoaded else {
            submit(now: .now)
            task.setTaskCompleted(success: false)
            return
        }
        let work = Task { @MainActor in
            let store = AppServices.store
            if !CloudSync.shared.hasStarted { await CloudSync.shared.start(with: store) }
            await AlbumUploader.shared.start(store: store)
            for trip in store.trips where SharedAlbum.canView(store.me.id, in: trip)
                && AlbumUploadQueue.isScanWindow(start: trip.startDate, end: trip.endDate, now: .now) {
                guard !Task.isCancelled else { break }
                await AlbumSync.shared.sync(trip.id, store: store)
            }
            store.flush()
            AlbumUploader.shared.kick()
        }
        task.expirationHandler = { work.cancel() }
        await work.value
        schedule()
        task.setTaskCompleted(success: !work.isCancelled)
    }

    /// iOS 26+: kullanıcı fotoğraflarını paylaşmaya onay verdiğinde başlayan hazırlama, uygulamadan çıkılsa da
    /// sistemin ilerleme göstergesiyle sürer. Eski sürümlerde no-op (beginBackgroundTask yeterli).
    static func continueInBackground(tripID: UUID, tripName: String) {
        guard #available(iOS 26, *) else { return }
        let identifier = "\(preparePrefix).\(tripID.uuidString)"
        // Sürekli işleme görevleri açılıştan sonra da kaydedilebilir; ama her kimlik yalnızca bir kez.
        if registered.insert(identifier).inserted {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
                guard let task = task as? BGContinuedProcessingTask else { return }
                MainActor.assumeIsolated {
                    _ = Task { await follow(task, tripID: tripID) }
                }
            }
        }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier,
                                                       title: String(localized: "Ortak albüm hazırlanıyor"),
                                                       subtitle: tripName)
        request.strategy = .fail
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Hazırlama bitene kadar ilerlemeyi sisteme yansıtır.
    @available(iOS 26, *)
    private static func follow(_ task: BGContinuedProcessingTask, tripID: UUID) async {
        task.progress.totalUnitCount = 100
        let work = Task { @MainActor in
            let started = Date.now
            while !Task.isCancelled {
                let progress = AlbumSync.shared.progress[tripID]
                // Hazırlama henüz başlamamış olabilir (onaydan hemen sonra); kısa bir süre bekle.
                if progress == nil && !AlbumSync.shared.isRunning(tripID) && Date.now.timeIntervalSince(started) > 3 {
                    break
                }
                if let progress, progress.total > 0 {
                    task.progress.completedUnitCount = Int64(Double(progress.done) / Double(progress.total) * 100)
                    task.updateTitle(String(localized: "Ortak albüm hazırlanıyor"),
                                     subtitle: String(localized: "\(progress.done)/\(progress.total) fotoğraf"))
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        task.expirationHandler = { work.cancel() }
        await work.value
        task.progress.completedUnitCount = task.progress.totalUnitCount
        AlbumUploader.shared.kick()
        task.setTaskCompleted(success: !work.isCancelled)
    }
}
