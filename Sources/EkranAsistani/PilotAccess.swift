import CryptoKit
import Foundation
import Security

/// Pilot Worker'ına bağlı `AccessAuthorizing` gerçeklemesi.
///
/// Akış: token → `/v1/enroll` (cihaz açık anahtarını bağlar) → `/v1/challenge` (nonce) →
/// cihaz nonce'u imzalar → `/v1/verify` (imzalı, en fazla 24 saatlik belge).
/// AI istekleri Worker'dan geçmez; bu sınıf yalnızca erişim kapısıdır.
/// Token, cihaz anahtarı ve belge deposu. Üretimde Mac'e bağlı şifreli dosya (bkz. DeviceBoundStore.swift); testlerde bellek.
protocol AccessSecretStore {
    func load(account: String) -> String?
    func save(_ value: String, account: String)
    /// Yazılabildiyse `true`.
    func saveDeviceOnly(_ value: String, account: String) -> Bool
}

struct KeychainSecretStore: AccessSecretStore {
    func load(account: String) -> String? { Keychain.load(account: account) }
    func save(_ value: String, account: String) { Keychain.save(value, account: account) }
    func saveDeviceOnly(_ value: String, account: String) -> Bool { Keychain.saveDeviceOnly(value, account: account) }
}

@MainActor
final class PilotAccessService: ObservableObject, AccessAuthorizing {
    static let shared = PilotAccessService()

    @Published private(set) var state: AccessState = .checking

    struct Config {
        var baseURL: URL
        var signingKey: Curve25519.Signing.PublicKey
        var buildID: String

        /// Release: yalnız derlemeye mühürlenen değerler. Ortam değişkeni ve Info.plist okunmaz;
        /// aksi hâlde sahte bir sunucu ve kendi anahtarıyla erişim belgesi üretilebilirdi.
        /// Debug: ortam değişkenleri ve Info.plist (geliştirme kolaylığı).
        static func load() -> Config? {
            #if DEBUG
            let env = ProcessInfo.processInfo.environment
            let info = Bundle.main.infoDictionary ?? [:]
            let url = env["GHOSTLENS_PILOT_URL"] ?? info["GhostlensPilotURL"] as? String ?? ""
            let key = env["GHOSTLENS_PILOT_SIGNING_KEY"] ?? info["GhostlensPilotSigningKey"] as? String ?? ""
            let build = info["GhostlensBuildID"] as? String ?? "dev"
            return make(url: url, signingKey: key, buildID: build)
            #else
            guard let sealed = BuildSeal.values() else { return nil }
            return make(url: sealed.url, signingKey: sealed.signingKey, buildID: sealed.buildID)
            #endif
        }

        static func make(url: String, signingKey key: String, buildID: String) -> Config? {
            guard let baseURL = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
                  baseURL.scheme == "https" || baseURL.host == "127.0.0.1" || baseURL.host == "localhost",
                  let signingKey = AccessCrypto.signingPublicKey(fromBase64: key) else { return nil }
            return Config(baseURL: baseURL, signingKey: signingKey, buildID: buildID)
        }
    }

    private static let tokenAccount = "pilot-token"
    private static let deviceKeyAccount = "pilot-device-key"
    private static let documentAccount = "pilot-access-document"

    private let config: Config?
    private let session: URLSession
    private let store: AccessSecretStore
    /// Ağ hatasında belge hâlâ geçerliyken yeniden denemeden önce beklenecek süre.
    private let retryDelay: TimeInterval
    private let integrity: () -> Bool
    private var document: AccessDocument?
    private var recheck: Task<Void, Never>?

    init(config: Config? = Config.load(), session: URLSession = .shared,
         store: AccessSecretStore = MigratingSecretStore.production(), retryDelay: TimeInterval = 60,
         integrity: @escaping () -> Bool = { RuntimeIntegrity.currentProcessIsIntact() }) {
        self.integrity = integrity
        self.config = config
        self.session = session
        self.store = store
        self.retryDelay = retryDelay
        if config == nil { state = .unconfigured }
    }

    private var holdsValidAuthorization: Bool {
        if case .authorized(let expiresAt) = state { return expiresAt > Date() }
        return false
    }

    var isAuthorized: Bool {
        guard case .authorized(let expiresAt) = state else { return false }
        guard integrity() else {
            document = nil
            state = .denied(message: AccessError.tampered.message)
            return false
        }
        if expiresAt > Date() { return true }
        // Belge süresi bitti: kapıyı kapat, çevrimiçi doğrulamayı zorla.
        document = nil
        state = .denied(message: "Erişim süren doldu. İnternete bağlanıp tekrar dene.")
        Task { await bootstrap() }
        return false
    }

