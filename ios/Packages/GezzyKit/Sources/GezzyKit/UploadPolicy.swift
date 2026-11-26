import Foundation

public enum UploadNetwork: String, Codable, CaseIterable, Sendable {
    case wifiOnly, wifiAndCellular
    public var allowsCellular: Bool { self == .wifiAndCellular }
}

public enum UploadQuality: String, Codable, CaseIterable, Sendable {
    /// 2048 px JPEG.
    case optimized
    /// Özgün dosya (HEIC/JPEG).
    case original
}

/// Ortak albüm yükleme politikası: gezi seçimi genel seçimi geçersiz kılar.
public enum UploadPolicy {
    public static func network(global: UploadNetwork, override: UploadNetwork?) -> UploadNetwork { override ?? global }

    public static func canStart(_ network: UploadNetwork, onWiFi: Bool, hasNetwork: Bool) -> Bool {
        hasNetwork && (onWiFi || network.allowsCellular)
    }
}

/// Bu cihazın yükleyeceği albüm dosyaları.
public enum AlbumUploadQueue {
    public static func recordName(for fileName: String) -> String { "album-\(fileName)" }

    public static func fileName(fromRecordName name: String) -> String? {
        name.hasPrefix("album-") ? String(name.dropFirst("album-".count)) : nil
    }

    /// Yalnızca kendi fotolarım; yüklenmiş ya da yolda olanlar elenir.
    public static func pending(_ photos: [AlbumPhoto], me: UUID, uploaded: Set<String>, inFlight: Set<String>) -> [AlbumPhoto] {
        photos.filter { photo in
            let name = recordName(for: photo.fileName)
            return photo.ownerID == me && !uploaded.contains(name) && !inFlight.contains(name)
        }
    }

    /// Arka planda yeni foto taranacak dönem: başlangıç gününden bitişten 7 gün sonrasının sonuna kadar.
    public static func isScanWindow(start: Date, end: Date, now: Date, calendar: Calendar = .current) -> Bool {
        let from = calendar.startOfDay(for: start)
        guard let until = calendar.date(byAdding: .day, value: 8, to: calendar.startOfDay(for: end)) else { return false }
        return now >= from && now < until
    }
}

/// Ortak albüm hazırlama döngüsünün kuralları.
public enum AlbumPreparation {
    /// Döngü durmalı mı: açık durdurma isteği ya da kısa arka plan süresinin (beginBackgroundTask) dolması.
    /// Seyahat bir arka plan görevine (BGProcessingTask / BGContinuedProcessingTask) aitken kısa sürenin dolması
    /// yok sayılır; o görevin kendi süresi geçerlidir.
    public static func shouldStop(stopRequested: Bool, shortBackgroundExpired: Bool, ownedByBackgroundTask: Bool) -> Bool {
        stopRequested || (shortBackgroundExpired && !ownedByBackgroundTask)
    }

    /// iCloud'daki özgün fotoğraf indirilebilir mi: yükleme politikasıyla aynı kural (Wi-Fi bekleyen gezide hücresel
    /// veriyle fotoğraf çekilmez). İzin yoksa yalnızca cihazdaki kopya kullanılır; olmayanlar beklemede kalır.
    public static func allowsNetworkFetch(_ network: UploadNetwork, onWiFi: Bool, hasNetwork: Bool) -> Bool {
        UploadPolicy.canStart(network, onWiFi: onWiFi, hasNetwork: hasNetwork)
    }

    /// Sistem ilerlemesi (BGContinuedProcessingTask) için birim sayıları; toplam bilinmiyorsa belirsiz (0/0).
    public static func progressUnits(done: Int, total: Int) -> (completed: Int64, total: Int64) {
        guard total > 0 else { return (0, 0) }
        return (Int64(min(max(done, 0), total)), Int64(total))
    }
}
