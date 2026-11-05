import XCTest
@testable import GezzyKit

final class OnboardingTests: XCTestCase {
    func testToggleInterests() {
        var preferences = TravelPreferences()
        preferences.toggle(.visa)
        preferences.toggle(.money)
        XCTAssertEqual(preferences.interests, [.visa, .money])
        preferences.toggle(.visa)
        XCTAssertEqual(preferences.interests, [.money])
    }

    func testPreferencesRoundTrip() throws {
        let preferences = TravelPreferences(companion: .family, frequency: .often, interests: [.packing, .memories])
        let decoded = try JSONDecoder().decode(TravelPreferences.self, from: JSONEncoder().encode(preferences))
        XCTAssertEqual(decoded, preferences)
    }

    func testProfileNameValidation() {
        XCTAssertEqual(ProfileDraft.validName("  Ömer   Aydemir "), "Ömer Aydemir")
        XCTAssertNil(ProfileDraft.validName(" "))
        XCTAssertNil(ProfileDraft.validName("A"))
        XCTAssertNil(ProfileDraft.validName("Ben"))
        XCTAssertNil(ProfileDraft.validName(String(repeating: "x", count: 41)))
    }

    func testPersonaFollowsAnswers() {
        XCTAssertEqual(TravelPreferences().persona, TravelPersona(archetype: .wanderer, frequency: nil, interests: []))
        XCTAssertEqual(TravelPreferences(companion: .solo).persona.archetype, .explorer)
        XCTAssertEqual(TravelPreferences(companion: .partner).persona.archetype, .duo)
        XCTAssertEqual(TravelPreferences(companion: .friends).persona.archetype, .crewCaptain)
        let family = TravelPreferences(companion: .family, frequency: .often, interests: [.money, .visa])
        XCTAssertEqual(family.persona, TravelPersona(archetype: .familyLead, frequency: .often, interests: [.money, .visa]))
    }

    func testSurveyPageOrder() {
        XCTAssertEqual(SurveyPage.pages(isPremium: false), [.companion, .frequency, .interests, .route, .persona])
        XCTAssertEqual(SurveyPage.pages(isPremium: true), [.companion, .frequency, .interests, .persona])
        XCTAssertEqual(SurveyPage.interests.next(isPremium: false), .route)
        XCTAssertEqual(SurveyPage.interests.next(isPremium: true), .persona)
        XCTAssertEqual(SurveyPage.persona.previous(isPremium: true), .interests)
        XCTAssertNil(SurveyPage.persona.next(isPremium: false))
        XCTAssertNil(SurveyPage.companion.previous(isPremium: false))
        XCTAssertTrue(SurveyPage.companion.advancesOnSelection)
        XCTAssertFalse(SurveyPage.interests.advancesOnSelection)
    }
}