    /// Yapılandırılmış sunucu taban adresi (ör. `/v1/feedback` ucu için).
    var apiBaseURL: URL? { config?.baseURL }

    /// Geçerli ve süresi dolmamış imzalı erişim belgesini base64 JSON olarak döndürür.
    /// Pilot erişimi kapalıysa veya geçerli belge yoksa `nil`.
    func currentSignedAccessHeader() -> String? {
        guard let config,
              let text = store.load(account: Self.documentAccount),
              !text.isEmpty,
              let data = Data(base64Encoded: text),
              let signed = try? JSONDecoder().decode(SignedAccess.self, from: data),
              let raw = deviceKey(createIfMissing: false)?.publicKey.rawRepresentation,
              (try? AccessVerifier.verify(
                  signed, publicKey: config.signingKey,
                  deviceFingerprint: AccessCrypto.fingerprint(rawPublicKey: raw),
                  expectedBuildID: config.buildID
              )) != nil else {
            return nil
        }
        return text
    }

    // MARK: - Açılış

    func bootstrap() async {
        guard let config else { state = .unconfigured; return }
        guard integrity() else { state = .denied(message: AccessError.tampered.message); return }
        guard let token = store.load(account: Self.tokenAccount), !token.isEmpty else {
            state = .needsToken
            return
        }
        // Yenileme sırasında süresi dolmamış yetkiyi koru; yalnızca yetki yokken "kontrol ediliyor" göster.
        if !holdsValidAuthorization { state = .checking }
        do {
            try await authenticate(token: token, config: config)
        } catch let error as AccessError where error.isOffline {
            if holdsValidAuthorization {
                // Mevcut belge geçerli: kapıyı kapatma ama yenileme zincirini de bitirme.
                // Ağ geri geldiğinde belge yenilensin diye kısa süre sonra tekrar dene.
                scheduleRecheck(after: retryDelay)
                return
            }
            // Worker'a ulaşılamıyor: yalnızca süresi dolmamış, imzası geçerli belgeyle çalış.
            if let cached = cachedDocument(config: config) {
                accept(cached)
            } else {
                state = .denied(message: "Sunucuya ulaşılamadı ve geçerli bir erişim belgen yok. İnternete bağlanıp tekrar dene.")
            }
        } catch let error as AccessError {
            rejected(error)
        } catch {
            state = .denied(message: "Erişim doğrulanamadı.")
        }
    }

    func activate(token raw: String) async {
        guard let config else { state = .unconfigured; return }
        guard integrity() else { state = .denied(message: AccessError.tampered.message); return }
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        state = .checking
        do {
            try await authenticate(token: token, config: config)
            store.save(token, account: Self.tokenAccount)
        } catch let error as AccessError {
            // Başarısız ilk denemede eski token'a dokunma; yalnızca durumu göster.
            state = .denied(message: error.message)
        } catch {
            state = .denied(message: "Erişim doğrulanamadı.")
        }
    }

    func signOut() {
        store.save("", account: Self.tokenAccount)
        store.save("", account: Self.documentAccount)
        document = nil
        recheck?.cancel()
        state = config == nil ? .unconfigured : .needsToken
    }

    // MARK: - Doğrulama

    private func authenticate(token: String, config: Config) async throws {
        guard let key = deviceKey(createIfMissing: true) else { throw AccessError.keyStorage }
        let rawPublic = key.publicKey.rawRepresentation
        let pub = AccessCrypto.base64URL(rawPublic)

        _ = try await post(config, "/v1/enroll", ["token": token, "device_pubkey": pub])
        let challenge = try await post(config, "/v1/challenge", ["token": token, "device_pubkey": pub])
        guard let nonce = challenge["nonce"] as? String else { throw AccessError.invalidResponse }
        let signature = try key.signature(for: Data(nonce.utf8))
        let reply = try await post(config, "/v1/verify", [
            "nonce": nonce,
            "signature": AccessCrypto.base64URL(signature),
            "build_id": config.buildID,
        ])
        guard let payload = reply["signed_payload"] as? String, let sig = reply["signature"] as? String else {
            throw AccessError.invalidResponse
        }
        let signed = SignedAccess(signedPayload: payload, signature: sig)
        let verified: AccessDocument
        do {
            verified = try AccessVerifier.verify(
                signed, publicKey: config.signingKey,
                deviceFingerprint: AccessCrypto.fingerprint(rawPublicKey: rawPublic),
                expectedBuildID: config.buildID)
        } catch {
            throw AccessError.invalidResponse
        }
        if let data = try? JSONEncoder().encode(signed) { store.save(data.base64EncodedString(), account: Self.documentAccount) }
        accept(verified)
    }

