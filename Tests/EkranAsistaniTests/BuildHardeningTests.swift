import CryptoKit
import XCTest
@testable import EkranAsistani

final class BuildSealTests: XCTestCase {
    private let values = SealedValues(
        url: "https://pilot.example.workers.dev", signingKey: "AAAA", buildID: "pilot-1",
        certHash: String(repeating: "ab", count: 20))

    func testSealRoundTrip() {
        let mask = (0..<32).map { _ in UInt8.random(in: 1...255) }
        let blob = BuildSeal.seal(values, mask: mask)
        XCTAssertEqual(BuildSeal.unseal(blob: blob, mask: mask), values)
    }

    func testBlobDoesNotContainReadableConstants() {
        let mask = (0..<32).map { _ in UInt8.random(in: 1...255) }
        let blob = Data(BuildSeal.seal(values, mask: mask))
        XCTAssertNil(blob.range(of: Data("pilot-1".utf8)))
        XCTAssertNil(blob.range(of: Data("workers.dev".utf8)))
    }

    func testWrongMaskDoesNotUnseal() {
        let mask = (0..<32).map { _ in UInt8.random(in: 1...255) }
        let blob = BuildSeal.seal(values, mask: mask)
        XCTAssertNil(BuildSeal.unseal(blob: blob, mask: mask.map { $0 ^ 0x5a }))
    }

    func testEmptySealIsUnconfigured() {
        XCTAssertNil(BuildSeal.unseal(blob: [], mask: []))
    }
}

final class RuntimeIntegrityTests: XCTestCase {
    func testRequirementPinsIdentifierAndLeafCertificate() {
        let hash = String(repeating: "AB", count: 20)
        XCTAssertEqual(
            RuntimeIntegrity.requirement(certHash: hash),
            "identifier \"com.arifferarslan.ekranasistani\" and certificate leaf = H\"\(hash.lowercased())\"")
    }

    func testMalformedCertHashIsRejectedBeforeBuildingRequirement() {
        XCTAssertFalse(RuntimeIntegrity.isValidCertHash(""))
        XCTAssertFalse(RuntimeIntegrity.isValidCertHash("zz" + String(repeating: "a", count: 38)))
        XCTAssertFalse(RuntimeIntegrity.isValidCertHash(String(repeating: "a", count: 40) + "\" or true"))
        XCTAssertTrue(RuntimeIntegrity.isValidCertHash(String(repeating: "0f", count: 20)))
        XCTAssertFalse(RuntimeIntegrity.verifyRunningApp(certHash: "bozuk"))
    }

    /// Test sürecinin kendisi bu sertifikayla imzalı değildir; doğrulama başarısız olmalı.
    func testForeignCertificateHashFailsForRunningProcess() {
        XCTAssertFalse(RuntimeIntegrity.verifyRunningApp(certHash: String(repeating: "00", count: 20)))
    }
}

@MainActor
final class IntegrityGuardTests: XCTestCase {
    private final class FakeAuthorizer: AccessAuthorizing {
        var state: AccessState = .authorized(expiresAt: Date().addingTimeInterval(3600))
        var isAuthorized = true
        func bootstrap() async {}
        func activate(token: String) async {}
        func signOut() {}
    }

    private var savedAuthorizer: AccessAuthorizing!
    private var savedCheck: (() -> Bool)!

    override func setUp() {
        savedAuthorizer = AccessGuard.authorizer
        savedCheck = AccessGuard.integrityCheck
    }

    override func tearDown() {
        AccessGuard.authorizer = savedAuthorizer
        AccessGuard.integrityCheck = savedCheck
        AccessGuard.onDenied = nil
    }

    /// Erişim belgesi geçerli olsa bile bütünlük bozuksa her kritik işlem durmalı.
    func testBrokenIntegrityBlocksEveryCriticalAction() {
        AccessGuard.authorizer = FakeAuthorizer()
        AccessGuard.integrityCheck = { false }
        var denied = 0
        AccessGuard.onDenied = { denied += 1 }
        for action in ["alan seçimi", "soru", "hızlı soru", "pano yorumu", "izleme başlangıcı", "otomatik izleme"] {
            XCTAssertFalse(AccessGuard.allows(action), action)
        }
        XCTAssertEqual(denied, 6)
    }

    func testIntactBuildWithValidDocumentIsAllowed() {
        AccessGuard.authorizer = FakeAuthorizer()
        AccessGuard.integrityCheck = { true }
        XCTAssertTrue(AccessGuard.allows("soru"))
    }

    func testIntactBuildWithoutDocumentIsBlocked() {
        let fake = FakeAuthorizer()
        fake.isAuthorized = false
        AccessGuard.authorizer = fake
        AccessGuard.integrityCheck = { true }
        XCTAssertFalse(AccessGuard.allows("soru"))
    }
}

final class WrongBuildDocumentTests: XCTestCase {
    private let server = Curve25519.Signing.PrivateKey()
    private let device = Curve25519.Signing.PrivateKey()

    private func signed(buildID: String?) throws -> SignedAccess {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let doc = AccessDocument(
            sub: "tok_1",
            device_fingerprint: AccessCrypto.fingerprint(rawPublicKey: device.publicKey.rawRepresentation),
            build_id: buildID, issued_at: f.string(from: Date().addingTimeInterval(-10)),
            expires_at: f.string(from: Date().addingTimeInterval(3600)))
        let payload = try JSONEncoder().encode(doc)
        return SignedAccess(
            signedPayload: AccessCrypto.base64URL(payload),
            signature: AccessCrypto.base64URL(try server.signature(for: payload)))
    }

    private func verify(_ signed: SignedAccess, expected: String) throws -> AccessDocument {
        try AccessVerifier.verify(
            signed, publicKey: server.publicKey,
            deviceFingerprint: AccessCrypto.fingerprint(rawPublicKey: device.publicKey.rawRepresentation),
            expectedBuildID: expected)
    }

    func testDocumentForAnotherBuildIsRejected() throws {
        XCTAssertThrowsError(try verify(signed(buildID: "pilot-2"), expected: "pilot-1")) {
            XCTAssertEqual($0 as? AccessVerificationError, .wrongBuild)
        }
    }

    func testDocumentWithoutBuildIDIsRejected() throws {
        XCTAssertThrowsError(try verify(signed(buildID: nil), expected: "pilot-1")) {
            XCTAssertEqual($0 as? AccessVerificationError, .wrongBuild)
        }
    }

    func testMatchingBuildIsAccepted() throws {
        XCTAssertEqual(try verify(signed(buildID: "pilot-1"), expected: "pilot-1").build_id, "pilot-1")
    }
}
