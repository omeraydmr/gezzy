import Foundation
import Observation
import SwiftUI
import GezzyKit

/// Biten seyahatlerin anonim rota raporunu, kullanıcı kapatmadıysa sunucuya gönderir.
@MainActor @Observable
final class RouteReporter {
    static let shared = RouteReporter()

    enum Choice: String { case yes, no }

    typealias State = RouteReportState

    /// Seçim yapılmamışsa açık; yalnızca açıkça "Hayır" kapatır.
    var isEnabled: Bool { RouteSharing.isEnabled(storedChoice: choice?.rawValue) }

    /// Her yerde aynı açıklama (tek yerelleştirme anahtarı).
    static let explanation: LocalizedStringKey = "Seyahat bitince — daha önce bitmiş seyahatlerin dahil — gittiğin yerler, sırası ve saatleri, kaç gece ve kaç kişi olduğun, harcama tutarların Gezzy'ye gider. Adın, otelin, uçuşun ve harcama başlıkların gitmez. Profil'den istediğin zaman kapatabilirsin."

    private struct Entry: Codable {
        var reportID: String
        var state: State
    }

    private static let choiceKey = "gezzy.routeSharing.choice"
    private static let entriesKey = "gezzy.routeReports.v1"

    private(set) var choice: Choice?
    private var entries: [String: Entry]
    private var isRunning = false
    /// Kayıtlı durumlar okunamadıysa ham veri korunur: üzerine yazılmaz, gönderim yapılmaz
    /// (rapor kimlikleri yeniden üretilip seyahatler tekrar gönderilmesin).
    private var entriesUnreadable = false
    /// Bu oturumda geri alınan / gönderilmeyecek seyahatler; kayıt yazılamasa da gönderimi engeller.
    private var excludedThisSession: Set<UUID> = []

    private init() {
        let kvs = NSUbiquitousKeyValueStore.default
        kvs.synchronize()
        let local = UserDefaults.standard.string(forKey: Self.choiceKey).flatMap(Choice.init)
        let remote = kvs.string(forKey: Self.choiceKey).flatMap(Choice.init)
        choice = remote ?? local
        // Eski sürümden gelen yerel seçim iCloud'a taşınır.
        if remote == nil, let local {
            kvs.set(local.rawValue, forKey: Self.choiceKey)
            kvs.synchronize()
        }
        entries = [:]
        if let data = UserDefaults.standard.data(forKey: Self.entriesKey) {
            do {
                entries = try JSONDecoder().decode([String: Entry].self, from: data)
            } catch {
                entriesUnreadable = true
                print("RouteReporter: kayıtlı rapor durumları okunamadı; gönderim durduruldu (\(error))")
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.choiceChangedExternally() }
        }
    }

    /// Başka bir cihazdaki seçim değişikliği; açık "Hayır" boş değerin önüne geçer.
    private func choiceChangedExternally() {
        guard let remote = NSUbiquitousKeyValueStore.default.string(forKey: Self.choiceKey).flatMap(Choice.init) else { return }
        choice = remote
        UserDefaults.standard.set(remote.rawValue, forKey: Self.choiceKey)
    }

