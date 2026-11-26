import Foundation

/// Ortak albüm fotolarını Fotoğraflar'a aktarma kuralları.
public enum AlbumMirror {
    public enum Source: Equatable, Sendable {
        /// Benim fotom ve arşivimde duruyor: kopya oluşturulmaz.
        case existingAsset(localIdentifier: String)
        /// Albüm dosyasından yeni varlık.
        case file(name: String)
    }

    public static func source(for photo: AlbumPhoto, me: UUID, localIDBySourceKey: [String: String]) -> Source {
        if photo.ownerID == me, let local = localIDBySourceKey[photo.sourceKey] {
            return .existingAsset(localIdentifier: local)
        }
        return .file(name: photo.fileName)
    }

    /// Henüz aynalanmamış ve dosyası cihaza inmiş görünür fotolar (sıra korunur).
    public static func pending(visible: [AlbumPhoto], mirrored: Set<UUID>, hasFile: (String) -> Bool) -> [AlbumPhoto] {
        visible.filter { !mirrored.contains($0.id) && hasFile($0.fileName) }
    }

    public static func albumTitle(tripName: String) -> String { "Gezzy · \(tripName)" }
}
