import XCTest
@testable import EkranAsistani

final class ScreenReaderRetryTests: XCTestCase {
    func testRetriesWhenFirstReadIsEmpty() {
        XCTAssertTrue(ScreenReader.shouldRetryFirstRead(justEnabled: true, lines: [], attempt: 0))
    }

    /// Chrome ağacı kurulmadan önce yalnızca pencere başlığını verir.
    func testRetriesWhenOnlyWindowTitleIsRead() {
        XCTAssertTrue(ScreenReader.shouldRetryFirstRead(
            justEnabled: true, lines: ["Q4 Launch Webinar · CANLI"], attempt: 0))
    }

    func testStopsWhenPageContentArrives() {
        XCTAssertFalse(ScreenReader.shouldRetryFirstRead(
            justEnabled: true, lines: ["Q4 Launch Webinar · CANLI", "Soru-Cevap"], attempt: 2))
    }

    func testNoRetryWhenTreeWasAlreadyEnabled() {
        XCTAssertFalse(ScreenReader.shouldRetryFirstRead(justEnabled: false, lines: [], attempt: 0))
    }

    func testStopsAtRetryLimit() {
        XCTAssertFalse(ScreenReader.shouldRetryFirstRead(
            justEnabled: true, lines: [], attempt: ScreenReader.firstReadRetryLimit))
    }
}
