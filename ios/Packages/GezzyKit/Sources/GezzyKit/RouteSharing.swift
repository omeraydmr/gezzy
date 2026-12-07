import CryptoKit
import Foundation

/// Rota raporu izni: seçim yapılmamışsa açık sayılır; yalnızca açıkça "Hayır" kapatır.
public enum RouteSharing {
    public static func isEnabled(storedChoice: String?) -> Bool { storedChoice != "no" }

    /// Rapor kimlikleri için sabit ad alanı (UUID v5); değiştirilmemeli.
    private static let reportNamespace = UUID(uuidString: "6F1D2C5E-3B7A-4E58-9C0D-4A2B8E7F1A36")!

    /// Seyahat için belirleyici rapor kimliği (UUID v5): aynı seyahat, hangi cihazdan olursa olsun aynı kimliği alır.
    public static func reportID(for tripID: UUID) -> String {
        var data = Data()
        withUnsafeBytes(of: reportNamespace.uuid) { data.append(contentsOf: $0) }
        data.append(Data(tripID.uuidString.lowercased().utf8))
        var bytes = Array(Insecure.SHA1.hash(data: data).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let uuid = bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        return uuid.uuidString
    }
}

/// Bir seyahatin rota raporu durumu. Eski sürümlerin `skippedPremium` kaydı `pending` olarak okunur
/// (premium artık rapordan muaf değil).
public enum RouteReportState: Codable, Equatable, Sendable {
    case pending(lastAttempt: Date?), sent, rejected, withdrawn

    private enum CodingKeys: String, CodingKey { case pending, sent, rejected, withdrawn, skippedPremium }
    private enum PendingKeys: String, CodingKey { case lastAttempt }
    private enum EmptyKeys: CodingKey {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.pending) {
            let pending = try container.nestedContainer(keyedBy: PendingKeys.self, forKey: .pending)
            self = .pending(lastAttempt: try pending.decodeIfPresent(Date.self, forKey: .lastAttempt))
        } else if container.contains(.sent) {
            self = .sent
        } else if container.contains(.rejected) {
            self = .rejected
        } else if container.contains(.withdrawn) {
            self = .withdrawn
        } else if container.contains(.skippedPremium) {
            self = .pending(lastAttempt: nil)
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bilinmeyen rapor durumu"))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .pending(let lastAttempt):
            var pending = container.nestedContainer(keyedBy: PendingKeys.self, forKey: .pending)
            try pending.encodeIfPresent(lastAttempt, forKey: .lastAttempt)
        case .sent: _ = container.nestedContainer(keyedBy: EmptyKeys.self, forKey: .sent)
        case .rejected: _ = container.nestedContainer(keyedBy: EmptyKeys.self, forKey: .rejected)
        case .withdrawn: _ = container.nestedContainer(keyedBy: EmptyKeys.self, forKey: .withdrawn)
        }
    }
}
