import BackgroundTasks
import Foundation
import GezzyKit
import os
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
        // Bir sonraki tarama şimdiden istenir: görev süre dolunca askıya alınırsa da plan kaybolmaz.
        schedule()
        let run = TaskRun()
        let work = Task { @MainActor in
            // Sahne daha önce başlattıysa yalnızca yeni değişiklikler çekilir.
            await CloudSync.shared.startOrRefresh(with: store)
            await AlbumUploader.shared.start(store: store)
            let tripIDs = store.trips.filter { trip in
                SharedAlbum.canView(store.me.id, in: trip)
                    && AlbumUploadQueue.isScanWindow(start: trip.startDate, end: trip.endDate, now: .now)
            }.map(\.id)
            // Bu görev sürerken kısa arka plan süresinin dolması hazırlamayı durdurmasın.
            tripIDs.forEach(AlbumSync.shared.claimBackground)
            defer { tripIDs.forEach(AlbumSync.shared.releaseBackground) }
            for id in tripIDs {
                if run.stopRequested { break }
                await AlbumSync.shared.sync(id, store: store, shouldStop: { run.stopRequested })
            }
            store.flush()
            guard !run.stopRequested else { return }
            // Görev bitmeden yeni fotoğraflar seyahat kaydıyla gönderilir ve yüklemeleri iCloud kuyruğuna girer;
            // gecikmeli (debounce) yollar beklenirse süreç askıya alınıp hiçbiri başlamayabilirdi.
            await CloudSync.shared.pushNow()
            await AlbumUploader.shared.startPendingNow()
        }
        task.expirationHandler = {
            // Süre doldu: hemen tamamlanır (iCloud indirmesi ya da eşitleme beklenmez), iş durdurulur.
            run.stop()
            work.cancel()
            if run.claimCompletion() { task.setTaskCompleted(success: false) }
            Task { @MainActor in
                PhotoLibrary.shared.cancelAlbumRequests()
                AppServices.store.flush()
            }
        }
        await work.value
        schedule()
        if run.claimCompletion() { task.setTaskCompleted(success: !run.stopRequested) }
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

    /// Hazırlama bitene kadar ilerlemeyi sisteme yansıtır; bu sürede seyahat bu göreve aittir (kısa arka plan
    /// süresinin dolması hazırlamayı durdurmaz).
    @available(iOS 26, *)
    private static func follow(_ task: BGContinuedProcessingTask, tripID: UUID) async {
        let title = String(localized: "Ortak albüm hazırlanıyor")
        let run = TaskRun()
        AlbumSync.shared.claimBackground(tripID)
        task.progress.totalUnitCount = 0
        task.progress.completedUnitCount = 0
        let work = Task { @MainActor in
            let started = Date.now
            while !run.stopRequested {
                let sync = AlbumSync.shared
                let progress = sync.progress[tripID]
                // Hazırlama henüz başlamamış olabilir (onaydan hemen sonra); kısa bir süre bekle.
                if progress == nil && !sync.isRunning(tripID) && Date.now.timeIntervalSince(started) > 3 {
                    break
                }
                if let progress, progress.total > 0 {
                    let units = AlbumPreparation.progressUnits(done: progress.done, total: progress.total)
                    task.progress.totalUnitCount = units.total
                    task.progress.completedUnitCount = units.completed
                    task.updateTitle(title, subtitle: String(localized: "\(progress.done)/\(progress.total) fotoğraf"))
                } else if sync.isRunning(tripID) {
                    // Adaylar toplanıyor (toplam henüz bilinmiyor).
                    task.updateTitle(title, subtitle: String(localized: "Fotoğraflar taranıyor…"))
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        task.expirationHandler = {
            // Süre doldu: hemen tamamlanır; sahiplik bırakılınca hazırlama (arka plandaysa) bir sonraki fotoğrafta durur.
            run.stop()
            work.cancel()
            if run.claimCompletion() { task.setTaskCompleted(success: false) }
            Task { @MainActor in PhotoLibrary.shared.cancelAlbumRequests() }
        }
        await work.value
        AlbumSync.shared.releaseBackground(tripID)
        guard !run.stopRequested else { return }
        if task.progress.totalUnitCount == 0 { task.progress.totalUnitCount = 1 }
        task.progress.completedUnitCount = task.progress.totalUnitCount
        // Görev bitmeden fotoğraflar gönderilir ve yüklemeler iCloud kuyruğuna girer.
        await CloudSync.shared.pushNow()
        await AlbumUploader.shared.startPendingNow()
        if run.claimCompletion() { task.setTaskCompleted(success: true) }
    }
}

/// Bir arka plan görevinin tek seferlik tamamlanması ve durdurma isteği. Süre dolma bloğu herhangi bir iş
/// parçacığından gelebileceği için kilitle korunur.
private final class TaskRun: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (completed: false, stopped: false))

    var stopRequested: Bool { state.withLock { $0.stopped } }
    func stop() { state.withLock { $0.stopped = true } }

    /// Yalnızca ilk çağrı true döner; `setTaskCompleted` yalnızca o çağrıyla yapılır.
    func claimCompletion() -> Bool {
        state.withLock { state in
            guard !state.completed else { return false }
            state.completed = true
            return true
        }
    }
}