    func setChoice(_ newValue: Choice?) {
        choice = newValue
        let kvs = NSUbiquitousKeyValueStore.default
        if let newValue {
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.choiceKey)
            kvs.set(newValue.rawValue, forKey: Self.choiceKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.choiceKey)
            kvs.removeObject(forKey: Self.choiceKey)
        }
        kvs.synchronize()
    }

    func state(for tripID: UUID) -> State? { entries[tripID.uuidString]?.state }

    private func save() {
        guard !entriesUnreadable else { return }
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: Self.entriesKey) }
    }

    /// Seyahat için kalıcı rapor kimliği (sunucu yalnızca UUID kabul eder).
    private func reportID(for trip: Trip) -> String {
        if let entry = entries[trip.id.uuidString] { return entry.reportID }
        let id = RouteSharing.reportID(for: trip.id)
        entries[trip.id.uuidString] = Entry(reportID: id, state: .pending(lastAttempt: nil))
        save()
        return id
    }

    private func set(_ state: State, for trip: Trip) {
        let id = reportID(for: trip)
        entries[trip.id.uuidString] = Entry(reportID: id, state: state)
        save()
    }

    func run(store: TripStore) async {
        guard !isRunning, !entriesUnreadable, isEnabled, store.hasCompletedOnboarding else { return }
        isRunning = true
        defer { isRunning = false }
        let service = CommunityService.shared
        for trip in store.trips {
            // Geri çekilen / reddedilen seyahat, topluluk tercihinden bağımsız olarak bir daha gönderilmez.
            var lastAttempt: Date?
            switch state(for: trip.id) {
            case .sent, .rejected, .withdrawn: continue
            case .pending(let date): lastAttempt = date
            case nil: break
            }
            if excludedThisSession.contains(trip.id) || service.choice(for: trip) == .declined { continue }
            // Önceki beklemede izin kapandıysa kalanlar gönderilmez.
            guard isStillWanted(trip) else { break }
            let now = Date()
            guard RouteReportRetry.shouldAttempt(lastAttempt: lastAttempt, now: now) else { continue }
            // Kimlik yalnızca rapor gerçekten oluşuyorsa kaydedilir (üyesi olunan seyahatler kayıt bırakmaz).
            let id = entries[trip.id.uuidString]?.reportID ?? RouteSharing.reportID(for: trip.id)
            guard let report = RouteReport.make(trip: trip, me: store.me.id, reportID: id, now: now) else { continue }
            if entries[trip.id.uuidString] == nil {
                entries[trip.id.uuidString] = Entry(reportID: id, state: .pending(lastAttempt: nil))
                save()
            }
            var contribution = RouteReport.contribution(trip: trip)
            do {
                if let pending = contribution {
                    // Katkı en iyi çabayla: kalıcı ret ya da kota raporu engellemez.
                    do {
                        try await service.contribute(pending)
                    } catch CommunityService.Failure.rejected(let status) where RouteReportRetry.isFinal(status: status) || status == 429 {
                        print("RouteReporter: katkı gönderilemedi (\(status)); rapora devam")
                        contribution = nil
                    }
                }
                // Bekleme sırasında geri alındıysa, izin kapandıysa raporu gönderme.
                guard isStillWanted(trip) else {
                    await stopUnwanted(trip, reportID: nil, contribution: contribution)
                    continue
                }
                try await service.sendReport(report)
                guard isStillWanted(trip) else {
                    await stopUnwanted(trip, reportID: id, contribution: contribution)
                    continue
                }
                set(.sent, for: trip)
                service.setChoice(.shared, for: trip)
            } catch CommunityService.Failure.notConfigured {
                continue
            } catch CommunityService.Failure.rejected(let status) where RouteReportRetry.isFinal(status: status) {
                print("RouteReporter: sunucu raporu reddetti (\(status))")
                // Bekleme sırasında geri alındıysa o karar korunur.
                if isStillWanted(trip) {
                    set(.rejected, for: trip)
                } else {
                    await stopUnwanted(trip, reportID: id, contribution: contribution)
                }
            } catch {
                if isStillWanted(trip) {
                    set(.pending(lastAttempt: Date()), for: trip)
                } else {
                    await stopUnwanted(trip, reportID: id, contribution: contribution)
                }
            }
        }
    }

    /// İstenmeyen gönderimi durdurur: ulaşan parçaları geri çeker. Gönderim sürerken paylaşım kapatıldıysa
    /// seyahat de geri çekilmiş sayılır; böylece rapor sunucuda beklemede kalmaz, yeniden de gönderilmez.
    private func stopUnwanted(_ trip: Trip, reportID: String?, contribution: CommunityPlaces.Contribution?) async {
        if !isExcluded(trip) { markWithdrawn(trip) }
        await undoIfWithdrawn(trip, reportID: reportID, contribution: contribution)
    }

    /// Geri alınmış.
    private func isExcluded(_ trip: Trip) -> Bool {
        excludedThisSession.contains(trip.id) || state(for: trip.id) == .withdrawn
    }

    private func isStillWanted(_ trip: Trip) -> Bool {
        isEnabled && !isExcluded(trip)
    }

    /// Geri alma kararını kaydeder; kayıt okunamıyorsa en azından bu oturumda gönderimi engeller.
    private func markWithdrawn(_ trip: Trip) {
        excludedThisSession.insert(trip.id)
        if entriesUnreadable {
            print("RouteReporter: kayıtlar okunamadığı için geri alma yalnızca bu oturumda tutuluyor")
        }
        set(.withdrawn, for: trip)
    }

    /// Gönderim sürerken geri alınan seyahatin sunucuya ulaşmış parçalarını (en iyi çabayla) geri çeker.
    private func undoIfWithdrawn(_ trip: Trip, reportID: String?, contribution: CommunityPlaces.Contribution?) async {
        guard isExcluded(trip) else { return }
        let service = CommunityService.shared
        if let reportID { try? await service.withdrawReport(id: reportID) }
        if let contribution { try? await service.withdraw(contribution) }
    }

    /// Gönderilmiş raporu ve katkıları geri çeker. Topluluk kartı yeniden "Paylaş/Paylaşma" sorar.
    func withdraw(_ trip: Trip) async throws {
        let service = CommunityService.shared
        try await service.withdrawReport(id: reportID(for: trip))
        if let contribution = RouteReport.contribution(trip: trip) {
            try await service.withdraw(contribution)
        }
        markWithdrawn(trip)
        service.clearChoice(for: trip)
    }

    /// Henüz gönderilmemiş seyahati gönderme; `.withdrawn` durumu tekrar gönderimi engeller.
    func exclude(_ trip: Trip) {
        markWithdrawn(trip)
    }
}
