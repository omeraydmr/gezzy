import CloudKit
import SwiftUI
import GezzyKit
import UIKit
import UserNotifications

@main
struct GezzyApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = AppServices.store
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            TripsView()
                .environment(store)
                .environment(Entitlements.shared)
                .environment(\.locale, AppFormat.locale)
                .tint(Color.ink)
                .task {
                    #if DEBUG
                    DemoSeed.installIfRequested(store: store)
                    #endif
                    // Premium durumu diğer başlangıç işlerini bekletmeden yüklenir.
                    async let premiumLoaded: Void = Entitlements.shared.load()
                    // Kilitliyken (arka planda) açıldıysak seyahatler cihaz açılınca okunur; boş depoyla
                    // eşitleme, bildirim ya da widget güncellemesi yapılmaz.
                    store.reloadIfNeeded()
                    await store.waitUntilLoaded()
                    WidgetBridge.shared.tripsChanged(store.trips)
                    // Arka plan görevi zaten başlattıysa tüm seyahatler yeniden çekilip gönderilmez.
                    await CloudSync.shared.startOrRefresh(with: store)
                    await AlbumUploader.shared.start(store: store)
                    NotificationScheduler.shared.documentsChanged(store.me.passport)
                    NotificationScheduler.shared.tripsChanged(store.trips)
                    LiveActivityController.refresh(trips: store.trips)
                    await RouteReporter.shared.run(store: store)
                    await premiumLoaded
                }
                .onOpenURL { url in
                    if let link = TripLink(url: url) {
                        AppRouter.shared.open(link)
                    } else if url.isFileURL {
                        AppRouter.shared.importFile(url)
                    }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                store.flush()
                AlbumBackground.schedule()
            }
            if phase == .active {
                // Yedek: koruma bildirimi kaçtıysa öne gelişte yeniden okunur.
                store.reloadIfNeeded()
                NotificationScheduler.shared.appBecameActive()
                Task { await CloudSync.shared.refresh() }
                AlbumUploader.shared.kick()
                LiveActivityController.refresh(trips: store.trips)
                // Abonelik bitişi `Transaction.updates` ile gelmez; ön plana gelişte yeniden bakılır.
                Task { await Entitlements.shared.refresh() }
                Task { await RouteReporter.shared.run(store: store) }
                Task { await PhotosExporter.shared.mirrorAll(store: store) }
            }
        }
    }
}

/// iCloud davet bağlantısının uygulamada açılabilmesi için sahne temsilcisi gerekir.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // CloudKit sessiz bildirimleri için (kullanıcıdan izin gerektirmez).
        application.registerForRemoteNotifications()
        // Arka plan görevleri dönmeden önce kaydedilmeli.
        AlbumBackground.register()
        return true
    }

    /// Başka bir cihazda yapılan değişiklik: CloudKit sessiz bildirimi.
    func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        guard CKNotification(fromRemoteNotificationDictionary: userInfo) != nil else { return .noData }
        return await CloudSync.shared.handleRemoteNotification() ? .newData : .noData
    }

    /// Uygulama açıkken de bildirimleri göster.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    /// Bildirime dokunuldu: ilgili seyahatin ilgili sekmesini aç.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let link = TripLink(userInfo: response.notification.request.content.userInfo) else { return }
        await MainActor.run { AppRouter.shared.open(link) }
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata) {
        Task { @MainActor in
            await CloudSync.shared.accept(cloudKitShareMetadata)
        }
    }

    /// Widget ve canlı karttan gelen `gezzy://` bağlantıları; Wallet, Dosyalar ya da Mail'den paylaşılan
    /// rezervasyon dosyaları (.pkpass, PDF).
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        handle(URLContexts)
    }

    /// Uygulama kapalıyken dosya ya da bağlantıyla açıldı.
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        handle(connectionOptions.urlContexts)
    }

    private func handle(_ contexts: Set<UIOpenURLContext>) {
        for context in contexts {
            let url = context.url
            Task { @MainActor in
                if let link = TripLink(url: url) {
                    AppRouter.shared.open(link)
                } else if url.isFileURL {
                    AppRouter.shared.importFile(url)
                }
            }
        }
    }
}
