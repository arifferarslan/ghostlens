import XCTest
@testable import EkranAsistani

final class FeedbackComposerTests: XCTestCase {
    private func samplePayload(includeDiagnostics: Bool = true) -> FeedbackComposer.Payload {
        FeedbackComposer.Payload(
            category: .ux,
            areaTags: [.meetingFlow, .shortcuts],
            title: "Tek tuşla toplantı şablonu",
            details: "Toplantıya girerken kalıcı talimatı tek tıkla seçebilmek harika olurdu.",
            includeDiagnostics: includeDiagnostics,
            appVersion: "0.1.0 (1)",
            macOSVersion: "Version 15.2",
            brainName: "Claude (Abonelik)",
            captureMode: "text"
        )
    }

    func testLabelsAlwaysIncludeCommunityPoolAndCategory() {
        let labels = FeedbackComposer.labels(for: samplePayload())
        XCTAssertEqual(labels, ["community-feedback", "ai-triage-ready", "ux", "meeting-flow", "shortcuts"])
    }

    func testIssueURLContainsEncodedLabelsTitleAndBody() throws {
        let url = try XCTUnwrap(FeedbackComposer.issueURL(for: samplePayload()))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "github.com")
        XCTAssertEqual(components.path, "/arifferarslan/ghostlens/issues/new")

        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["labels"], "community-feedback,ai-triage-ready,ux,meeting-flow,shortcuts")
        XCTAssertEqual(items["title"], "[UX] Tek tuşla toplantı şablonu")
        XCTAssertTrue(items["body"]?.contains("ghostlens-feedback-v1") == true)
        XCTAssertTrue(items["body"]?.contains("Claude (Abonelik)") == true)
    }

    func testDiagnosticsOmittedWhenDisabled() {
        let body = FeedbackComposer.formattedBody(for: samplePayload(includeDiagnostics: false))
        XCTAssertFalse(body.contains("Anonim Teknik Ortam"))
        XCTAssertFalse(body.contains("Claude (Abonelik)"))
    }
}
