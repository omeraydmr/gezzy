import Foundation
import Observation

/// Gezi bazında "Fotoğraflar'da albüm" tercihi, oluşturulan albümün kimliği, aynalanan fotolar ve Gezzy'nin
/// Fotoğraflar'da oluşturduğu varlıkların kimlikleri. Yalnızca bu cihazda.
@MainActor @Observable
final class AlbumMirrorPrefs {
    static let shared = AlbumMirrorPrefs()

    /// Aynanın neden durduğu; kartta kalıcı uyarı olarak gösterilir (kaydedilmez).
    enum Issue: Equatable { case denied, limitedAccess }

    private struct Entry: Codable {
        var enabled = false
        var albumID: String?
        var mirrored: [UUID] = []
    }

    private static let key = "gezzy.albumMirror.v1"
    /// Gezi → (ortak albüm fotosu → Gezzy'nin oluşturduğu varlığın `localIdentifier`'ı). Albüm yeniden oluşturulsa da
    /// silinmez; aynı foto için ikinci kopya yaratılmasını önler.
    private static let createdKey = "gezzy.albumMirror.created.v1"
    private var entries: [UUID: Entry]
    private var created: [UUID: [UUID: String]]
    private(set) var issues: [UUID: Issue] = [:]

    private init() {
        entries = Self.load([UUID: Entry].self, key: Self.key) ?? [:]
        created = Self.load([UUID: [UUID: String]].self, key: Self.createdKey) ?? [:]
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            // Sonraki kayıt üzerine yazmadan önce ham veriyi yedekle.
            print("AlbumMirrorPrefs: \(key) okunamadı (\(error)); \(key).corrupt altına yedeklendi")
            UserDefaults.standard.set(data, forKey: key + ".corrupt")
            return nil
        }
    }

    var enabledTrips: [UUID] { entries.filter(\.value.enabled).map(\.key) }
    func isEnabled(_ trip: UUID) -> Bool { entries[trip]?.enabled ?? false }
    func albumID(_ trip: UUID) -> String? { entries[trip]?.albumID }
    func mirrored(_ trip: UUID) -> Set<UUID> { Set(entries[trip]?.mirrored ?? []) }
    func createdAssets(_ trip: UUID) -> [UUID: String] { created[trip] ?? [:] }
    func issue(_ trip: UUID) -> Issue? { issues[trip] }

    func setEnabled(_ on: Bool, trip: UUID) { mutate(trip) { $0.enabled = on } }
    func setAlbumID(_ id: String?, trip: UUID) { mutate(trip) { $0.albumID = id } }
    /// Yalnızca var olan kayda yazar; silinmiş bir seyahatin kaydı yeniden oluşmaz.
    func markMirrored(_ ids: [UUID], trip: UUID) {
        guard !ids.isEmpty, entries[trip] != nil else { return }
        mutate(trip) { $0.mirrored.append(contentsOf: ids) }
    }

    /// Yeni gezi albümü: aynalama kaydı sıfırlanır, oluşturulan varlıklar korunur (yeniden kullanılırlar).
    func resetMirror(trip: UUID, albumID: String) {
        mutate(trip) {
            $0.albumID = albumID
            $0.mirrored = []
        }
    }

    func recordCreated(_ assets: [UUID: String], trip: UUID) {
        guard !assets.isEmpty else { return }
        created[trip, default: [:]].merge(assets) { _, new in new }
        saveCreated()
    }

    func setIssue(_ issue: Issue?, trip: UUID) { issues[trip] = issue }

    /// Seyahat silinince: tüm kayıtlar gider (Fotoğraflar'daki varlıklara dokunulmaz).
    func remove(trip: UUID) {
        issues[trip] = nil
        if created.removeValue(forKey: trip) != nil { saveCreated() }
        guard entries.removeValue(forKey: trip) != nil else { return }
        save()
    }

    private func mutate(_ trip: UUID, _ change: (inout Entry) -> Void) {
        var entry = entries[trip] ?? Entry()
        change(&entry)
        entries[trip] = entry
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    private func saveCreated() {
        if let data = try? JSONEncoder().encode(created) { UserDefaults.standard.set(data, forKey: Self.createdKey) }
    }
}
