import Foundation

/// Uygulama içi arayüz dili. Varsayılan Türkçe'dir; kullanıcı Ayarlar'dan İngilizceye geçebilir.
enum AppLanguage: String, CaseIterable, Identifiable {
    case tr = "tr"
    case en = "en"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .tr: return "Türkçe"
        case .en: return "English"
        }
    }
}

/// Hafif, derleme zamanı güvenli iki dilli metin yardımcısı (TR / EN).
/// SwiftUI görünümlerinde `@ObservedObject var settings = AppSettings.shared` ile birlikte
/// `L10n.t("...", "...", language: settings.language)` çağrıldığında dil değişimi anında yansır.
enum L10n {
    static var current: AppLanguage { AppSettings.shared.language }

    static func t(_ tr: String, _ en: String) -> String {
        t(tr, en, language: current)
    }

    static func t(_ tr: String, _ en: String, language: AppLanguage) -> String {
        switch language {
        case .tr: return tr
        case .en: return en
        }
    }
}
