import AppKit
import Security

/// Seçilebilir Claude modelleri.
enum ClaudeModel: String, CaseIterable, Identifiable {
    case opus = "claude-opus-5-5"
    case sonnet = "claude-sonnet-5-5"
    case haiku = "claude-haiku-5-5"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .opus: return "Claude Opus 5.5"
        case .sonnet: return "Claude Sonnet 5.5"
        case .haiku: return "Claude Haiku 5.5"
        }
    }

    var detail: String {
        switch self {
        case .opus:
            return L10n.t("En akıllı. Karmaşık ekranları ve kodu en iyi anlar.",
                          "Smartest. Best at complex screens and code.")
        case .sonnet:
            return L10n.t("Hızlı ve dengeli. Günlük kullanım için iyi.",
                          "Fast and balanced. Great for everyday use.")
        case .haiku:
            return L10n.t("En hızlı ve en ucuz. Basit çeviriler için yeterli.",
                          "Fastest and cheapest. Enough for simple translations.")
        }
    }

    /// Haiku 5.5'te sunucu tarafı yedek model (fallback) yok.
    var supportsDefaultFallback: Bool { self != .haiku }
}

enum CaptureMode: String, CaseIterable, Identifiable {
    /// Erişilebilirlik API'siyle yazıları okur. Yalnızca Erişilebilirlik izni ister.
    case text
    /// Alanın ekran görüntüsünü alır. Ekran kaydı izni ister.
    case screenshot

    var id: String { rawValue }

    var title: String {
        switch self {
        case .text: return L10n.t("Metin + Pano", "Text + Clipboard")
        case .screenshot: return L10n.t("Ekran görüntüsü", "Screenshot")
        }
    }

    var detail: String {
        switch self {
        case .text:
            return L10n.t("Ekrandaki yazıları doğrudan okur, görüntü almaz. Hızlı ve ucuz. Görseller için ⌃⌘⇧4 ile panoya al.",
                          "Reads on-screen text directly without taking screenshots. Fast and cheap. Use ⌃⌘⇧4 to copy images.")
        case .screenshot:
            return L10n.t("Alanın görüntüsünü alır; resim ve diyagramları da görür. Ekran kaydı izni ister, daha pahalıdır.",
                          "Captures an image of the region; sees visuals and diagrams too. Requires Screen Recording permission and costs more.")
        }
    }

    var permissionName: String {
        switch self {
        case .text: return L10n.t("Erişilebilirlik", "Accessibility")
        case .screenshot: return L10n.t("Ekran ve Sistem Ses Kaydı", "Screen & System Audio Recording")
        }
    }

    var hasPermission: Bool {
        switch self {
        case .text: return ScreenReader.hasPermission
        case .screenshot: return ScreenCapturer.hasPermission
        }
    }

    func requestPermission() {
        switch self {
        case .text: ScreenReader.requestPermission()
        case .screenshot: ScreenCapturer.requestPermission()
        }
    }

