import CryptoKit
import Foundation

// MARK: - Sözleşme

/// Pilot erişiminin durumu. Arayüz yalnızca bunu okur.
enum AccessState: Equatable {
    /// Sunucu adresi veya imza anahtarı yapılandırılmamış; kritik işlevler kapalı kalır.
    case unconfigured
    /// Kayıtlı token yok; ilk açılış token ekranı gösterilir.
    case needsToken
    /// Doğrulama sürüyor.
    case checking
    /// Geçerli, imzası doğrulanmış erişim belgesi var.
    case authorized(expiresAt: Date)
    /// Sunucu erişimi reddetti ya da çevrimdışıyken geçerli belge yok.
    case denied(message: String)
}

/// Sağlayıcıdan bağımsız erişim sözleşmesi. Pilot Worker bunun ilk gerçeklemesidir;
/// ileride başka bir doğrulama yöntemi aynı sözleşmeyle takılabilir.
@MainActor
protocol AccessAuthorizing: AnyObject {
    var state: AccessState { get }
    /// Eşzamanlı ve ağsız: bellekteki belgenin süresine bakar. Kritik işlevlerin ortak guard'ı bunu kullanır.
    var isAuthorized: Bool { get }
    /// Açılışta kayıtlı token'la çevrimiçi doğrulamayı dener; ağ yoksa süresi dolmamış belgeye düşer.
    func bootstrap() async
    /// Token'ı bu Mac'e bağlar ve doğrular. Başarılıysa token yerel şifreli depoya yazılır.
    func activate(token: String) async
    /// Token ve belgeyi siler (cihaz anahtarı kalır).
    func signOut()
}

/// Açık kaynak derlemelerde token gerektirmeden doğrudan erişim sağlar.
@MainActor
final class OpenAccessAuthorizer: AccessAuthorizing {
    static let shared = OpenAccessAuthorizer()
    var state: AccessState { .authorized(expiresAt: .distantFuture) }
    var isAuthorized: Bool { true }
    func bootstrap() async {}
    func activate(token: String) async {}
    func signOut() {}
}

// MARK: - Ortak guard

/// Alan seçme, soru gönderme, pano yorumlama ve otomatik izleme başlangıcının ortak kapısı.
/// Açık kaynak sürümde varsayılan olarak tokensız (`OpenAccessAuthorizer`) çalışır.
@MainActor
enum AccessGuard {
    static var authorizer: AccessAuthorizing = OpenAccessAuthorizer.shared
    /// Guard reddettiğinde çağrılır; özel erişim modunda doğrulama ekranını açabilir.
    static var onDenied: (() -> Void)?

    /// Açık kaynak derlemelerde varsayılan olarak aktiftir; özel dağıtımlarda bütünlük kontrolü bağlanabilir.
    static var integrityCheck: () -> Bool = { true }

    static func allows(_ action: String) -> Bool {
        guard integrityCheck() else {
            Log.write("paket bütünlüğü doğrulanamadı, \(action) engellendi")
            _ = authorizer.isAuthorized // durumu "doğrulanamadı"ya çekip arayüze yansıtır
            onDenied?()
            return false
        }
        if authorizer.isAuthorized { return true }
        Log.write("erişim yok, \(action) engellendi")
        onDenied?()
        return false
    }
}

// MARK: - Saf mantık (depo ve ağ gerektirmez; testlenir)

enum AccessCrypto {
    /// Ed25519 SPKI DER ön eki (12 bayt); ardından 32 bayt ham anahtar gelir.
    static let spkiPrefix = Data([0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00])

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Hem base64 hem base64url kabul eder; dolgu yoksa ekler.
    static func data(fromBase64: String) -> Data? {
        var s = fromBase64.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s)
    }

    /// Sunucunun imza anahtarı: 32 bayt ham ya da 44 bayt SPKI DER, base64.
    static func signingPublicKey(fromBase64 text: String) -> Curve25519.Signing.PublicKey? {
        guard var bytes = data(fromBase64: text) else { return nil }
        if bytes.count == 44, bytes.prefix(12) == spkiPrefix { bytes = bytes.dropFirst(12) }
        guard bytes.count == 32 else { return nil }
        return try? Curve25519.Signing.PublicKey(rawRepresentation: bytes)
    }

    /// Sunucunun türettiği parmak izi: `ed25519:` + SPKI DER'in SHA-256'sı (hex).
    static func fingerprint(rawPublicKey: Data) -> String {
        let digest = SHA256.hash(data: spkiPrefix + rawPublicKey)
        return "ed25519:" + digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// Worker'ın verdiği erişim belgesi.
struct AccessDocument: Codable, Equatable {
    var sub: String
    var device_fingerprint: String
    var build_id: String?
    var issued_at: String
    var expires_at: String
}

/// Worker `/v1/verify` yanıtının saklanan hâli. Çevrimdışı çalışmak için aynen saklanır, her kullanımda yeniden doğrulanır.
struct SignedAccess: Codable, Equatable {
    var signedPayload: String
    var signature: String
}

enum AccessVerificationError: Error, Equatable {
    case badSignature
    case malformed
    case wrongDevice
    case expired
    case notYetValid
    case wrongBuild
}

enum AccessVerifier {
    /// Gelecekteki `issued_at` için saat sapması payı.
    static let clockSkew: TimeInterval = 5 * 60
    /// Sunucu bile olsa bundan uzun ömürlü belge kabul edilmez.
    static let maxLifetime: TimeInterval = 24 * 3600 + clockSkew

    /// İmzayı, cihaz eşleşmesini ve süreyi denetler; geçerliyse belgeyi döndürür.
    static func verify(
        _ signed: SignedAccess,
        publicKey: Curve25519.Signing.PublicKey,
        deviceFingerprint: String,
        expectedBuildID: String? = nil,
        now: Date = Date()
    ) throws -> AccessDocument {
        guard let payload = AccessCrypto.data(fromBase64: signed.signedPayload),
              let signature = AccessCrypto.data(fromBase64: signed.signature) else {
            throw AccessVerificationError.malformed
        }
        guard publicKey.isValidSignature(signature, for: payload) else {
            throw AccessVerificationError.badSignature
        }
        guard let document = try? JSONDecoder().decode(AccessDocument.self, from: payload),
              let issued = parseDate(document.issued_at),
              let expires = parseDate(document.expires_at) else {
            throw AccessVerificationError.malformed
        }
        guard document.device_fingerprint == deviceFingerprint else { throw AccessVerificationError.wrongDevice }
        if let expectedBuildID, document.build_id != expectedBuildID { throw AccessVerificationError.wrongBuild }
        guard expires.timeIntervalSince(issued) <= maxLifetime else { throw AccessVerificationError.malformed }
        guard issued <= now.addingTimeInterval(clockSkew) else { throw AccessVerificationError.notYetValid }
        guard expires > now else { throw AccessVerificationError.expired }
        return document
    }

    static func parseDate(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        return ISO8601DateFormatter().date(from: text)
    }
}
