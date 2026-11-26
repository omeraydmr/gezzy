import Foundation

/// Yerel veri dosyasının (trips.json) okunma sonucu. Dosya varken okunamaması (ör. cihaz kilitliyken
/// `.completeFileProtection`) "dosya yok" ile karıştırılmamalı: aksi halde boş depo diske yazılıp veri kaybolur.
public enum StoreLoadState: Equatable, Sendable {
    /// Okundu (ya da çözülemedi ve kenara alındı); depo diske yazabilir.
    case loaded
    /// Dosya hiç yok (ilk açılış); boş depo güvenle yazılabilir.
    case missing
    /// Dosya var ama okunamadı; depo yüklenene kadar diske yazılmaz.
    case unreadable

    public static func classify(readSucceeded: Bool, fileExists: Bool) -> StoreLoadState {
        if readSucceeded { return .loaded }
        return fileExists ? .unreadable : .missing
    }

    /// Bu durumda depo diske yazabilir mi.
    public var allowsWrites: Bool { self != .unreadable }
}
