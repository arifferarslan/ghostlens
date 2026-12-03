import XCTest
@testable import EkranAsistani

private final class FakeStore: AccessSecretStore {
    var items: [String: String] = [:]
    var loads: [String] = []
    func load(account: String) -> String? { loads.append(account); return items[account] }
    func save(_ value: String, account: String) { items[account] = value.isEmpty ? nil : value }
    func saveDeviceOnly(_ value: String, account: String) -> Bool { items[account] = value; return true }
}

final class DeviceBoundStoreTests: XCTestCase {
    private var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("gl-store-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func store(_ id: String? = "MAC-A") -> DeviceBoundFileStore { DeviceBoundFileStore(directory: dir, machineID: { id }) }

    func testRoundTripAndPersistence() {
        let a = store()
        a.save("glp_secrettoken", account: "pilot-token")
        XCTAssertTrue(a.saveDeviceOnly("devicekey", account: "pilot-device-key"))
        let b = store() // yeni örnek, aynı Mac
        XCTAssertEqual(b.load(account: "pilot-token"), "glp_secrettoken")
        XCTAssertEqual(b.load(account: "pilot-device-key"), "devicekey")
        b.save("", account: "pilot-token")
        XCTAssertNil(store().load(account: "pilot-token"))
        XCTAssertEqual(store().load(account: "pilot-device-key"), "devicekey")
    }

    func testFileIsEncryptedWithRestrictivePermissions() throws {
        store().save("glp_secrettoken_PLAINTEXT_CHECK", account: "pilot-token")
        let file = dir.appendingPathComponent("pilot.store")
        let raw = try Data(contentsOf: file)
        XCTAssertNil(raw.range(of: Data("secrettoken".utf8)))
        XCTAssertNil(raw.range(of: Data("pilot-token".utf8)))
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: dir.path)
        XCTAssertEqual((dirAttrs[.posixPermissions] as? NSNumber)?.intValue, 0o700)
    }

    func testCopiedToAnotherMacCannotBeRead() {
        store("MAC-A").save("glp_x", account: "pilot-token")
        XCTAssertNil(store("MAC-B").load(account: "pilot-token"))
        XCTAssertEqual(store("MAC-A").load(account: "pilot-token"), "glp_x")
    }

    func testTamperedFileIsRejected() throws {
        store().save("glp_x", account: "pilot-token")
        let file = dir.appendingPathComponent("pilot.store")
        var raw = try Data(contentsOf: file)
        raw[raw.count / 2] ^= 0xFF
        try raw.write(to: file)
        XCTAssertNil(store().load(account: "pilot-token"))
        // Bozuk dosya temiz başlangıç sayılır; yeniden yazılabilir.
        store().save("glp_y", account: "pilot-token")
        XCTAssertEqual(store().load(account: "pilot-token"), "glp_y")
    }

    func testUnavailableMachineIDRefusesToStore() {
        let s = store(nil)
        XCTAssertFalse(s.isUsable)
        XCTAssertFalse(s.saveDeviceOnly("k", account: "pilot-device-key"))
        XCTAssertNil(s.load(account: "pilot-device-key"))
    }

    func testMigrationMovesOnceAndRemovesLegacy() {
        let legacy = FakeStore(); legacy.items = ["pilot-token": "glp_old", "pilot-device-key": "dk"]
        var removed: [String] = []
        let migrating = MigratingSecretStore(primary: store(), legacy: legacy, removeLegacy: { removed.append($0); legacy.items[$0] = nil })
        XCTAssertEqual(migrating.load(account: "pilot-token"), "glp_old")
        XCTAssertEqual(removed, ["pilot-token"])
        legacy.loads.removeAll()
        XCTAssertEqual(migrating.load(account: "pilot-token"), "glp_old") // artık yeni depodan
        XCTAssertTrue(legacy.loads.isEmpty, "ikinci okuma eski depoya dokunmamalı")
        XCTAssertEqual(store().load(account: "pilot-token"), "glp_old")
        XCTAssertNil(migrating.load(account: "pilot-access-document"))
    }

