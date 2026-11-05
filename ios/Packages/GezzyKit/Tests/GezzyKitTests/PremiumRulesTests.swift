import XCTest
@testable import GezzyKit

final class PremiumRulesTests: XCTestCase {
    func testFreeUserCanCreateTwoTrips() {
        XCTAssertTrue(PremiumRules.canCreateTrip(created: 0, isPremium: false))
        XCTAssertTrue(PremiumRules.canCreateTrip(created: 1, isPremium: false))
        XCTAssertFalse(PremiumRules.canCreateTrip(created: 2, isPremium: false))
        XCTAssertFalse(PremiumRules.canCreateTrip(created: 7, isPremium: false))
    }

    func testPremiumIsUnlimited() {
        XCTAssertTrue(PremiumRules.canCreateTrip(created: 50, isPremium: true))
    }

    func testDeletingDoesNotRefund() {
        // Keychain 2 diyor, cihazda 0 seyahat kaldı: hak geri gelmez.
        XCTAssertEqual(PremiumRules.tripsCreated(stored: 2, owned: 0), 2)
        // İlk geçiş: sayaç yok ama 3 sahipli seyahat var.
        XCTAssertEqual(PremiumRules.tripsCreated(stored: 0, owned: 3), 3)
    }

    func testRemaining() {
        XCTAssertEqual(PremiumRules.remainingFreeTrips(created: 0), 2)
        XCTAssertEqual(PremiumRules.remainingFreeTrips(created: 1), 1)
        XCTAssertEqual(PremiumRules.remainingFreeTrips(created: 5), 0)
    }

    func testProductIDs() {
        XCTAssertEqual(PremiumRules.productIDs, ["gezzy.premium.yearly", "gezzy.premium.monthly", "gezzy.premium.yearly.offer"])
    }

    func testProductListsKeepOfferOutOfPlans() {
        XCTAssertEqual(PremiumRules.planIDs, [PremiumRules.yearlyID, PremiumRules.monthlyID])
        XCTAssertTrue(PremiumRules.productIDs.contains(PremiumRules.offerYearlyID))
        XCTAssertFalse(PremiumRules.planIDs.contains(PremiumRules.offerYearlyID))
    }

    func testSavingsAndDiscountPercent() {
        XCTAssertEqual(PremiumRules.yearlySavingsPercent(yearly: Decimal(string: "599.99")!, monthly: Decimal(string: "79.99")!), 37)
        XCTAssertEqual(PremiumRules.yearlySavingsPercent(yearly: 1200, monthly: 50), 0, "Yıllık daha pahalıysa tasarruf yok")
        XCTAssertEqual(PremiumRules.percentOff(regular: Decimal(string: "599.99")!, discounted: Decimal(string: "359.99")!), 40)
        XCTAssertEqual(PremiumRules.percentOff(regular: 100, discounted: 60), 40)
        XCTAssertEqual(PremiumRules.percentOff(regular: 0, discounted: 0), 0)
    }

    func testFirstTimeOfferLifecycle() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var offer = FirstTimeOffer()
        XCTAssertEqual(offer.phase(now: start), .notStarted)
        XCTAssertTrue(offer.shouldPresentOnDismiss(isPremium: false))
        XCTAssertFalse(offer.shouldPresentOnDismiss(isPremium: true))

        offer.start(now: start)
        XCTAssertEqual(offer.phase(now: start.addingTimeInterval(60)), .active(remaining: FirstTimeOffer.duration - 60))
        XCTAssertTrue(offer.isActive(now: start.addingTimeInterval(23 * 3600)))
        XCTAssertFalse(offer.shouldPresentOnDismiss(isPremium: false), "Teklif yalnızca bir kez sunulur")

        offer.start(now: start.addingTimeInterval(3600))
        XCTAssertEqual(offer.startedAt, start, "Yeniden başlatmak süreyi uzatmaz")
        XCTAssertEqual(offer.expiresAt, start.addingTimeInterval(FirstTimeOffer.duration))
        XCTAssertEqual(offer.phase(now: start.addingTimeInterval(FirstTimeOffer.duration)), .expired)
    }
}