    private func accept(_ doc: AccessDocument) {
        document = doc
        guard let expires = AccessVerifier.parseDate(doc.expires_at) else { return }
        state = .authorized(expiresAt: expires)
        // Belge bitmeden çevrimiçi yenile (sürenin %80'inde, en geç 1 saat sonra).
        scheduleRecheck(after: max(60, min(3600, expires.timeIntervalSinceNow * 0.8)))
    }

    /// Yenileme denemesini planlar; varsa önceki planı iptal eder.
    private func scheduleRecheck(after delay: TimeInterval) {
        recheck?.cancel()
        let nanos = UInt64(max(0, delay) * 1_000_000_000)
        recheck = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled else { return }
            await self?.bootstrap()
        }
    }

    private func rejected(_ error: AccessError) {
        // Sunucu açıkça reddetti (iptal, cihaz uyuşmazlığı…): önbellekteki belgeyi de at.
        store.save("", account: Self.documentAccount)
        document = nil
        recheck?.cancel()
        state = .denied(message: error.message)
    }

    private func cachedDocument(config: Config) -> AccessDocument? {
        guard let text = store.load(account: Self.documentAccount),
              let data = Data(base64Encoded: text),
              let signed = try? JSONDecoder().decode(SignedAccess.self, from: data) else { return nil }
        guard let raw = deviceKey(createIfMissing: false)?.publicKey.rawRepresentation else { return nil }
        return try? AccessVerifier.verify(
            signed, publicKey: config.signingKey,
            deviceFingerprint: AccessCrypto.fingerprint(rawPublicKey: raw),
            expectedBuildID: config.buildID)
    }

    // MARK: - Cihaz anahtarı

    /// İlk girişte üretilir, bu Mac'e bağlı şifreli depoda kalır (başka Mac'e kopyalanınca açılmaz).
    /// Secure Enclave yalnızca P-256 destekler; Worker Ed25519 doğruladığı için yazılım anahtarı kullanılır.
    private func deviceKey(createIfMissing: Bool) -> Curve25519.Signing.PrivateKey? {
        if let text = store.load(account: Self.deviceKeyAccount),
           let raw = Data(base64Encoded: text),
           let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) {
            return key
        }
        guard createIfMissing else { return nil }
        let key = Curve25519.Signing.PrivateKey()
        // Kalıcı yazılamayan anahtarla enroll edilirse sonraki açılışta aynı Mac reddedilir; hiç başlama.
        guard store.saveDeviceOnly(key.rawRepresentation.base64EncodedString(), account: Self.deviceKeyAccount) else {
            return nil
        }
        return key
    }

    // MARK: - Ağ

    private func post(_ config: Config, _ path: String, _ body: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: config.baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AccessError.offline
        }
        guard let http = response as? HTTPURLResponse else { throw AccessError.invalidResponse }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if (200..<300).contains(http.statusCode) { return json }
        if http.statusCode >= 500 { throw AccessError.offline } // geçici sunucu sorunu: belgeyle devam edilebilir
        throw AccessError.rejected(code: json["error"] as? String ?? "")
    }
}

enum AccessError: Error {
    case offline
    case invalidResponse
    case keyStorage
    case tampered
    case rejected(code: String)

    var isOffline: Bool { if case .offline = self { return true } else { return false } }

    /// Kullanıcıya gösterilen Türkçe metin; sunucu ayrıntısı sızdırmaz.
    var message: String {
        switch self {
        case .offline: return "Sunucuya ulaşılamadı."
        case .invalidResponse: return "Erişim doğrulanamadı."
        case .tampered: return "Bu Ghostlens paketi doğrulanamadı. Yöneticiden yeni bir paket iste."
        case .keyStorage: return "Cihaz anahtarı bu Mac'te saklanamadı. Disk erişimini ve boş alanı kontrol edip tekrar dene."
        case .rejected(let code):
            switch code {
            case "invalid_token": return "Token geçersiz. Kontrol edip tekrar dene."
            case "token_revoked": return "Bu token iptal edilmiş."
            case "token_expired": return "Bu token'ın süresi dolmuş."
            case "build_mismatch": return "Bu paket senin erişimine ait değil. Yöneticiden sana ayrılan paketi iste."
            case "device_already_bound", "device_mismatch", "device_not_enrolled":
                return "Bu token başka bir Mac'e bağlı. Yöneticiden cihaz bağını sıfırlamasını iste."
            default: return "Erişim reddedildi."
            }
        }
    }
}

extension Keychain {
    /// Yedeğe ve başka cihaza taşınmayan, yalnızca kilit açıkken okunan öğe.
    @discardableResult
    static func saveDeviceOnly(_ value: String, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.arifferarslan.ekranasistani",
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
