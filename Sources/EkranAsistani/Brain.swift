import Foundation

/// Beyinden gelen akış olayı. Sağlayıcıdan bağımsızdır; Claude API bunları aynen üretir.
enum BrainEvent {
    case text(String)
    case usage(Usage)
    case finished(stopReason: String?)
}

/// Bir beynin neleri yapabildiği. Arayüz ve otomatik izleme buna göre davranır.
struct BrainCapabilities {
    let supportsImages: Bool
    let reportsUsage: Bool
    let suitableForAutoWatch: Bool
}

/// Sağlayıcıdan bağımsız istek.
/// - Note: `messages` şimdilik Claude Messages API biçiminde (`role` + `content`). Başka bir
///   sağlayıcı eklendiğinde kendi `Brain` uyarlaması bu biçimi kendi API'sine çevirir; çağıranlar
///   (Assistant) sağlayıcının mesaj biçimini bilmez.
/// - Note: `model` yalnızca Claude yoluna aittir. OpenAI uyumlu beyinler (OpenAI, DeepSeek)
///   kendi model kimlikleriyle kurulur ve bu alanı kullanmaz.
struct BrainRequest {
    var system: String
    var messages: [[String: Any]]
    var effort: String
    var model: ClaudeModel
    var maxTokens: Int = 16000
}

/// Bir beynin o anki durumu. Ayarlar ekranındaki durum satırında gösterilir.
enum BrainStatus: Equatable {
    /// Kullanıma hazır.
    case ready
    /// Gerekli anahtar ya da izin yok. Metin kısa ve okunurdur.
    case missingCredential(String)
    /// Sağlayıcının uygulaması/aracı kurulu değil.
    case notInstalled(String)
    /// Sağlayıcıda oturum açılmamış.
    case notSignedIn(String)
    /// Başka bir nedenle kullanılamıyor.
    case unavailable(String)

    /// Ayarlar'daki durum satırı için kısa özet.
    var summary: String {
        switch self {
        case .ready: return L10n.t("Hazır", "Ready")
        case let .missingCredential(text): return text
        case let .notInstalled(text): return text
        case let .notSignedIn(text): return text
        case let .unavailable(text): return text
        }
    }
}

/// Seçilebilir beyin türleri. Yalnızca uygulanmış olanlar seçilebilir; diğerleri listede
/// "(yakında)" olarak görünür.
enum BrainKind: String, CaseIterable, Identifiable {
    case claudeAPI, openAIAPI, deepSeekAPI, claudeSubscription, chatGPTSubscription

    var id: String { rawValue }

    var name: String {
        switch self {
        case .claudeAPI: return "Claude API"
        case .openAIAPI: return "OpenAI API"
        case .deepSeekAPI: return "DeepSeek API"
        case .claudeSubscription: return L10n.t("Claude aboneliği", "Claude Subscription")
        case .chatGPTSubscription: return L10n.t("ChatGPT aboneliği", "ChatGPT Subscription")
        }
    }

    var detail: String {
        switch self {
        case .claudeAPI:
            return L10n.t("Anthropic API anahtarıyla çalışır. Görselleri görür, token kullanımını raporlar.",
                          "Uses your Anthropic API key. Sees images and reports token usage.")
        case .openAIAPI:
            return L10n.t("OpenAI API anahtarıyla çalışır. Görselleri görür; kullanım tutarı hesaplanmaz.",
                          "Uses your OpenAI API key. Sees images; usage cost is not estimated.")
        case .deepSeekAPI:
            return L10n.t("DeepSeek API anahtarıyla çalışır. Görselleri görmez; token kullanımını ve yaklaşık tutarı raporlar.",
                          "Uses your DeepSeek API key. Text only; reports token usage and estimated cost.")
        case .claudeSubscription:
            return L10n.t("Kurulu resmî Claude Code CLI'ı kendi girişinle çalıştırır. API anahtarı gerekmez.",
                          "Runs the official Claude Code CLI with your own sign-in. No API key needed.")
        case .chatGPTSubscription:
            return L10n.t("Mac'inde kurulu resmî Codex CLI ile ChatGPT aboneliğinle çalışır. Metin ve görselleri görür.",
                          "Uses the official Codex CLI with your ChatGPT subscription. Sees both text and images.")
        }
    }