    func testMigrationKeepsLegacyWhenNewStoreCannotWrite() {
        let legacy = FakeStore(); legacy.items = ["pilot-token": "glp_old"]
        var removed: [String] = []
        let migrating = MigratingSecretStore(primary: store(nil), legacy: legacy, removeLegacy: { removed.append($0) })
        XCTAssertEqual(migrating.load(account: "pilot-token"), "glp_old")
        XCTAssertTrue(removed.isEmpty, "yazılamadıysa eski değer silinmemeli")
    }

    func testNewWritesLeaveCleanLegacyUntouched() {
        let legacy = FakeStore()
        let migrating = MigratingSecretStore(primary: store(), legacy: legacy, removeLegacy: { _ in XCTFail("eski öğe yokken dokunulmamalı") },
                                             legacyExists: { legacy.items[$0] != nil })
        migrating.save("glp_new", account: "pilot-token")
        XCTAssertTrue(migrating.saveDeviceOnly("dk", account: "pilot-device-key"))
        XCTAssertTrue(legacy.items.isEmpty)
    }

    /// Eski sürümden güncelleme, çevrimiçi açılış: token ve cihaz anahtarı okunup taşınır, erişim belgesi ise
    /// okunmadan yeniden yazılır. Üç eski Keychain öğesinin üçü de silinmiş olmalı.
    func testOnlineStartupAfterUpdateLeavesNoLegacyItems() {
        let legacy = FakeStore()
        legacy.items = ["pilot-token": "glp_old", "pilot-device-key": "dk", "pilot-access-document": "old-doc"]
        let migrating = MigratingSecretStore(primary: store(), legacy: legacy,
                                             removeLegacy: { legacy.items[$0] = nil }, legacyExists: { legacy.items[$0] != nil })
        XCTAssertEqual(migrating.load(account: "pilot-token"), "glp_old")        // enroll/challenge için okunur
        XCTAssertEqual(migrating.load(account: "pilot-device-key"), "dk")
        migrating.save("fresh-doc", account: "pilot-access-document")             // belge okunmadan yazılır
        XCTAssertTrue(legacy.items.isEmpty, "eski kopya kalmamalı: \(legacy.items.keys)")
        XCTAssertEqual(migrating.load(account: "pilot-access-document"), "fresh-doc")
        XCTAssertEqual(store().load(account: "pilot-token"), "glp_old")
    }

    func testExistsDoesNotReadLegacyValue() {
        let legacy = FakeStore(); legacy.items = ["anthropic-api-key": "sk-old"]
        let migrating = MigratingSecretStore(primary: store(), legacy: legacy, removeLegacy: { _ in },
                                             legacyExists: { legacy.items[$0] != nil })
        XCTAssertTrue(migrating.exists(account: "anthropic-api-key"))
        XCTAssertFalse(migrating.exists(account: "openai-api-key"))
        XCTAssertTrue(legacy.loads.isEmpty, "varlık sorusu eski depodan değer okumamalı (izin istemi çıkarır)")
        migrating.save("sk-new", account: "openai-api-key")
        XCTAssertTrue(migrating.exists(account: "openai-api-key"))
    }

    func testClearingRemovesUnmigratedLegacyCopy() {
        let legacy = FakeStore(); legacy.items = ["deepseek-api-key": "ds-old"]
        let migrating = MigratingSecretStore(primary: store(), legacy: legacy,
                                             removeLegacy: { legacy.items[$0] = nil }, legacyExists: { legacy.items[$0] != nil })
        migrating.save("", account: "deepseek-api-key") // kullanıcı anahtarı sildi
        XCTAssertNil(migrating.load(account: "deepseek-api-key"), "silinen anahtar eski depodan geri gelmemeli")
    }
}