    func openPermissionSettings() {
        switch self {
        case .text: ScreenReader.openPermissionSettings()
        case .screenshot:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    /// İzni ister ve macOS TCC kaydı yazıldıktan kısa bir süre sonra Sistem Ayarları'nı açar;
    /// böylece Ghostlens listede kendiliğinden hazır görünür.
    @MainActor
    func requestAndOpenPermissionSettings() {
        requestPermission()
        let mode = self
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            mode.openPermissionSettings()
        }
    }
}

/// Kullanıcı ayarları. API anahtarları Mac'e bağlı şifreli dosyada (AppSecrets), gerisi UserDefaults'ta durur.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    /// Uygulama arayüz dili (varsayılan Türkçe).
    @Published var language: AppLanguage {
        didSet { defaults.set(language.rawValue, forKey: "appLanguage") }
    }
    /// İlk açılış "Başlarken" kartı kapatıldı mı.
    @Published var onboardingDismissed: Bool {
        didSet { defaults.set(onboardingDismissed, forKey: "onboardingDismissed") }
    }
    /// Yanıtları hangi beyin üretsin.
    @Published var brainKind: BrainKind {
        didSet { defaults.set(brainKind.rawValue, forKey: "brainKind") }
    }
    @Published var model: ClaudeModel {
        didSet { defaults.set(model.rawValue, forKey: "model") }
    }
    /// Otomatik izleme kontrolleri için model. Çoğu kontrol "söyleyecek bir şey yok"
    /// ile bittiği için varsayılan en ucuz model.
    @Published var autoModel: ClaudeModel {
        didSet { defaults.set(autoModel.rawValue, forKey: "autoModel") }
    }
    /// OpenAI API seçiliyken kullanılan model kimliği. Ayarlar'da serbest metin olarak düzenlenir.
    /// Hem sorular hem otomatik kontrol bu modeli kullanır; ayrı bir otomatik kontrol modeli yoktur.
    @Published var openAIModel: String {
        didSet { defaults.set(openAIModel, forKey: "openAIModel") }
    }
    /// DeepSeek API seçiliyken kullanılan model kimliği. Liste `/models`ten alınır; boşsa
    /// varsayılan genel sohbet modeline döner. Sorular ve otomatik kontrol aynı modeli kullanır.
    @Published var deepSeekModel: String {
        didSet { defaults.set(deepSeekModel, forKey: "deepSeekModel") }
    }
    /// İzleme modunda ekranın kaç saniyede bir kontrol edileceği.
    @Published var watchInterval: Double {
        didSet { defaults.set(watchInterval, forKey: "watchInterval") }
    }
    /// Otomatik iki analiz arasında en az beklenecek süre (maliyet freni).
    @Published var minAutoGap: Double {
        didSet { defaults.set(minAutoGap, forKey: "minAutoGap") }
    }
    /// Değişiklik eşiği (0-255 arası ortalama piksel farkı).
    @Published var changeThreshold: Double {
        didSet { defaults.set(changeThreshold, forKey: "changeThreshold") }
    }
    /// Asistan ekranı nasıl görsün. Varsayılan: metin okuma (ekran kaydı izni gerekmez).
    @Published var captureMode: CaptureMode {
        didSet { defaults.set(captureMode.rawValue, forKey: "captureMode") }
    }
    /// ⌃⌘⇧4 ile panoya alınan görüntüleri kendiliğinden yorumla.
    @Published var autoClipboardImages: Bool {
        didSet { defaults.set(autoClipboardImages, forKey: "autoClipboardImages") }
    }
    /// Kopyalanan metni kendiliğinden açıkla.
    @Published var autoClipboardText: Bool {
        didSet { defaults.set(autoClipboardText, forKey: "autoClipboardText") }
    }
    @Published var panelOpacity: Double {
        didSet { defaults.set(panelOpacity, forKey: "panelOpacity") }
    }
    /// Panel, alan çerçevesi ve ayarlar ekran paylaşımında ve kayıtlarda görünmesin; yalnızca kullanıcı görsün.
    @Published var hideFromScreenSharing: Bool {
        didSet {
            defaults.set(hideFromScreenSharing, forKey: "hideFromScreenSharing")
            NSApp.windows.forEach { $0.applySharingPreference() }
        }
    }
    /// Anahtar depodan ilk gerektiğinde okunur. Açılışta okumak, macOS'un erişim onayı
    /// beklediği durumda uygulamanın hiç açılmamasına yol açıyordu.
    private var cachedAPIKey: String?
    var apiKey: String {
        get {
            if let cachedAPIKey { return cachedAPIKey }
            let key = AppSecrets.load(account: Self.apiKeyAccount)
                ?? ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"]
                ?? ""
            cachedAPIKey = key
            return key
        }
        set {
            objectWillChange.send()
            cachedAPIKey = newValue
            AppSecrets.save(newValue, account: Self.apiKeyAccount)
        }
    }

