import XCTest
@testable import EkranAsistani

final class L10nTests: XCTestCase {
    private var previousLanguage: AppLanguage = .tr

    override func setUp() {
        super.setUp()
        previousLanguage = AppSettings.shared.language
    }

    override func tearDown() {
        AppSettings.shared.language = previousLanguage
        super.tearDown()
    }

    func testDefaultLanguageIsTurkishWhenUnset() {
        let defaults = UserDefaults.standard
        let saved = defaults.string(forKey: "appLanguage")
        defaults.removeObject(forKey: "appLanguage")
        defer {
            if let saved {
                defaults.set(saved, forKey: "appLanguage")
            } else {
                defaults.removeObject(forKey: "appLanguage")
            }
        }
        let resolved = AppLanguage(rawValue: defaults.string(forKey: "appLanguage") ?? "") ?? .tr
        XCTAssertEqual(resolved, .tr)
        XCTAssertEqual(AppLanguage.tr.displayName, "Türkçe")
        XCTAssertEqual(AppLanguage.en.displayName, "English")
    }

    func testExplicitLanguageLookupReturnsExpectedStrings() {
        XCTAssertEqual(L10n.t("Ayarlar", "Settings", language: .tr), "Ayarlar")
        XCTAssertEqual(L10n.t("Ayarlar", "Settings", language: .en), "Settings")
    }

    func testSwitchingAppSettingsLanguageUpdatesLocalizedStrings() {
        AppSettings.shared.language = .tr
        XCTAssertEqual(UserDefaults.standard.string(forKey: "appLanguage"), "tr")
        XCTAssertEqual(L10n.t("Geliştiriciye Öneride Bulun", "Suggest to Developer"), "Geliştiriciye Öneride Bulun")
        XCTAssertEqual(SettingsPane.general.title, "Genel")
        XCTAssertEqual(FeedbackCategory.feature.title, "Özellik")
        XCTAssertEqual(CaptureMode.text.title, "Metin + Pano")

        AppSettings.shared.language = .en
        XCTAssertEqual(UserDefaults.standard.string(forKey: "appLanguage"), "en")
        XCTAssertEqual(L10n.t("Geliştiriciye Öneride Bulun", "Suggest to Developer"), "Suggest to Developer")
        XCTAssertEqual(SettingsPane.general.title, "General")
        XCTAssertEqual(FeedbackCategory.feature.title, "Feature")
        XCTAssertEqual(CaptureMode.text.title, "Text + Clipboard")
    }
}
