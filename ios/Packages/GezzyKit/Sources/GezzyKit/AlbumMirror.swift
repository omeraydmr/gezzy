import Foundation

/// Ortak albüm fotolarını Fotoğraflar'a aktarma kuralları.
public enum AlbumMirror {
    public enum Source: Equatable, Sendable {
        /// Benim fotom ve arşivimde duruyor: kopya oluşturulmaz.
        case existingAsset(localIdentifier: String)
        /// Albüm dosyasından yeni varlık.
        case file(name: String)
    }

    /// Fotoğrafın Fotoğraflar'daki kaynağı. Öncelik: arşivimdeki kendi fotom, sonra Gezzy'nin daha önce bu foto için
    /// oluşturduğu varlık (`createdByPhotoID`), en son albüm dosyası. `assetExists` hâlâ getirilebilen kimlikler için
    /// `true` döner; getirilemeyen eşleme atlanır, böylece silinmiş bir varlık sessizce kaybolmaz, dosyadan yeniden oluşur.
    public static func source(for photo: AlbumPhoto, me: UUID, localIDBySourceKey: [String: String],
                              createdByPhotoID: [UUID: String] = [:],
                              assetExists: (String) -> Bool = { _ in true }) -> Source {
        if photo.ownerID == me, let local = localIDBySourceKey[photo.sourceKey], assetExists(local) {
            return .existingAsset(localIdentifier: local)
        }
        if let made = createdByPhotoID[photo.id], assetExists(made) {
            return .existingAsset(localIdentifier: made)
        }
        return .file(name: photo.fileName)
    }

    /// `source` kararından önce varlığı denetlenecek arşiv kimlikleri (tek seferde getirmek için).
    public static func candidateIdentifiers(for photos: [AlbumPhoto], me: UUID, localIDBySourceKey: [String: String],
                                            createdByPhotoID: [UUID: String]) -> [String] {
        photos.flatMap { photo -> [String] in
            var ids: [String] = []
            if photo.ownerID == me, let local = localIDBySourceKey[photo.sourceKey] { ids.append(local) }
            if let made = createdByPhotoID[photo.id] { ids.append(made) }
            return ids
        }
    }

    /// Henüz aynalanmamış ve dosyası cihaza inmiş görünür fotolar (sıra korunur).
    public static func pending(visible: [AlbumPhoto], mirrored: Set<UUID>, hasFile: (String) -> Bool) -> [AlbumPhoto] {
        visible.filter { !mirrored.contains($0.id) && hasFile($0.fileName) }
    }

    public static func albumTitle(tripName: String) -> String { "Gezzy · \(tripName)" }
}
