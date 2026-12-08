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

    func testFeedbackServiceRequestBodyMatchesWireSchema() throws {
        let data = try FeedbackService.requestBody(for: samplePayload(includeDiagnostics: true))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["category"] as? String, "ux")
        XCTAssertEqual(json["area_tags"] as? [String], ["meeting-flow", "shortcuts"])
        XCTAssertEqual(json["title"] as? String, "Tek tuşla toplantı şablonu")
        let diag = try XCTUnwrap(json["diagnostics"] as? [String: String])
        XCTAssertEqual(diag["app_version"], "0.1.0 (1)")
        XCTAssertEqual(diag["capture_mode"], "text")

        let noDiagData = try FeedbackService.requestBody(for: samplePayload(includeDiagnostics: false))
        let noDiagJson = try XCTUnwrap(JSONSerialization.jsonObject(with: noDiagData) as? [String: Any])
        XCTAssertNil(noDiagJson["diagnostics"])
    }

    func testFeedbackServiceEndpointResolution() {
        let base = URL(string: "https://pilot.ghostlens.app")!
        XCTAssertEqual(
            FeedbackService.endpointURL(env: [:], info: [:], pilotBaseURL: base)?.absoluteString,
            "https://pilot.ghostlens.app/v1/feedback"
        )
        let explicit = URL(string: "http://127.0.0.1:8787/v1/feedback")!
        XCTAssertEqual(
            FeedbackService.endpointURL(env: [:], info: [:], pilotBaseURL: explicit)?.absoluteString,
            "http://127.0.0.1:8787/v1/feedback"
        )
        let insecure = URL(string: "http://example.com")!
        XCTAssertNil(FeedbackService.endpointURL(env: [:], info: [:], pilotBaseURL: insecure))
    }

    /// Herkese açık sürüm mühürsüzdür; pilot adresi yokken öneri yine sunucuya gitmeli.
    func testFeedbackServiceFallsBackToPublicServer() {
        XCTAssertEqual(
            FeedbackService.endpointURL(env: [:], info: [:], pilotBaseURL: nil,
                                        fallbackBaseURL: FeedbackService.publicServerURL)?.absoluteString,
            "https://ghostlens-pilot.ghostlens-pilot-worker.workers.dev/v1/feedback"
        )
        let pilot = URL(string: "https://pilot.ghostlens.app")!
        XCTAssertEqual(
            FeedbackService.endpointURL(env: [:], info: [:], pilotBaseURL: pilot,
                                        fallbackBaseURL: FeedbackService.publicServerURL)?.absoluteString,
            "https://pilot.ghostlens.app/v1/feedback"
        )
    }
}
