import Foundation
import Observation

/// Gezi bazında "Fotoğraflar'da albüm" tercihi, oluşturulan albümün kimliği ve aynalanan fotolar. Yalnızca bu cihazda.
@MainActor @Observable
final class AlbumMirrorPrefs {
    static let shared = AlbumMirrorPrefs()

    private struct Entry: Codable {
        var enabled = false
        var albumID: String?
        var mirrored: [UUID] = []
    }

    private static let key = "gezzy.albumMirror.v1"
    private var entries: [UUID: Entry]

    private init() {
        entries = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([UUID: Entry].self, from: $0) } ?? [:]
    }

    var enabledTrips: [UUID] { entries.filter(\.value.enabled).map(\.key) }
    func isEnabled(_ trip: UUID) -> Bool { entries[trip]?.enabled ?? false }
    func albumID(_ trip: UUID) -> String? { entries[trip]?.albumID }
    func mirrored(_ trip: UUID) -> Set<UUID> { Set(entries[trip]?.mirrored ?? []) }

    func setEnabled(_ on: Bool, trip: UUID) { mutate(trip) { $0.enabled = on } }
    func setAlbumID(_ id: String?, trip: UUID) { mutate(trip) { $0.albumID = id } }
    func markMirrored(_ ids: [UUID], trip: UUID) { mutate(trip) { $0.mirrored.append(contentsOf: ids) } }
    func remove(trip: UUID) {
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
}
