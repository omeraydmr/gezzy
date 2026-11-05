import Foundation

/// İlk açılış anketinin cevapları. Cihazda saklanır; uygulamayı kişiselleştirmek için kullanılır.
public struct TravelPreferences: Codable, Hashable, Sendable {
    public enum Companion: String, Codable, CaseIterable, Sendable {
        case solo, partner, friends, family
    }

    public enum Frequency: String, Codable, CaseIterable, Sendable {
        case once, fewTimes, often
    }

    /// Uygulamada en çok yardım beklenen alanlar; sıra seçim sırasıdır.
    public enum Interest: String, Codable, CaseIterable, Sendable {
        case planning, money, visa, packing, memories
    }

    public var companion: Companion?
    public var frequency: Frequency?
    public var interests: [Interest]

    public init(companion: Companion? = nil, frequency: Frequency? = nil, interests: [Interest] = []) {
        self.companion = companion
        self.frequency = frequency
        self.interests = interests
    }

    /// Seçimi aç/kapa.
    public mutating func toggle(_ interest: Interest) {
        if let index = interests.firstIndex(of: interest) {
            interests.remove(at: index)
        } else {
            interests.append(interest)
        }
    }
}

/// İlk açılıştaki profil ("hesap") adımının doğrulaması.
public enum ProfileDraft {
    /// Boşlukları temizlenmiş ad; geçersizse nil. Varsayılan "Ben" adı kabul edilmez (kullanıcı adını yazmalı).
    public static func validName(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard trimmed.count >= 2, trimmed.count <= 40, trimmed.lowercased(with: Locale(identifier: "tr_TR")) != "ben"
        else { return nil }
        return trimmed
    }
}

/// Anket cevaplarından çıkan seyahat kişiliği; anketin sonundaki özet kartında gösterilir.
public struct TravelPersona: Hashable, Sendable {
    public enum Archetype: String, Sendable {
        /// Yalnız gezen.
        case explorer
        /// Partneriyle gezen.
        case duo
        /// Arkadaş grubuyla gezen.
        case crewCaptain
        /// Ailesiyle gezen.
        case familyLead
        /// Kiminle sorusu boş bırakıldı.
        case wanderer
    }

    public var archetype: Archetype
    public var frequency: TravelPreferences.Frequency?
    public var interests: [TravelPreferences.Interest]
}

extension TravelPreferences {
    public var persona: TravelPersona {
        let archetype: TravelPersona.Archetype = switch companion {
        case .solo: .explorer
        case .partner: .duo
        case .friends: .crewCaptain
        case .family: .familyLead
        case nil: .wanderer
        }
        return TravelPersona(archetype: archetype, frequency: frequency, interests: interests)
    }
}

/// Anketin sayfaları; her soru ayrı bir sayfada sorulur.
public enum SurveyPage: Int, CaseIterable, Sendable {
    case companion, frequency, interests, route, persona

    /// Premium kullanıcıya rota paylaşım sorusu sorulmaz.
    public static func pages(isPremium: Bool) -> [SurveyPage] {
        allCases.filter { !(isPremium && $0 == .route) }
    }

    public func next(isPremium: Bool) -> SurveyPage? {
        let pages = Self.pages(isPremium: isPremium)
        guard let index = pages.firstIndex(of: self), index + 1 < pages.count else { return nil }
        return pages[index + 1]
    }

    public func previous(isPremium: Bool) -> SurveyPage? {
        let pages = Self.pages(isPremium: isPremium)
        guard let index = pages.firstIndex(of: self), index > 0 else { return nil }
        return pages[index - 1]
    }

    /// Tek seçimli sorularda seçim yapılınca kendiliğinden sonraki sayfaya geçilir.
    public var advancesOnSelection: Bool { self == .companion || self == .frequency }
}
