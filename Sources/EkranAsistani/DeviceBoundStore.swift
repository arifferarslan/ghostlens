import CryptoKit
import Foundation
import IOKit

/// Pilot erişim öğeleri (token, erişim belgesi, cihaz anahtarı) için Keychain'siz, Mac'e bağlı şifreli dosya deposu.
///
/// Neden Keychain değil: kendinden imzalı sertifikada Team ID yoktur; macOS erişim listesine her build'in
/// `cdhash`'ini yazar ve her yeni sürümde kullanıcıya öğe başına izin sorar. Bu depo istem çıkarmaz.
///
/// Koruma: tek dosya, AES-GCM; anahtar Mac'in donanım kimliğinden (IOPlatformUUID) HKDF ile türetilir.
/// Dosya başka bir Mac'e kopyalanırsa açılmaz (cihaz bağını korur), bozulur ya da değiştirilirse GCM etiketi tutmaz
/// ve depo boş sayılır. Dosya 0600'dür ve yedeğe girmez. Bu, aynı kullanıcı hesabında çalışan kararlı bir kötü
/// amaçlı yazılıma karşı koruma DEĞİLDİR (README "Güvenlik sınırı"); kullanıcının kendi AI API anahtarları bu yüzden
/// burada değil, Keychain'de kalır.
final class DeviceBoundFileStore: AccessSecretStore {
    private let fileURL: URL
    private let machineID: () -> String?
    private let lock = NSLock()

    init(directory: URL = DeviceBoundFileStore.defaultDirectory(), machineID: @escaping () -> String? = DeviceBoundFileStore.hardwareUUID) {
        self.fileURL = directory.appendingPathComponent("pilot.store")
        self.machineID = machineID
    }

    static func defaultDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.arifferarslan.ekranasistani", isDirectory: true)
    }

    /// Makinenin donanım kimliği. Okunamazsa depo kullanılamaz (çağıran Keychain'e döner).
    static func hardwareUUID() -> String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)
        return value?.takeRetainedValue() as? String
    }

    var isUsable: Bool { !(machineID() ?? "").isEmpty }

    // MARK: AccessSecretStore

    func load(account: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return readAll()?[account]
    }

    func save(_ value: String, account: String) { _ = write(value, account: account) }

    func saveDeviceOnly(_ value: String, account: String) -> Bool { write(value, account: account) }

    // MARK: Dosya

    private func key() -> SymmetricKey? {
        guard let id = machineID(), !id.isEmpty else { return nil }
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data(id.utf8)),
            salt: Data("ghostlens.pilot.store.v1".utf8),
            info: Data("com.arifferarslan.ekranasistani".utf8),
            outputByteCount: 32)
    }

    /// Dosya yoksa boş sözlük; açılamıyorsa (başka Mac, bozuk, oynanmış) nil.
    private func readAll() -> [String: String]? {
        guard let key = key() else { return nil }
        guard let blob = try? Data(contentsOf: fileURL) else { return [:] }
        guard let box = try? AES.GCM.SealedBox(combined: blob),
              let plain = try? AES.GCM.open(box, using: key),
              let dict = try? JSONDecoder().decode([String: String].self, from: plain) else { return nil }
        return dict
    }

    private func write(_ value: String, account: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let key = key() else { return false }
        // Açılamayan eski dosya (başka Mac, bozuk) temiz başlangıç sayılır; üzerine yazılır.
        var dict = readAll() ?? [:]
        if value.isEmpty { dict[account] = nil } else { dict[account] = value }
        guard let plain = try? JSONEncoder().encode(dict),
              let sealed = try? AES.GCM.seal(plain, using: key).combined else { return false }
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try sealed.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            var url = fileURL
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
            return true
        } catch { return false }
    }
}

/// Önce Mac'e bağlı depoyu okur; öğe yoksa eski (Keychain) depodan bir kez taşır ve eskisini siler.
/// Yeni yazmalar yeni depoya gider; eski depoda aynı öğe kaldıysa o da silinir (eski kopya geride kalmasın).
final class MigratingSecretStore: AccessSecretStore {
    private let primary: AccessSecretStore
    private let legacy: AccessSecretStore
    private let removeLegacy: (String) -> Void
    private let legacyExists: (String) -> Bool

    init(primary: AccessSecretStore, legacy: AccessSecretStore, removeLegacy: @escaping (String) -> Void,
         legacyExists: @escaping (String) -> Bool = { Keychain.exists(account: $0) }) {
        self.primary = primary
        self.legacy = legacy
        self.removeLegacy = removeLegacy
        self.legacyExists = legacyExists
    }

    /// Değeri okumadan (dolayısıyla izin istemi çıkarmadan) var mı diye bakar. Eski depoda yalnız varlık sorulur.
    func exists(account: String) -> Bool {
        primary.load(account: account) != nil || legacyExists(account)
    }

    /// Üretim: şifreli dosya; donanım kimliği okunamazsa eski Keychain davranışı.
    static func production() -> AccessSecretStore {
        let file = DeviceBoundFileStore()
        guard file.isUsable else { return KeychainSecretStore() }
        return MigratingSecretStore(primary: file, legacy: KeychainSecretStore(),
                                    removeLegacy: { Keychain.save("", account: $0) })
    }

    func load(account: String) -> String? {
        if let value = primary.load(account: account) { return value }
        guard let old = legacy.load(account: account), !old.isEmpty else { return nil }
        // Yalnız yeni depoya yazılabildiyse eskiyi sil; yazılamadıysa değer kaybolmasın.
        if primary.saveDeviceOnly(old, account: account) { removeLegacy(account) }
        return old
    }

    func save(_ value: String, account: String) {
        primary.save(value, account: account)
        // Silinen değer taşınmamış eski kopyadan geri gelmesin; yeni değer yazıldıysa eski kopya da artık geçersizdir.
        if value.isEmpty || primary.load(account: account) == value { dropLegacyIfAny(account) }
    }

    func saveDeviceOnly(_ value: String, account: String) -> Bool {
        let ok = primary.saveDeviceOnly(value, account: account)
        if ok { dropLegacyIfAny(account) }
        return ok
    }

    /// Eski depoda bu öğe kaldıysa (ör. çevrimiçi açılışta belge okunmadan yeniden yazıldı) siler.
    /// Varlık sorusu değer okumaz; eski öğe yoksa Keychain'e hiç dokunulmaz.
    private func dropLegacyIfAny(_ account: String) {
        if legacyExists(account) { removeLegacy(account) }
    }
}

/// Uygulamanın tüm yerel sırları (pilot erişimi ve kullanıcının kendi AI API anahtarları) tek yerde:
/// Mac'e bağlı şifreli dosya. Keychain yalnız eski sürümlerden taşıma için okunur.
enum AppSecrets {
    static let store: AccessSecretStore = MigratingSecretStore.production()

    static func load(account: String) -> String? { store.load(account: account) }
    static func save(_ value: String, account: String) { store.save(value, account: account) }
    static func exists(account: String) -> Bool {
        if let migrating = store as? MigratingSecretStore { return migrating.exists(account: account) }
        return Keychain.exists(account: account)
    }
}