    /// Anahtarın nereden geldiğini tek satırda söyler.
    var credentialNote: String {
        switch self {
        case .claudeAPI, .openAIAPI, .deepSeekAPI:
            return L10n.t("Kendi API anahtarın, bu Mac'te şifreli",
                          "Your own API key, encrypted on this Mac")
        case .claudeSubscription:
            return L10n.t("Claude aboneliğin, ayrı anahtar gerekmez",
                          "Your Claude subscription, no separate key needed")
        case .chatGPTSubscription:
            return L10n.t("ChatGPT aboneliğin, ayrı anahtar gerekmez",
                          "Your ChatGPT subscription, no separate key needed")
        }
    }

    /// Bu sürümde uygulanmış mı. Seçilebilirlik buna bağlıdır.
    var isAvailable: Bool { true }
}

extension BrainKind {
    /// Bu türün beyin yetenekleri. Beyin kurulmadan, kimlik bilgisi okunmadan söylenebilir;
    /// arayüz ve izleme döngüsü buna göre davranır.
    var capabilities: BrainCapabilities {
        switch self {
        case .claudeAPI, .openAIAPI:
            return BrainCapabilities(supportsImages: true, reportsUsage: true, suitableForAutoWatch: true)
        case .deepSeekAPI:
            // DeepSeek Chat Completions görsel girdi almaz; metin ve otomatik izleme çalışır.
            return BrainCapabilities(supportsImages: false, reportsUsage: true, suitableForAutoWatch: true)
        case .claudeSubscription:
            // Süreç artık kalıcı olsa da otomatik izleme bu sürümde kapalı; ayrı bir karar (#7
            // kapsamı dışında bırakıldı).
            return BrainCapabilities(supportsImages: true, reportsUsage: false, suitableForAutoWatch: false)
        case .chatGPTSubscription:
            return BrainCapabilities(supportsImages: true, reportsUsage: false, suitableForAutoWatch: false)
        }
    }
}

/// Asistanın yanıt ürettiği yol. Claude API bunun ilk uygulamasıdır.
protocol Brain {
    var kind: BrainKind { get }
    var capabilities: BrainCapabilities { get }
    func stream(_ request: BrainRequest) -> AsyncThrowingStream<BrainEvent, Error>
    /// Anahtar/oturum durumunu söyler. Ağ çağrısı yapmaz.
    func status() async -> BrainStatus
    /// Bağlantıyı küçük bir istekle dener. Başarılıysa nil, değilse okunur hata döner.
    func test(model: ClaudeModel) async -> String?
}

/// Mevcut Claude Messages API yolunun `Brain` uyarlaması.
struct ClaudeAPIBrain: Brain {
    var apiKey: String
    var model: ClaudeModel

    let kind: BrainKind = .claudeAPI
    let capabilities = BrainKind.claudeAPI.capabilities

