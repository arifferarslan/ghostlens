import Foundation
import Security

/// Çalışan uygulamanın kendi kod imzasını, beklenen sertifika kimliğiyle karşılaştırır.
///
/// Yalnız basit müdahaleyi zorlaştırır: çalıştırılabilir dosyayı değiştirip başka bir sertifikayla
/// yeniden imzalamak, Info.plist'i düzenlemek ya da paketi başka bir yerden kopyalamak burada
/// başarısız olur. Profesyonel tersine mühendisliği engellemez (bkz. README, "Güvenlik sınırı").
enum RuntimeIntegrity {
    static let bundleIdentifier = "com.arifferarslan.ekranasistani"

    /// Geliştirme (debug) derlemeleri imzasız çalışır; release'te kontrol zorunludur.
    static var isEnforced: Bool {
        #if DEBUG
        return false
        #else
        return true
        #endif
    }

    /// Beklenen imza kimliği: paket kimliği + yaprak sertifikanın SHA-1 parmak izi.
    static func requirement(certHash: String) -> String {
        "identifier \"\(bundleIdentifier)\" and certificate leaf = H\"\(certHash.lowercased())\""
    }

    /// Parmak izi yalnız onaltılık 40 karakter olabilir; gereksinim metnine başka bir şey sızamaz.
    static func isValidCertHash(_ text: String) -> Bool {
        text.count == 40 && text.allSatisfy { $0.isHexDigit }
    }

    /// Hem diskteki paketi (tüm kaynaklarla, katı) hem de çalışan süreci gereksinime göre doğrular.
    static func verifyRunningApp(certHash: String) -> Bool {
        guard isValidCertHash(certHash) else { return false }
        var requirementRef: SecRequirement?
        guard SecRequirementCreateWithString(requirement(certHash: certHash) as CFString, [], &requirementRef) == errSecSuccess,
              let requirementRef else { return false }
        var selfCode: SecCode?
        guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let selfCode else { return false }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, [], &staticCode) == errSecSuccess, let staticCode else { return false }
        let strict = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(staticCode, strict, requirementRef) == errSecSuccess else { return false }
        return SecCodeCheckValidity(selfCode, [], requirementRef) == errSecSuccess
    }

    // MARK: - Önbellekli kapı kontrolü

    private static let lock = NSLock()
    private static var cached: (ok: Bool, at: Date)?
    private static let cacheLifetime: TimeInterval = 30

    /// Kritik işlemlerin kullandığı kontrol. Sonuç 30 sn önbelleğe alınır; başarısızlık hemen yazılır
    /// ve süreç boyunca kalır. Debug derlemesinde atlanır.
    static func currentProcessIsIntact(now: Date = Date()) -> Bool {
        guard isEnforced else { return true }
        lock.lock(); defer { lock.unlock() }
        if let cached, !cached.ok { return false }
        if let cached, now.timeIntervalSince(cached.at) < cacheLifetime { return true }
        let ok = BuildSeal.values().map { verifyRunningApp(certHash: $0.certHash) } ?? false
        cached = (ok, now)
        return ok
    }
}
