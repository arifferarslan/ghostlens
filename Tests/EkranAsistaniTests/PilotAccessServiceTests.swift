import CryptoKit
import XCTest
@testable import EkranAsistani

private final class MemoryStore: AccessSecretStore {
    var items: [String: String] = [:]
    var failDeviceKeyWrite = false
    func load(account: String) -> String? { items[account] }
    func save(_ value: String, account: String) { items[account] = value.isEmpty ? nil : value }
    func saveDeviceOnly(_ value: String, account: String) -> Bool {
        if failDeviceKeyWrite { return false }
        items[account] = value
        return true
    }
}

private final class StubProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _handler: ((URLRequest) -> (Int, [String: Any])?)?
    nonisolated(unsafe) private static var _paths: [String] = []

    static var handler: ((URLRequest) -> (Int, [String: Any])?)? {
        get { lock.withLock { _handler } }
        set { lock.withLock { _handler = newValue } }
    }

    static var paths: [String] {
        get { lock.withLock { _paths } }
        set { lock.withLock { _paths = newValue } }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let path = request.url?.path ?? ""
        let currentHandler = Self.lock.withLock {
            Self._paths.append(path)
            return Self._handler
        }
        guard let (code, body) = currentHandler?(request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let data = try! JSONSerialization.data(withJSONObject: body)
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
final class PilotAccessServiceTests: XCTestCase {
    private let server = Curve25519.Signing.PrivateKey()
    private var store: MemoryStore!
    private var service: PilotAccessService!
    private var online = true
    private var documentLifetime: TimeInterval = 3600
    private var documentBuildID = "pilot-1"

    override func setUp() async throws {
        store = MemoryStore()
        online = true
        documentLifetime = 3600
        documentBuildID = "pilot-1"
        StubProtocol.paths = []
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubProtocol.self]
        let config = PilotAccessService.Config(
            baseURL: URL(string: "https://pilot.test")!, signingKey: server.publicKey, buildID: "pilot-1")
        service = PilotAccessService(
            config: config, session: URLSession(configuration: cfg), store: store, retryDelay: 0.2)
        StubProtocol.handler = { [weak self] request in
            guard let self, self.online else { return nil }
            switch request.url?.path {
            case "/v1/enroll": return (200, ["ok": true])
            case "/v1/challenge": return (200, ["nonce": "n1"])
            case "/v1/verify": return (200, self.signedReply(for: request))
            default: return (404, ["error": "not_found"])
            }
        }
    }

    override func tearDown() async throws {
        StubProtocol.handler = nil
        service?.signOut()
        service = nil
        store = nil
    }

    private func signedReply(for request: URLRequest) -> [String: Any] {
        // Cihaz parmak izini kayıtlı anahtardan türet.
        let raw = try! Curve25519.Signing.PrivateKey(
            rawRepresentation: AccessCrypto.data(fromBase64: store.items["pilot-device-key"]!)!)
            .publicKey.rawRepresentation
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let doc = AccessDocument(
            sub: "tok_1", device_fingerprint: AccessCrypto.fingerprint(rawPublicKey: raw), build_id: documentBuildID,
            issued_at: f.string(from: Date().addingTimeInterval(-10)),
            expires_at: f.string(from: Date().addingTimeInterval(documentLifetime)))
        let payload = try! JSONEncoder().encode(doc)
        let sig = try! server.signature(for: payload)
        return ["signed_payload": AccessCrypto.base64URL(payload), "signature": AccessCrypto.base64URL(sig)]
    }

    private var verifyCount: Int { StubProtocol.paths.filter { $0 == "/v1/verify" }.count }

    private func waitUntil(timeout: TimeInterval = 3, _ condition: @escaping () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return condition()
    }

    func testDocumentForAnotherBuildIsNotAccepted() async {
        documentBuildID = "pilot-2"
        await service.activate(token: "glp_x")
        XCTAssertFalse(service.isAuthorized)
    }

    func testBrokenIntegrityDeniesEvenWithValidDocument() async {
        var intact = true
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubProtocol.self]
        let config = PilotAccessService.Config(
            baseURL: URL(string: "https://pilot.test")!, signingKey: server.publicKey, buildID: "pilot-1")
        let guarded = PilotAccessService(
            config: config, session: URLSession(configuration: cfg), store: store, retryDelay: 0.2,
            integrity: { intact })
        await guarded.activate(token: "glp_x")
        XCTAssertTrue(guarded.isAuthorized)
        intact = false
        XCTAssertFalse(guarded.isAuthorized)
        guard case .denied = guarded.state else { return XCTFail("denied bekleniyordu") }
    }

    func testActivateAuthorizes() async {
        await service.activate(token: "glp_x")
        XCTAssertTrue(service.isAuthorized)
        XCTAssertEqual(store.items["pilot-token"], "glp_x")
    }

    /// Y1: Worker erişilemezken saatlik yenileme geçerli yetkiyi `.checking` ile kesmemeli.
    func testOfflineRefreshKeepsValidAuthorization() async {
        await service.activate(token: "glp_x")
        online = false
        await service.bootstrap()
        XCTAssertTrue(service.isAuthorized)
    }

    func testRefreshNeverFlipsToCheckingWhileAuthorized() async {
        await service.activate(token: "glp_x")
        online = false
        let task = Task { await service.bootstrap() }
        await Task.yield()
        XCTAssertNotEqual(service.state, .checking)
        await task.value
    }

    /// Y1 normal yol: çevrimdışı yenileme yetkiyi korur ve sonraki denemeyi planlar;
    /// ağ geri gelince belge kendiliğinden yenilenir.
    func testOfflineRefreshRetriesUntilNetworkReturns() async {
        await service.activate(token: "glp_x")
        let verifiesBeforeOutage = verifyCount

        online = false
        await service.bootstrap()
        XCTAssertTrue(service.isAuthorized)
        XCTAssertEqual(verifyCount, verifiesBeforeOutage, "çevrimdışı deneme doğrulamaya ulaşmamalı")

        online = true
        let renewed = await waitUntil { self.verifyCount > verifiesBeforeOutage }
        XCTAssertTrue(renewed, "ağ dönünce otomatik yenileme bekleniyordu")
        XCTAssertTrue(service.isAuthorized)
    }

    /// Y1 sınır: kesinti belgenin süresi dolana kadar sürerse yetki kapanmalı.
    /// Durum doğrudan `.authorized` süresi üzerinden okunur; `isAuthorized` çağrısı
    /// kapanışı kendisi tetikleyeceği için karar yeniden deneme görevine bırakılır.
    func testOutagePastExpiryClosesAccess() async {
        documentLifetime = 1.0
        await service.activate(token: "glp_x")
        XCTAssertTrue(service.isAuthorized)

        online = false
        await service.bootstrap()
        XCTAssertTrue(service.isAuthorized)

        let closed = await waitUntil {
            if case .denied = self.service.state { return true }
            return false
        }
        XCTAssertTrue(closed, "belge süresi dolunca yetki kapanmalıydı")
        XCTAssertFalse(service.isAuthorized)
    }

    /// Y1 hata yolu: yeniden deneme de çevrimdışıysa yetki korunmalı ve zincir sürmeli.
    func testRepeatedOfflineRetriesKeepAuthorization() async {
        await service.activate(token: "glp_x")
        online = false
        await service.bootstrap()
        let attemptsAtOutage = StubProtocol.paths.count

        let retried = await waitUntil { StubProtocol.paths.count >= attemptsAtOutage + 2 }
        XCTAssertTrue(retried, "çevrimdışı yeniden denemeler sürmeliydi")
        XCTAssertTrue(service.isAuthorized)
    }

    func testExplicitRejectionClosesAccess() async {
        await service.activate(token: "glp_x")
        StubProtocol.handler = { _ in (403, ["error": "token_revoked"]) }
        await service.bootstrap()
        XCTAssertFalse(service.isAuthorized)
        XCTAssertEqual(service.state, .denied(message: "Bu token iptal edilmiş."))
    }

    func testOfflineWithoutDocumentIsDenied() async {
        store.items["pilot-token"] = "glp_x"
        online = false
        await service.bootstrap()
        XCTAssertFalse(service.isAuthorized)
    }

    /// Y2: Cihaz anahtarı kalıcı yazılamazsa enroll hiç denenmemeli.
    func testKeychainWriteFailureBlocksEnroll() async {
        store.failDeviceKeyWrite = true
        await service.activate(token: "glp_x")
        XCTAssertFalse(service.isAuthorized)
        XCTAssertTrue(StubProtocol.paths.isEmpty, "enroll çağrılmamalı: \(StubProtocol.paths)")
        XCTAssertNil(store.items["pilot-token"])
        guard case .denied = service.state else { return XCTFail("denied bekleniyordu") }
    }
}
