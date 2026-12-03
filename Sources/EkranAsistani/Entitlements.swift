import Foundation

/// Uygulamanın aktif sürüm katmanı.
/// Açık kaynak derlemeler `.open` olarak çalışır; ileride ücretli/Pro paket eklendiğinde
/// tek bir `EntitlementProviding` gerçeklemesiyle `.pro` veya `.team` katmanına geçilebilir.
enum AppTier: String, Codable, Equatable, Sendable {
    case open
    case pro
    case team
}

/// Özellik bazlı yetki tanımları.
/// Çekirdek özellikler (`isCoreFeature == true`) açık kaynak sürümde her zaman açıktır;
/// gelecekteki ücretli eklentiler (Cloud beyin, sesli asistan vb.) bu kapıdan yönetilir.
enum AppFeature: String, CaseIterable, Equatable, Sendable {
    // Açık kaynak çekirdek özellikler — her zaman açık.
    case screenReading
    case byokBrains
    case cliSubscriptions
    case standingInstructions
    case autoWatch

    // İleride ücretli / Pro katmanda açılabilecek özellikler.
    case cloudBrain
    case voiceInput
    case meetingTranscription
    case knowledgeExport
    case teamProfiles

    var isCoreFeature: Bool {
        switch self {
        case .screenReading, .byokBrains, .cliSubscriptions, .standingInstructions, .autoWatch:
            return true
        case .cloudBrain, .voiceInput, .meetingTranscription, .knowledgeExport, .teamProfiles:
            return false
        }
    }
}

/// Lisans / abonelik sağlayıcısından bağımsız yetki sözleşmesi.
/// İleride LemonSqueezy, Stripe veya kendi Worker lisans doğrulaman bu protokolü uygular.
@MainActor
protocol EntitlementProviding: AnyObject {
    var tier: AppTier { get }
    var activeLicenseSummary: String? { get }
    func isUnlocked(_ feature: AppFeature) -> Bool
}

/// Açık kaynak derlemenin varsayılan sağlayıcısı: tüm çekirdek özellikler açık, ücretli katman kapalı.
@MainActor
final class OpenEntitlementProvider: EntitlementProviding {
    static let shared = OpenEntitlementProvider()

    var tier: AppTier { .open }
    var activeLicenseSummary: String? { nil }

    func isUnlocked(_ feature: AppFeature) -> Bool {
        feature.isCoreFeature
    }
}

/// Uygulama genelinde özellik yetkisi sorgulamak için tek giriş noktası.
@MainActor
enum Entitlements {
    static var provider: EntitlementProviding = OpenEntitlementProvider.shared
    /// Kilitli bir Pro özelliğine erişilmek istendiğinde (ör. yükseltme/lisans penceresini açmak için) çağrılır.
    static var onUpgradeRequired: ((AppFeature) -> Void)?

    static var tier: AppTier { provider.tier }

    static func isUnlocked(_ feature: AppFeature) -> Bool {
        if feature.isCoreFeature { return true }
        return provider.isUnlocked(feature)
    }

    @discardableResult
    static func require(_ feature: AppFeature) -> Bool {
        if isUnlocked(feature) { return true }
        onUpgradeRequired?(feature)
        return false
    }
}
