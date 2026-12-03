import XCTest
@testable import EkranAsistani

final class OnboardingTests: XCTestCase {
    func testShouldShowOnboardingWhenPermissionOrBrainMissing() {
        XCTAssertTrue(SetupPolicy.shouldShowOnboarding(hasPermission: false, hasBrain: false))
        XCTAssertTrue(SetupPolicy.shouldShowOnboarding(hasPermission: false, hasBrain: true))
        XCTAssertTrue(SetupPolicy.shouldShowOnboarding(hasPermission: true, hasBrain: false))
        XCTAssertFalse(SetupPolicy.shouldShowOnboarding(hasPermission: true, hasBrain: true))
    }

    func testPrimaryStepPrioritizesPermissionThenBrainThenReady() {
        XCTAssertEqual(SetupPolicy.primaryStep(hasPermission: false, hasBrain: false), .permission)
        XCTAssertEqual(SetupPolicy.primaryStep(hasPermission: false, hasBrain: true), .permission)
        XCTAssertEqual(SetupPolicy.primaryStep(hasPermission: true, hasBrain: false), .brain)
        XCTAssertEqual(SetupPolicy.primaryStep(hasPermission: true, hasBrain: true), .ready)
    }

    func testCodexSubscriptionSupportsImagesAndExtractsLastUserImages() {
        XCTAssertTrue(BrainKind.chatGPTSubscription.capabilities.supportsImages)
        XCTAssertTrue(BrainKind.claudeSubscription.capabilities.supportsImages)

        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47])
        let jpegBytes = Data([0xFF, 0xD8, 0xFF, 0xE0])
        let messages: [[String: Any]] = [
            [
                "role": "user",
                "content": [
                    ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpegBytes.base64EncodedString()]],
                    ["type": "text", "text": "eski tur"],
                ],
            ],
            ["role": "assistant", "content": "cevap"],
            [
                "role": "user",
                "content": [
                    ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": pngBytes.base64EncodedString()]],
                ],
            ],
        ]

        let extracted = CodexClient.extractImages(from: messages)
        XCTAssertEqual(extracted, [CodexClient.AttachedImage(fileExtension: "png", data: pngBytes)])

        let prompt = CodexClient.buildPrompt(system: "Yardımcı ol", messages: messages)
        XCTAssertTrue(prompt.contains("Ekli görseli incele"))
    }
}
