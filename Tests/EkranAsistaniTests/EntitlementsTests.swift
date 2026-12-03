import XCTest
@testable import EkranAsistani

@MainActor
final class EntitlementsTests: XCTestCase {
    private final class StubProProvider: EntitlementProviding {
        var tier: AppTier = .pro
        var activeLicenseSummary: String? = "Pro · test@example.com"
        var unlocked: Set<AppFeature> = [.cloudBrain, .voiceInput]

        func isUnlocked(_ feature: AppFeature) -> Bool {
            feature.isCoreFeature || unlocked.contains(feature)
        }
    }

    override func tearDown() {
        Entitlements.provider = OpenEntitlementProvider.shared
        Entitlements.onUpgradeRequired = nil
        super.tearDown()
    }

    func testOpenProviderUnlocksCoreFeaturesOnly() {
        XCTAssertEqual(Entitlements.tier, .open)
        for feature in AppFeature.allCases {
            XCTAssertEqual(Entitlements.isUnlocked(feature), feature.isCoreFeature, feature.rawValue)
        }
    }

    func testRequireTriggersUpgradeHookForLockedFeature() {
        var requested: AppFeature?
        Entitlements.onUpgradeRequired = { requested = $0 }
        XCTAssertFalse(Entitlements.require(.cloudBrain))
        XCTAssertEqual(requested, .cloudBrain)
    }

    func testCustomProProviderUnlocksPaidFeaturesWithoutBreakingCore() {
        Entitlements.provider = StubProProvider()
        XCTAssertEqual(Entitlements.tier, .pro)
        XCTAssertTrue(Entitlements.isUnlocked(.screenReading))
        XCTAssertTrue(Entitlements.isUnlocked(.cloudBrain))
        XCTAssertTrue(Entitlements.isUnlocked(.voiceInput))
        XCTAssertFalse(Entitlements.isUnlocked(.teamProfiles))
    }
}
