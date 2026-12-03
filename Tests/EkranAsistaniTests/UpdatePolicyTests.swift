import XCTest
@testable import EkranAsistani

final class UpdatePolicyTests: XCTestCase {
    func testVersionComparisonIsNumeric() {
        XCTAssertTrue(UpdatePolicy.isNewer("10", than: "9"))
        XCTAssertTrue(UpdatePolicy.isNewer("2", than: "1"))
        XCTAssertTrue(UpdatePolicy.isNewer("1.2.1", than: "1.2"))
        XCTAssertFalse(UpdatePolicy.isNewer("1", than: "1"))
        XCTAssertFalse(UpdatePolicy.isNewer("1.0", than: "1"))
        XCTAssertFalse(UpdatePolicy.isNewer("3", than: "12"))
    }

    func testFeedURLUsesBuildIDAsPathAndRequiresHTTPS() {
        let url = UpdatePolicy.feedURL(base: "https://updates.example.com/ghostlens/", buildID: "pilot-1")
        XCTAssertEqual(url?.absoluteString, "https://updates.example.com/ghostlens/pilot-1/appcast.xml")
        XCTAssertNil(UpdatePolicy.feedURL(base: "http://updates.example.com", buildID: "pilot-1"))
        XCTAssertNil(UpdatePolicy.feedURL(base: "file:///tmp", buildID: "pilot-1"))
        XCTAssertNil(UpdatePolicy.feedURL(base: "https://u:p@updates.example.com", buildID: "pilot-1"))
        XCTAssertNil(UpdatePolicy.feedURL(base: "https://updates.example.com?x=1", buildID: "pilot-1"))
    }

    func testFeedURLRejectsUnsafeBuildIDs() {
        for id in ["", "dev", "..", ".", "a/b", "a b", "../x", "pilot\u{0}1", "çilek"] {
            XCTAssertNil(UpdatePolicy.feedURL(base: "https://updates.example.com", buildID: id), id)
        }
    }

    func testChannelMustMatchBuildID() {
        XCTAssertTrue(UpdatePolicy.channelAllowed(itemChannel: "pilot-1", buildID: "pilot-1"))
        XCTAssertFalse(UpdatePolicy.channelAllowed(itemChannel: "pilot-2", buildID: "pilot-1"))
        XCTAssertFalse(UpdatePolicy.channelAllowed(itemChannel: nil, buildID: "pilot-1"))
    }

    func testSealWithoutUpdateBaseStillDecodes() throws {
        let old = #"{"url":"https://w","signingKey":"k","buildID":"pilot-1","certHash":"aa"}"#
        let values = try JSONDecoder().decode(SealedValues.self, from: Data(old.utf8))
        XCTAssertNil(values.updateBase)
    }

    func testStandardFeedURLValidation() {
        XCTAssertTrue(UpdatePolicy.isValidFeedURL("https://updates.ghostlens.app/appcast.xml"))
        XCTAssertFalse(UpdatePolicy.isValidFeedURL("http://updates.ghostlens.app/appcast.xml"))
        XCTAssertFalse(UpdatePolicy.isValidFeedURL("https://u:p@updates.ghostlens.app/appcast.xml"))
        XCTAssertFalse(UpdatePolicy.isValidFeedURL("file:///tmp/appcast.xml"))
        XCTAssertFalse(UpdatePolicy.isValidFeedURL(""))
    }

    func testDecisionAcceptsOnlyNewerVersionOnOwnChannel() {
        func d(_ ch: String?, _ v: String, _ cur: String = "2") -> UpdatePolicy.Decision {
            UpdatePolicy.decide(itemChannel: ch, itemVersion: v, currentVersion: cur, buildID: "pilot-1")
        }
        XCTAssertEqual(d("pilot-1", "3"), .accept)
        XCTAssertEqual(d("pilot-1", "10", "9"), .accept)
        // Yanlış/eksik kanal, aynı sürüm ve eski sürüm reddedilir (mevcut kurulum değişmez).
        for bad in [d("pilot-2", "3"), d(nil, "3"), d("pilot-1", "2"), d("pilot-1", "1")] {
            if case .accept = bad { XCTFail("kabul edilmemeliydi") }
        }
    }
}
