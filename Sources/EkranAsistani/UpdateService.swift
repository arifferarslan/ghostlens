import AppKit
import Foundation
import Sparkle

/// Sparkle 2 ile uygulama içi güncelleme.
///
/// İki dağıtım modunu destekler:
/// 1. **Mühürlü (kanal tabanlı) paket:** Besleme adresi mühürden (`BuildSeal`), kanal `buildID`'den gelir;
///    bütünlük (`RuntimeIntegrity`) ve kanal eşleşmesi zorunludur.
/// 2. **Standart imzalı dağıtım (Pro / Release DMG):** Info.plist'te geçerli bir HTTPS `SUFeedURL` ve
///    `SUPublicEDKey` tanımlıysa Sparkle doğrudan o beslemeyle çalışır.
///
/// Güncelleme yapılandırılmamış yerel derlemelerde (ikisi de yoksa) kullanıcıyı sitedeki kurulum adımlarına yönlendirir.
@MainActor
final class UpdateService: NSObject {
    static let shared = UpdateService()
    static let installURL = URL(string: "https://ghostlens.fulcrax.com/#kurulum")!

    private var controller: SPUStandardUpdaterController?
    private let delegate = UpdateDelegate()

    /// Güncelleme bu pakette kullanılabilir mi, değilse nedeni.
    enum Availability: Equatable {
        case readySealed
        case readyStandard
        case openSourceBuild
        case unavailable(String)

        var isReady: Bool {
            switch self {
            case .readySealed, .readyStandard: return true
            case .openSourceBuild, .unavailable: return false
            }
        }
    }

    private(set) var availability: Availability = .openSourceBuild

    /// Uygulama açılışında bir kez çağrılır. Koşullar sağlanmazsa güncelleyici başlamaz.
    func start() {
        guard controller == nil else { return }
        availability = Self.evaluate()
        guard availability.isReady else { return }
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: delegate, userDriverDelegate: nil)
        self.controller = controller
        controller.startUpdater()
        // Kapatıp açınca 24 saat beklemeden yeni sürümü algılasın diye açılışta sessizce denetle.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let updater = self?.controller?.updater, updater.canCheckForUpdates else { return }
            updater.checkForUpdatesInBackground()
        }
    }

    /// `Güncellemeleri Denetle…` menü eylemi.
    func checkForUpdates() {
        if let controller, availability.isReady {
            controller.checkForUpdates(nil)
            return
        }
        let alert = NSAlert()
        switch availability {
        case .openSourceBuild:
            alert.messageText = L10n.t("Otomatik güncelleme kapalı", "Automatic updates are off")
            alert.informativeText = L10n.t(
                "Bu derlemede otomatik güncelleme bağlı değil. En son sürüme geçmek için sitedeki kurulum komutunu Terminal'de bir kez daha çalıştır; sonraki sürümler kendiliğinden gelir.",
                "Automatic updates are not configured in this build. To get the latest version, run the install command from the website once more in Terminal; later versions will arrive automatically."
            )
            alert.addButton(withTitle: L10n.t("Kurulum Sayfasını Aç", "Open Install Page"))
            alert.addButton(withTitle: L10n.t("Tamam", "OK"))
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(Self.installURL)
            }
        case .unavailable(let reason):
            alert.messageText = L10n.t("Güncelleme denetlenemiyor", "Unable to check for updates")
            alert.informativeText = reason
            alert.addButton(withTitle: L10n.t("Tamam", "OK"))
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        case .readySealed, .readyStandard:
            break
        }
    }

    private static func evaluate() -> Availability {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        let hasValidKey = key.map { !$0.isEmpty } ?? false

        if let seal = BuildSeal.values() {
            guard RuntimeIntegrity.currentProcessIsIntact() else {
                return .unavailable(L10n.t(
                    "Paketin bütünlüğü doğrulanamadı. Ghostlens'i yeniden indir.",
                    "Package integrity could not be verified. Please re-download Ghostlens."
                ))
            }
            guard let base = seal.updateBase, UpdatePolicy.feedURL(base: base, buildID: seal.buildID) != nil else {
                return .unavailable(L10n.t(
                    "Bu pakette güncelleme kaynağı tanımlı değil.",
                    "No update feed is configured in this package."
                ))
            }
            guard hasValidKey else {
                return .unavailable(L10n.t(
                    "Bu pakette güncelleme imza anahtarı yok.",
                    "This package is missing its update signing key."
                ))
            }
            return .readySealed
        }

        if let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
           UpdatePolicy.isValidFeedURL(feed),
           hasValidKey {
            return .readyStandard
        }

        return .openSourceBuild
    }
}

private final class UpdateDelegate: NSObject, SPUUpdaterDelegate {
    private var seal: SealedValues? { BuildSeal.values() }

    /// Mühürlü pakette besleme adresi mühürden gelir; standart imzalı pakette Info.plist (`SUFeedURL`) kullanılır.
    func feedURLString(for updater: SPUUpdater) -> String? {
        if let seal, let base = seal.updateBase {
            return UpdatePolicy.feedURL(base: base, buildID: seal.buildID)?.absoluteString
        }
        guard let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              UpdatePolicy.isValidFeedURL(feed) else { return nil }
        return feed
    }

    /// Mühürlü pakette yalnız kendi build kimliğinin kanalı; standart dağıtımda varsayılan kanal.
    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        guard let id = seal?.buildID else { return [] }
        return [id]
    }

    /// Savunma amaçlı ikinci kapı: mühürlü pakette kanal ve sürüm, standart dağıtımda sürüm kontrol edilir.
    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate updateItem: SUAppcastItem,
                 updateCheck: SPUUpdateCheck) throws {
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        if let id = seal?.buildID {
            if case .reject(let message) = UpdatePolicy.decide(
                itemChannel: updateItem.channel, itemVersion: updateItem.versionString, currentVersion: current, buildID: id) {
                throw NSError(domain: "com.arifferarslan.ekranasistani.update", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: message])
            }
        } else if !UpdatePolicy.isNewer(updateItem.versionString, than: current) {
            throw NSError(domain: "com.arifferarslan.ekranasistani.update", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: L10n.t(
                              "Güncelleme mevcut sürümden yeni değil; kurulmadı.",
                              "Update is not newer than the current version; skipped."
                          )])
        }
    }
}
