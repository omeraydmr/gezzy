import Foundation
import Security
import GezzyKit

/// İlk sefere özel teklifin başlangıç zamanı. iCloud Anahtar Zinciri'nde tutulur: uygulama silinip
/// yeniden kurulsa da teklif ikinci kez başlamaz.
enum FirstOfferClock {
    private static let service = "gezzy"
    private static let account = "firstOfferStartedAt"

    static func load() -> FirstTimeOffer {
        #if DEBUG
        // Simülatörde teklifi yeniden denemek için: -resetFirstOffer
        if ProcessInfo.processInfo.arguments.contains("-resetFirstOffer") {
            SecItemDelete(baseQuery as CFDictionary)
            return FirstTimeOffer()
        }
        #endif
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let text = String(data: data, encoding: .utf8),
              let seconds = TimeInterval(text) else { return FirstTimeOffer() }
        return FirstTimeOffer(startedAt: Date(timeIntervalSince1970: seconds))
    }

    static func save(_ offer: FirstTimeOffer) {
        guard let startedAt = offer.startedAt else { return }
        let data = Data(String(startedAt.timeIntervalSince1970).utf8)
        let status = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanTrue as Any,
        ]
    }
}