    func stream(_ request: BrainRequest) -> AsyncThrowingStream<BrainEvent, Error> {
        // Sağlayıcıya özgü ayrıntı burada kalır: istek modeliyle istemci kurulur.
        let client = ClaudeClient(apiKey: apiKey, model: request.model)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await event in client.stream(system: request.system,
                                                         messages: request.messages,
                                                         effort: request.effort,
                                                         maxTokens: request.maxTokens) {
                        switch event {
                        case let .text(text): continuation.yield(.text(text))
                        case let .usage(usage): continuation.yield(.usage(usage))
                        case let .finished(stopReason): continuation.yield(.finished(stopReason: stopReason))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Anahtarın varlığını söyler; yerel depo dışında hiçbir yere bakmaz ve ağ çağrısı yapmaz.
    func status() async -> BrainStatus {
        apiKey.isEmpty ? .missingCredential("Anahtar girilmemiş") : .ready
    }

    func test(model: ClaudeModel) async -> String? {
        await ClaudeClient(apiKey: apiKey, model: model).ping()
    }
}

/// Kullanıcının Mac'inde kurulu Claude Code CLI'ını kendi aboneliğiyle çalıştıran uyarlama.
/// API anahtarı gerekmez; Ghostlens oturum bilgilerini okumaz, saklamaz, taşımaz.
/// İstekler önce ısıtılmış kalıcı oturuma gider; oturum kullanılamazsa tek seferlik yola düşülür.
struct ClaudeCodeBrain: Brain {
    var model: ClaudeModel

    let kind: BrainKind = .claudeSubscription
    // Görseller satır içi gider; abonelikte token/maliyet Ghostlens'e raporlanmaz.
    let capabilities = BrainKind.claudeSubscription.capabilities

    func stream(_ request: BrainRequest) -> AsyncThrowingStream<BrainEvent, Error> {
        let configuration = ClaudeCodeSession.Configuration(system: request.system,
                                                            model: request.model,
                                                            effort: request.effort)
        return AsyncThrowingStream { continuation in
            let task = Task {
                var emittedText = false
                do {
                    for try await event in ClaudeCodeSession.shared.stream(configuration: configuration,
                                                                           messages: request.messages) {
                        if case .text(_) = event { emittedText = true }
                        continuation.yield(Self.brainEvent(event))
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch {
                    if Task.isCancelled {
                        continuation.finish(throwing: CancellationError())
                        return
                    }
                    // Yarım kalmış yanıtı tekrar göndermek metni iki kez yazdırır; yalnızca hiç
                    // metin gelmeden düşen istek tek seferlik yola devredilir. Süreç ölmüşse
                    // oturum zaten "ölü" işaretlendi; sonraki istek yeni süreç başlatır.
                    let sessionError = error as? ClaudeCodeSession.SessionError
                    guard !emittedText, sessionError?.allowsOneShotFallback == true else {
                        continuation.finish(throwing: error)
                        return
                    }
                    Log.write("claude code: oturum kullanılamadı (\(error.localizedDescription)), tek seferlik yola düşülüyor")
                    do {
                        let client = ClaudeCodeClient(model: request.model)
                        for try await event in client.stream(system: request.system,
                                                             messages: request.messages,
                                                             effort: request.effort) {
                            continuation.yield(Self.brainEvent(event))
                        }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// İki akış olayı türü aynı şeyi taşır; sağlayıcı ayrıntısı `BrainEvent`e çevrilir.
    private static func brainEvent(_ event: ClaudeCodeClient.Event) -> BrainEvent {
        switch event {
        case let .text(text): return .text(text)
        case let .usage(usage): return .usage(usage)
        case let .finished(stopReason): return .finished(stopReason: stopReason)
        }
    }

    /// Kurulu CLI'ın giriş durumunu sorar; oturum dosyaları okunmaz.
    func status() async -> BrainStatus {
        guard ClaudeCodeClient.executableURL != nil else {
            return .notInstalled(L10n.t("Kurulu değil", "Not installed"))
        }
        switch await ClaudeCodeClient.signInState() {
        case .signedIn:
            return .ready
        case .notSignedIn:
            return .notSignedIn(L10n.t("Giriş yapılmadı", "Not signed in"))
        case .unknown:
            // `claude auth status` bu CLI sürümünde tanınmadı (Mac'te doğrulanacak).
            return .unavailable(L10n.t("Giriş durumu okunamadı", "Couldn't read sign-in status"))
        }
    }

    func test(model: ClaudeModel) async -> String? {
        guard ClaudeCodeClient.executableURL != nil else {
            return ClaudeCodeClient.ClientError.notInstalled.errorDescription
        }
        do {
            for try await _ in ClaudeCodeClient(model: model).stream(
                system: "Yalnızca 'tamam' yaz.",
                messages: [["role": "user", "content": "ping"]],
                effort: "low") {}
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

/// Mac'te kurulu resmî OpenAI Codex CLI'ını kullanıcının ChatGPT aboneliğiyle çalıştıran beyin.
/// Ghostlens oturum/token dosyalarını okumaz; giriş CLI'ın kendi kayıtlı oturumunda kalır.
struct CodexBrain: Brain {
    let kind: BrainKind = .chatGPTSubscription
    let capabilities = BrainKind.chatGPTSubscription.capabilities

    func stream(_ request: BrainRequest) -> AsyncThrowingStream<BrainEvent, Error> {
        let client = CodexClient()
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await event in client.stream(system: request.system, messages: request.messages) {
                        switch event {
                        case let .text(text): continuation.yield(.text(text))
                        case let .finished(stopReason): continuation.yield(.finished(stopReason: stopReason))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Kurulu ve oturum açık mı. Yalnızca `codex login status` çalıştırılır; dosya okunmaz.
    func status() async -> BrainStatus {
        guard let executable = CodexClient.executableURL() else {
            return .notInstalled(L10n.t("Kurulu değil", "Not installed"))
        }
        return await CodexClient.loginStatus(executable: executable)
    }

    /// Kısa bir istekle girişi ve çalışmayı dener. Model kullanılmaz: Codex kendi varsayılanını seçer.
    func test(model: ClaudeModel) async -> String? {
        let request = BrainRequest(system: "",
                                   messages: [["role": "user", "content": [Content.text("Yalnızca 'tamam' yaz.")]]],
                                   effort: "low", model: model)
        do {
            for try await _ in stream(request) {}
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

/// OpenAI Chat Completions yolunun `Brain` uyarlaması.
struct OpenAIAPIBrain: Brain {
    var apiKey: String
    var model: String

    let kind: BrainKind = .openAIAPI
    let capabilities = BrainKind.openAIAPI.capabilities

    func stream(_ request: BrainRequest) -> AsyncThrowingStream<BrainEvent, Error> {
        let client = OpenAIClient(baseURL: OpenAIClient.openAIBaseURL, providerName: "OpenAI",
                                  apiKey: apiKey, model: model)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    // `request.effort` Chat Completions'ta karşılığı olmadığı için kullanılmaz.
                    for try await event in client.stream(system: request.system,
                                                         messages: request.messages,
                                                         maxTokens: request.maxTokens) {
                        switch event {
                        case let .text(text): continuation.yield(.text(text))
                        case let .usage(usage): continuation.yield(.usage(usage))
                        case let .finished(stopReason): continuation.yield(.finished(stopReason: stopReason))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Anahtarın varlığını söyler; yerel depo dışında hiçbir yere bakmaz ve ağ çağrısı yapmaz.
    func status() async -> BrainStatus {
        apiKey.isEmpty ? .missingCredential("Anahtar girilmemiş") : .ready
    }

    /// `model` parametresi `Brain` protokolünden gelir; OpenAI kendi model kimliğini kullanır.
    func test(model _: ClaudeModel) async -> String? {
        await OpenAIClient(baseURL: OpenAIClient.openAIBaseURL, providerName: "OpenAI",
                           apiKey: apiKey, model: self.model).ping()
    }
}

/// DeepSeek'in OpenAI uyumlu Chat Completions yolunun `Brain` uyarlaması.
/// Aynı `OpenAIClient` kullanılır; yalnızca temel adres ve model kimliği değişir.
/// Görsel gönderilmez; önceki turlar metin olarak çevrilir.
struct DeepSeekAPIBrain: Brain {
    var apiKey: String
    var model: String

    let kind: BrainKind = .deepSeekAPI
    let capabilities = BrainKind.deepSeekAPI.capabilities

    func stream(_ request: BrainRequest) -> AsyncThrowingStream<BrainEvent, Error> {
        let client = OpenAIClient(baseURL: OpenAIClient.deepSeekBaseURL, providerName: "DeepSeek",
                                  apiKey: apiKey, model: model, maxTokensField: "max_tokens")
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    // `request.effort` Chat Completions'ta karşılığı olmadığı için kullanılmaz.
                    // DeepSeek çıkışı en fazla 8K token; daha büyük değer isteği reddettirebilir.
                    for try await event in client.stream(system: request.system,
                                                         messages: request.messages,
                                                         maxTokens: min(request.maxTokens, 8192),
                                                         supportsImages: false) {
                        switch event {
                        case let .text(text): continuation.yield(.text(text))
                        case let .usage(usage): continuation.yield(.usage(usage))
                        case let .finished(stopReason): continuation.yield(.finished(stopReason: stopReason))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Anahtarın varlığını söyler; yerel depo dışında hiçbir yere bakmaz ve ağ çağrısı yapmaz.
    func status() async -> BrainStatus {
        apiKey.isEmpty ? .missingCredential("Anahtar girilmemiş") : .ready
    }

    /// `model` parametresi `Brain` protokolünden gelir; DeepSeek kendi model kimliğini kullanır.
    func test(model _: ClaudeModel) async -> String? {
        await OpenAIClient(baseURL: OpenAIClient.deepSeekBaseURL, providerName: "DeepSeek",
                           apiKey: apiKey, model: self.model, maxTokensField: "max_tokens").ping()
    }
}

/// Seçilen türü somut beyne çevirir. Henüz uygulanmamış türler için nil döner.
enum BrainFactory {
    static func make(_ kind: BrainKind, settings: AppSettings) -> Brain? {
        switch kind {
        case .claudeAPI:
            return ClaudeAPIBrain(apiKey: settings.apiKey, model: settings.model)
        case .openAIAPI:
            return OpenAIAPIBrain(apiKey: settings.openAIKey, model: settings.resolvedOpenAIModel)
        case .deepSeekAPI:
            return DeepSeekAPIBrain(apiKey: settings.deepSeekKey, model: settings.resolvedDeepSeekModel)
        case .claudeSubscription:
            return ClaudeCodeBrain(model: settings.model)
        case .chatGPTSubscription:
            return CodexBrain()
        }
    }
}