    /// Anahtarın kendisini okumadan (dolayısıyla erişim onayı istemeden) kayıtlı olup olmadığını söyler.
    var hasAPIKey: Bool {
        if let cachedAPIKey { return !cachedAPIKey.isEmpty }
        return AppSecrets.exists(account: Self.apiKeyAccount)
            || !(ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"] ?? "").isEmpty
    }

    private static let apiKeyAccount = "anthropic-api-key"

    /// OpenAI anahtarı Claude'unkinden ayrı bir kayıtta durur.
    private var cachedOpenAIKey: String?
    var openAIKey: String {
        get {
            if let cachedOpenAIKey { return cachedOpenAIKey }
            let key = AppSecrets.load(account: Self.openAIKeyAccount)
                ?? ProcessInfo.processInfo.environment["OPENAI_API_KEY"]
                ?? ""
            cachedOpenAIKey = key
            return key
        }
        set {
            objectWillChange.send()
            cachedOpenAIKey = newValue
            AppSecrets.save(newValue, account: Self.openAIKeyAccount)
        }
    }

    /// Anahtarın kendisini okumadan kayıtlı olup olmadığını söyler.
    var hasOpenAIKey: Bool {
        if let cachedOpenAIKey { return !cachedOpenAIKey.isEmpty }
        return AppSecrets.exists(account: Self.openAIKeyAccount)
            || !(ProcessInfo.processInfo.environment["OPENAI_API_KEY"] ?? "").isEmpty
    }

    private static let openAIKeyAccount = "openai-api-key"

    /// DeepSeek anahtarı da ayrı bir kayıtta durur; Anthropic ve OpenAI anahtarlarına
    /// dokunulmaz. Ortam değişkeni yedeği yoktur: anahtar yalnızca yerel şifreli depoda tutulur.
    private var cachedDeepSeekKey: String?
    var deepSeekKey: String {
        get {
            if let cachedDeepSeekKey { return cachedDeepSeekKey }
            let key = AppSecrets.load(account: Self.deepSeekKeyAccount) ?? ""
            cachedDeepSeekKey = key
            return key
        }
        set {
            objectWillChange.send()
            cachedDeepSeekKey = newValue
            AppSecrets.save(newValue, account: Self.deepSeekKeyAccount)
        }
    }

    /// Anahtarın kendisini okumadan kayıtlı olup olmadığını söyler.
    var hasDeepSeekKey: Bool {
        if let cachedDeepSeekKey { return !cachedDeepSeekKey.isEmpty }
        return AppSecrets.exists(account: Self.deepSeekKeyAccount)
    }

    /// Seçili beyin için gerekli API anahtarı veya yerel CLI aracı mevcut mu.
    var hasSelectedBrainConfigured: Bool {
        switch brainKind {
        case .claudeAPI: return hasAPIKey
        case .openAIAPI: return hasOpenAIKey
        case .deepSeekAPI: return hasDeepSeekKey
        case .claudeSubscription: return ClaudeCodeClient.executableURL != nil
        case .chatGPTSubscription: return CodexClient.executableURL() != nil
        }
    }

    private static let deepSeekKeyAccount = "deepseek-api-key"

    /// Resmî dokümanda görsel girdi destekli olarak geçen varsayılan OpenAI modeli.
    static let defaultOpenAIModel = "gpt-6-astra"

    /// DeepSeek'in genel sohbet modeli. Liste sabit tutulmaz; Ayarlar `/models`ten tazeler.
    static let defaultDeepSeekModel = "deepseek-chat"

    /// Boş bırakılan model alanı varsayılana döner.
    var resolvedOpenAIModel: String {
        let trimmed = openAIModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Self.defaultOpenAIModel : trimmed
    }

    /// Boş bırakılan model alanı varsayılan genel sohbet modeline döner.
    var resolvedDeepSeekModel: String {
        let trimmed = deepSeekModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Self.defaultDeepSeekModel : trimmed
    }

    private init() {
        language = AppLanguage(rawValue: defaults.string(forKey: "appLanguage") ?? "") ?? .tr
        // Kayıtlı beyin bu sürümde yoksa (ör. ileride kaldırılan bir tür) sessizce Claude API'ye düş.
        if let saved = BrainKind(rawValue: defaults.string(forKey: "brainKind") ?? ""), saved.isAvailable {
            brainKind = saved
        } else {
            brainKind = .claudeAPI
        }
        model = ClaudeModel(rawValue: defaults.string(forKey: "model") ?? "") ?? .opus
        autoModel = ClaudeModel(rawValue: defaults.string(forKey: "autoModel") ?? "") ?? .haiku
        openAIModel = defaults.string(forKey: "openAIModel") ?? Self.defaultOpenAIModel
        deepSeekModel = defaults.string(forKey: "deepSeekModel") ?? Self.defaultDeepSeekModel
        watchInterval = defaults.object(forKey: "watchInterval") as? Double ?? 1.5
        minAutoGap = defaults.object(forKey: "minAutoGap") as? Double ?? 6
        changeThreshold = defaults.object(forKey: "changeThreshold") as? Double ?? 3
        panelOpacity = defaults.object(forKey: "panelOpacity") as? Double ?? 0.92
        onboardingDismissed = defaults.bool(forKey: "onboardingDismissed")
        hideFromScreenSharing = defaults.object(forKey: "hideFromScreenSharing") as? Bool ?? true
        captureMode = CaptureMode(rawValue: defaults.string(forKey: "captureMode") ?? "") ?? .text
        autoClipboardImages = defaults.object(forKey: "autoClipboardImages") as? Bool ?? true
        autoClipboardText = defaults.object(forKey: "autoClipboardText") as? Bool ?? false
    }
}

enum Keychain {
    private static let service = "com.arifferarslan.ekranasistani"

    static func save(_ value: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }

    static func exists(account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    static func load(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

extension NSWindow {
    /// Ekran paylaşımı tercihini pencereye uygular. `.none`, pencereyi Zoom, Meet, Teams gibi
    /// paylaşım ve kayıt uygulamalarının yakaladığı görüntüden çıkarır; kullanıcının ekranında görünmeye devam eder.
    func applySharingPreference() {
        sharingType = AppSettings.shared.hideFromScreenSharing ? .none : .readOnly
    }
}
