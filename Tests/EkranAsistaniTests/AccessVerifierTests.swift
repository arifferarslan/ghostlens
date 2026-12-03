import CryptoKit
import XCTest
@testable import EkranAsistani

final class AccessVerifierTests: XCTestCase {
    private let server = Curve25519.Signing.PrivateKey()
    private let device = Curve25519.Signing.PrivateKey()
    private var fingerprint: String { AccessCrypto.fingerprint(rawPublicKey: device.publicKey.rawRepresentation) }
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func iso(_ offset: TimeInterval) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: now.addingTimeInterval(offset))
    }

    private func signed(
        fingerprint: String? = nil, issued: TimeInterval = -60, expires: TimeInterval = 3600,
        signer: Curve25519.Signing.PrivateKey? = nil
    ) throws -> SignedAccess {
        let doc = AccessDocument(
            sub: "tok_1", device_fingerprint: fingerprint ?? self.fingerprint, build_id: "pilot-1",
            issued_at: iso(issued), expires_at: iso(expires))
        let payload = try JSONEncoder().encode(doc)
        let sig = try (signer ?? server).signature(for: payload)
        return SignedAccess(signedPayload: AccessCrypto.base64URL(payload), signature: AccessCrypto.base64URL(sig))
    }

    private func verify(_ s: SignedAccess) throws -> AccessDocument {
        try AccessVerifier.verify(s, publicKey: server.publicKey, deviceFingerprint: fingerprint, now: now)
    }

    func testValidDocument() throws {
        XCTAssertEqual(try verify(signed()).sub, "tok_1")
    }

    func testWrongSignerRejected() throws {
        let other = Curve25519.Signing.PrivateKey()
        XCTAssertThrowsError(try verify(signed(signer: other))) {
            XCTAssertEqual($0 as? AccessVerificationError, .badSignature)
        }
    }

    func testTamperedPayloadRejected() throws {
        var s = try signed()
        let other = try signed(expires: 80_000)
        s.signedPayload = other.signedPayload
        XCTAssertThrowsError(try verify(s)) { XCTAssertEqual($0 as? AccessVerificationError, .badSignature) }
    }

    func testOtherDeviceRejected() throws {
        let s = try signed(fingerprint: "ed25519:" + String(repeating: "0", count: 64))
        XCTAssertThrowsError(try verify(s)) { XCTAssertEqual($0 as? AccessVerificationError, .wrongDevice) }
    }

    func testExpiredRejected() throws {
        XCTAssertThrowsError(try verify(signed(issued: -7200, expires: -1))) {
            XCTAssertEqual($0 as? AccessVerificationError, .expired)
        }
    }

    func testLifetimeOverOneDayRejected() throws {
        XCTAssertThrowsError(try verify(signed(issued: -60, expires: 2 * 86_400))) {
            XCTAssertEqual($0 as? AccessVerificationError, .malformed)
        }
    }

    func testFutureIssuedRejected() throws {
        XCTAssertThrowsError(try verify(signed(issued: 3600, expires: 7200))) {
            XCTAssertEqual($0 as? AccessVerificationError, .notYetValid)
        }
    }

    func testSigningKeyParsingAcceptsRawAndSPKI() {
        let raw = server.publicKey.rawRepresentation
        XCTAssertNotNil(AccessCrypto.signingPublicKey(fromBase64: raw.base64EncodedString()))
        XCTAssertNotNil(AccessCrypto.signingPublicKey(fromBase64: (AccessCrypto.spkiPrefix + raw).base64EncodedString()))
        XCTAssertNil(AccessCrypto.signingPublicKey(fromBase64: "AAAA"))
    }

    func testFingerprintFormat() {
        XCTAssertTrue(fingerprint.hasPrefix("ed25519:"))
        XCTAssertEqual(fingerprint.count, 8 + 64)
    }
}
