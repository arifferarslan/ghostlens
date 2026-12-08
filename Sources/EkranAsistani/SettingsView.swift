import AppKit
import SwiftUI

/// macOS'un standart ayar penceresi: üstte araç çubuğu sekmeleri, her sekmede gruplu form.
/// Değişiklikler anında uygulanır (Sistem Ayarları gibi; Kaydet/Tamam düğmesi yok).
enum SettingsPane: CaseIterable {
    case general, ai, watching, privacy, about

    var title: String {
        switch self {
        case .general: return L10n.t("Genel", "General")
        case .ai: return L10n.t("Yapay Zekâ", "AI")
        case .watching: return L10n.t("Ekranı Okuma", "Screen Reading")
        case .privacy: return L10n.t("Gizlilik", "Privacy")
        case .about: return L10n.t("Hakkında", "About")
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .ai: return "sparkles"
        case .watching: return "eye"
        case .privacy: return "hand.raised"
        case .about: return "info.circle"
        }
    }

    @MainActor @ViewBuilder
    func view(onOpenFeedback: (() -> Void)? = nil) -> some View {
        switch self {
        case .general: GeneralPane()
        case .ai: AIPane()
        case .watching: WatchingPane()
        case .privacy: PrivacyPane()
        case .about: AboutPane(onOpenFeedback: onOpenFeedback)
        }
    }

    @MainActor
    static func makeController(onOpenFeedback: (() -> Void)? = nil) -> NSTabViewController {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        for pane in allCases {
            let hosting = NSHostingController(rootView: pane.view(onOpenFeedback: onOpenFeedback)
                .frame(width: 540, height: 520)
                .tint(Theme.violet))
            hosting.title = pane.title // pencere başlığı seçili sekmenin adını alır
            let item = NSTabViewItem(viewController: hosting)
            item.label = pane.title
            item.image = NSImage(systemSymbolName: pane.icon, accessibilityDescription: pane.title)
            tabs.addTabViewItem(item)
        }
        return tabs
    }

    @MainActor
    static func updateTitles(in controller: NSTabViewController) {
        for (pane, item) in zip(allCases, controller.tabViewItems) {
            item.label = pane.title
            item.viewController?.title = pane.title
            item.image = NSImage(systemSymbolName: pane.icon, accessibilityDescription: pane.title)
        }
    }
}

// MARK: - Genel

private struct GeneralPane: View {
    @ObservedObject var settings = AppSettings.shared

    private func t(_ tr: String, _ en: String) -> String {
        L10n.t(tr, en, language: settings.language)
    }

    var body: some View {
        Form {
            Section(t("Dil / Language", "Language / Dil")) {
                Picker(selection: $settings.language) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                } label: {
                    RowLabel(
                        t("Arayüz dili", "Interface language"),
                        t("Uygulama menüleri, panel ve ayarlar anında seçili dile geçer.",
                          "Menus, panel, and settings switch to the chosen language immediately.")
                    )
                }
            }

            Section(t("Panel", "Panel")) {
                LabeledContent {
                    HStack {
                        Slider(value: $settings.panelOpacity, in: 0.5...1)
                            .frame(width: 180)
                        Text(settings.language == .tr
                             ? "%\(Int(settings.panelOpacity * 100))"
                             : "\(Int(settings.panelOpacity * 100))%")
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                } label: {
                    RowLabel(
                        t("Opaklık", "Opacity"),
                        t("Panel ne kadar saydam olsun. Açık panelde hemen görünür.",
                          "How translucent the panel should be. Updates live while open.")
                    )
                }
            }

            Section(t("Güncellemeler", "Updates")) {
                LabeledContent {
                    Button(t("Güncellemeleri Denetle", "Check for Updates")) {
                        UpdateService.shared.checkForUpdates()
                    }
                    .buttonStyle(.borderedProminent)
                } label: {
                    let ver = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
                    RowLabel(
                        t("Ghostlens \(ver)", "Ghostlens \(ver)"),
                        t("Açılışta ve saatlik aralıklarla otomatik denetlenir.",
                          "Automatically checked on launch and every hour.")
                    )
                }
            }

            Section {
                ShortcutRow(keys: ["⌘", "⇧", "2"], text: t("Alan seç ve izlemeye başla", "Select region and start watching"))
                ShortcutRow(keys: ["⌘", "⇧", "1"], text: t("Paneli göster / gizle", "Show / hide panel"))
                ShortcutRow(keys: ["⌃", "⌘", "⇧", "4"], text: t("Görüntüyü panoya al (oturum sürerken yorumlanır)",
                                                                 "Copy screenshot to clipboard (analyzed during session)"))
                ShortcutRow(keys: ["Fn", "Fn"], text: t("Sesli yaz (macOS dikte)", "Dictate with voice (macOS)"))
                ShortcutRow(keys: ["↩"], text: t("Alan seçerken: aktif pencereyi izle", "While selecting: watch active window"))
                ShortcutRow(keys: ["Esc"], text: t("Alan seçimini iptal et", "Cancel region selection"))
            } header: {
                Text(t("Klavye kısayolları", "Keyboard shortcuts"))
            } footer: {
                FooterText(t("Kısayollar her uygulamanın içinden çalışır.",
                             "Shortcuts work globally from any application."))
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Yapay zekâ

private struct AIPane: View {
    @ObservedObject var settings = AppSettings.shared

    enum KeyState: Equatable {
        case unknown, testing, ok, failed(String)
    }

    @State private var editing = false
    @State private var draft = ""
    @State private var keyState: KeyState = .unknown
    /// Abonelik CLI'larının kurulum/giriş akışları; durum değişince üstteki liste tazelenir.
    @ObservedObject private var claudeSetup = CLISetup.claude
    @ObservedObject private var codexSetup = CLISetup.codex
    @State private var openAIEditing = false
    @State private var openAIDraft = ""
    @State private var openAIKeyState: KeyState = .unknown
    @State private var deepSeekEditing = false
    @State private var deepSeekDraft = ""
    @State private var deepSeekKeyState: KeyState = .unknown
    /// DeepSeek `/models` yanıtı. Sabit liste yok; boşken model serbest metin olarak düzenlenir.
    @State private var deepSeekModels: [String] = []
    @State private var deepSeekModelsState: KeyState = .unknown
    /// Her beynin o anki durumu; açılışta ve anahtar değişince tazelenir.
    @State private var statuses: [BrainKind: BrainStatus] = [:]

    private func t(_ tr: String, _ en: String) -> String {
        L10n.t(tr, en, language: settings.language)
    }

    var body: some View {
        Form {
            Section {
                Picker(selection: $settings.brainKind) {
                    ForEach(BrainKind.allCases) { kind in
                        Text(kind.isAvailable ? kind.name : "\(kind.name) \(t("(yakında)", "(soon)"))")
                            .disabled(!kind.isAvailable)
                            .tag(kind)
                    }
                } label: {
                    RowLabel(t("Beyin", "Brain"), settings.brainKind.detail)
                }
                .onChange(of: settings.brainKind) {
                    // Picker öğesindeki disabled'ı yok sayan sürümlere karşı seçimi burada da doğrula.
                    if !settings.brainKind.isAvailable { settings.brainKind = .claudeAPI }
                    // Beyin değişince kalıcı Claude Code süreci kapansın; yenisi ilk istekte başlar.
                    Task { await ClaudeCodeSession.shared.close(reason: "beyin değişti") }
                    deepSeekKeyState = .unknown
                    refreshStatuses()
                    if settings.brainKind == .deepSeekAPI { loadDeepSeekModelsIfNeeded() }
                }
            } header: {
                Text(t("Beyin", "Brain"))
            } footer: {
                switch settings.brainKind {
                case .claudeAPI:
                    FooterText(t("Cevaplar kendi Anthropic API anahtarınla üretilir; kullanım ücreti Anthropic hesabına yansır.",
                                 "Replies use your own Anthropic API key; usage is billed to your Anthropic account."))
                case .openAIAPI:
                    FooterText(t("Cevaplar kendi OpenAI API anahtarınla üretilir; kullanım ücreti OpenAI hesabına yansır.",
                                 "Replies use your own OpenAI API key; usage is billed to your OpenAI account."))
                case .claudeSubscription:
                    FooterText(t("Cevaplar resmî Claude Code CLI üzerinden mevcut aboneliğinden üretilir; ayrı API anahtarı gerekmez. CLI üzerinden çalıştığı için yanıtlar doğrudan API'ye göre birkaç saniye daha geç başlayabilir.",
                                 "Replies use your Claude subscription via the official Claude Code CLI; no API key needed. Because it runs through the CLI, replies may start a few seconds slower than direct API."))
                case .chatGPTSubscription:
                    FooterText(t("Cevaplar resmî Codex CLI üzerinden mevcut aboneliğinden üretilir; ayrı API anahtarı gerekmez. CLI üzerinden çalıştığı için yanıtlar doğrudan API'ye göre birkaç saniye daha geç başlayabilir.",
                                 "Replies use your ChatGPT subscription via the official Codex CLI; no API key needed. Because it runs through the CLI, replies may start a few seconds slower than direct API."))
                case .deepSeekAPI:
                    FooterText(t("Cevaplar kendi DeepSeek API anahtarınla üretilir. Ekrandan okunan metin DeepSeek sunucularına (Çin) gider; görseller gönderilmez.",
                                 "Replies use your own DeepSeek API key. On-screen text is sent to DeepSeek servers (China); images are never sent."))
                }
            }

            if settings.brainKind == .chatGPTSubscription {
                CLIConnectSection(setup: CLISetup.codex)
            }

            if settings.brainKind == .claudeSubscription {
                CLIConnectSection(setup: CLISetup.claude)
            }

            // Anahtar bölümü yalnızca API anahtarıyla çalışan beyinlerde görünür; abonelikler
            // kendi kayıtlı girişlerini kullanır.
            if settings.brainKind == .claudeAPI || settings.brainKind == .openAIAPI
                || settings.brainKind == .deepSeekAPI {
                Section {
                    switch settings.brainKind {
                    case .openAIAPI:
                        if settings.openAIKey.isEmpty || openAIEditing {
                            openAIKeyEditor
                        } else {
                            openAISavedKeyRow
                        }
                    case .deepSeekAPI:
                        if settings.deepSeekKey.isEmpty || deepSeekEditing {
                            deepSeekKeyEditor
                        } else {
                            deepSeekSavedKeyRow
                        }
                    default:
                        if settings.apiKey.isEmpty || editing {
                            keyEditor
                        } else {
                            savedKeyRow
                        }
                    }
                } header: {
                    Text(keySectionTitle)
                } footer: {
                    FooterText(keySectionFooter)
                }
            }

            Section {
                if settings.brainKind == .openAIAPI {
                    LabeledContent {
                        TextField("Model", text: $settings.openAIModel,
                                  prompt: Text(AppSettings.defaultOpenAIModel))
                            .font(.system(size: 12, design: .monospaced))
                            .multilineTextAlignment(.trailing)
                            .frame(width: 200)
                    } label: {
                        RowLabel("Model",
                                 t("OpenAI model kimliği. Hem sorular hem otomatik kontrol bu modeli kullanır.",
                                   "OpenAI model ID. Used for both questions and auto-watch checks."))
                    }
                    .onChange(of: settings.openAIModel) { openAIKeyState = .unknown }
                } else if settings.brainKind == .deepSeekAPI {
                    deepSeekModelRow
                } else {
                    Picker(selection: $settings.model) {
                        ForEach(ClaudeModel.allCases) { model in
                            Text(model == .opus ? "\(model.name) \(t("(önerilen)", "(recommended)"))" : model.name).tag(model)
                        }
                    } label: {
                        RowLabel("Model", settings.model.detail)
                    }
                    .onChange(of: settings.model) {
                        keyState = .unknown
                    }

                    Picker(selection: $settings.autoModel) {
                        ForEach(ClaudeModel.allCases) { model in
                            Text(model == .haiku ? "\(model.name) \(t("(önerilen)", "(recommended)"))" : model.name).tag(model)
                        }
                    } label: {
                        RowLabel(t("Otomatik kontrol modeli", "Auto-watch model"),
                                 t("Otomatik izle bu modelle bakar. Kontrollerin çoğu sessiz biter; ucuz model yeterli.",
                                   "Auto-watch inspects screens with this model. Most checks stay silent, so a fast model is ideal."))
                    }
                }
            } header: {
                Text("Model")
            } footer: {
                switch settings.brainKind {
                case .openAIAPI:
                    FooterText(t("Model kimliğini OpenAI panelindeki güncel ada göre düzenleyebilirsin. Otomatik kontrol için ayrı model yok; tüm istekler bu modelle yapılır.",
                                 "Edit the model ID to match your OpenAI dashboard. All requests including auto-watch use this model."))
                case .deepSeekAPI:
                    FooterText(t("Model listesi DeepSeek `/models` adresinden alınır; varsayılan genel sohbet modeli \(AppSettings.defaultDeepSeekModel). Otomatik kontrol de aynı modeli kullanır.",
                                 "Models are fetched from DeepSeek `/models`; default chat model is \(AppSettings.defaultDeepSeekModel). Auto-watch uses the same model."))
                case .chatGPTSubscription:
                    FooterText(t("ChatGPT aboneliğinde Codex kendi varsayılan modelini kullanır; buradaki seçim yalnızca Claude için geçerlidir.",
                                 "With a ChatGPT subscription, Codex uses its own default model; this picker only applies to Claude."))
                default:
                    FooterText(t("Sorduğun sorular üstteki modelle cevaplanır. Talimat ve sohbet geçmişi önbelleğe alınır; tekrar gönderildiğinde yaklaşık onda bir fiyatına okunur.",
                                 "Your questions use the top model. Instructions and history are cached and read at ~10x lower cost."))
                }
            }

            // Genel bakış en altta: önce seçilen beyin kurulur/bağlanır, diğerleri sonra görünür.
            Section {
                ForEach(BrainKind.allCases) { kind in
                    BrainStatusRow(kind: kind, status: statuses[kind])
                }
            } header: {
                Text(t("Tüm beyinler", "All brains"))
            }
        }
        .formStyle(.grouped)
        .onAppear {
            refreshStatuses()
            loadDeepSeekModelsIfNeeded()
        }
        .onChange(of: claudeSetup.phase) { _, phase in
            if !phase.isBusy { refreshStatuses() }
        }
        .onChange(of: codexSetup.phase) { _, phase in
            if !phase.isBusy { refreshStatuses() }
        }
    }

    /// Durum sorgusu ağ çağrısı yapmaz; yalnızca anahtarın varlığına bakar.
    private func refreshStatuses() {
        let settings = self.settings
        Task { @MainActor in
            var updated: [BrainKind: BrainStatus] = [:]
            for kind in BrainKind.allCases {
                guard let brain = BrainFactory.make(kind, settings: settings) else { continue }
                updated[kind] = await brain.status()
            }
            statuses = updated
        }
    }

    private var keySectionTitle: String {
        switch settings.brainKind {
        case .openAIAPI: return t("OpenAI API anahtarı", "OpenAI API key")
        case .deepSeekAPI: return t("DeepSeek API anahtarı", "DeepSeek API key")
        default: return t("Claude API anahtarı", "Claude API key")
        }
    }

    private var keySectionFooter: String {
        switch settings.brainKind {
        case .deepSeekAPI:
            return t("Anahtar yalnızca bu Mac'te, şifreli olarak saklanır. Ekrandan okunan metin DeepSeek sunucularına (Çin) gider; görseller gönderilmez.",
                     "Stored encrypted on this Mac only. On-screen text is sent to DeepSeek servers (China); images are never sent.")
        default:
            return t("Asistanın cevap verebilmesi için gerekli. Anahtar yalnızca bu Mac'te, şifreli olarak saklanır.",
                     "Required for replies. Your key is stored encrypted on this Mac only.")
        }
    }

    private var savedKeyRow: some View {
        Group {
            LabeledContent {
                keyStatusView(keyState)
            } label: {
                Label(masked(settings.apiKey), systemImage: "key.fill")
                    .font(.system(size: 12, design: .monospaced))
            }
            HStack {
                Button(t("Bağlantıyı test et", "Test connection")) { test(settings.apiKey) }
                    .disabled(keyState == .testing)
                Button(t("Değiştir…", "Change…")) {
                    draft = ""
                    editing = true
                }
                Spacer()
                Button(t("Kaldır", "Remove"), role: .destructive) {
                    settings.apiKey = ""
                    keyState = .unknown
                    refreshStatuses()
                }
            }
            if case let .failed(message) = keyState {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
    }

    private var keyEditor: some View {
        Group {
            SecureField(t("Anahtar", "Key"), text: $draft, prompt: Text("sk-ant-…"))
                .font(.system(size: 12, design: .monospaced))
                .onSubmit(save)
            HStack {
                Link(t("Anahtar nereden alınır?", "Where to get a key?"),
                     destination: URL(string: "https://console.anthropic.com/settings/keys")!)
                Spacer()
                if editing && !settings.apiKey.isEmpty {
                    Button(t("Vazgeç", "Cancel")) { editing = false }
                }
                Button(t("Kaydet ve test et", "Save & test"), action: save)
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var openAISavedKeyRow: some View {
        Group {
            LabeledContent {
                keyStatusView(openAIKeyState)
            } label: {
                Label(masked(settings.openAIKey), systemImage: "key.fill")
                    .font(.system(size: 12, design: .monospaced))
            }
            HStack {
                Button(t("Bağlantıyı test et", "Test connection")) { testOpenAI(settings.openAIKey) }
                    .disabled(openAIKeyState == .testing)
                Button(t("Değiştir…", "Change…")) {
                    openAIDraft = ""
                    openAIEditing = true
                }
                Spacer()
                Button(t("Kaldır", "Remove"), role: .destructive) {
                    settings.openAIKey = ""
                    openAIKeyState = .unknown
                    refreshStatuses()
                }
            }
            if case let .failed(message) = openAIKeyState {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
    }

    private var openAIKeyEditor: some View {
        Group {
            SecureField(t("Anahtar", "Key"), text: $openAIDraft, prompt: Text("sk-…"))
                .font(.system(size: 12, design: .monospaced))
                .onSubmit(saveOpenAI)
            HStack {
                Link(t("Anahtar nereden alınır?", "Where to get a key?"),
                     destination: URL(string: "https://platform.openai.com/api-keys")!)
                Spacer()
                if openAIEditing && !settings.openAIKey.isEmpty {
                    Button(t("Vazgeç", "Cancel")) { openAIEditing = false }
                }
                Button(t("Kaydet ve test et", "Save & test"), action: saveOpenAI)
                    .buttonStyle(.borderedProminent)
                    .disabled(openAIDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var deepSeekSavedKeyRow: some View {
        Group {
            LabeledContent {
                keyStatusView(deepSeekKeyState)
            } label: {
                Label(masked(settings.deepSeekKey), systemImage: "key.fill")
                    .font(.system(size: 12, design: .monospaced))
            }
            HStack {
                Button(t("Bağlantıyı test et", "Test connection")) { testDeepSeek(settings.deepSeekKey) }
                    .disabled(deepSeekKeyState == .testing)
                Button(t("Değiştir…", "Change…")) {
                    deepSeekDraft = ""
                    deepSeekEditing = true
                }
                Spacer()
                Button(t("Kaldır", "Remove"), role: .destructive) {
                    settings.deepSeekKey = ""
                    deepSeekKeyState = .unknown
                    deepSeekModels = []
                    deepSeekModelsState = .unknown
                    refreshStatuses()
                }
            }
            if case let .failed(message) = deepSeekKeyState {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
    }

    private var deepSeekKeyEditor: some View {
        Group {
            SecureField(t("Anahtar", "Key"), text: $deepSeekDraft, prompt: Text("sk-…"))
                .font(.system(size: 12, design: .monospaced))
                .onSubmit(saveDeepSeek)
            HStack {
                Link(t("Anahtar nereden alınır?", "Where to get a key?"),
                     destination: URL(string: "https://platform.deepseek.com/api_keys")!)
                Spacer()
                if deepSeekEditing && !settings.deepSeekKey.isEmpty {
                    Button(t("Vazgeç", "Cancel")) { deepSeekEditing = false }
                }
                Button(t("Kaydet ve test et", "Save & test"), action: saveDeepSeek)
                    .buttonStyle(.borderedProminent)
                    .disabled(deepSeekDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    /// DeepSeek modeli: liste `/models`ten geldiyse seçilir, gelmediyse serbest metin.
    /// Seçili model listede yoksa (ör. özel bir ad) yine de seçenek olarak korunur.
    private var deepSeekModelRow: some View {
        Group {
            LabeledContent {
                HStack(spacing: 6) {
                    if deepSeekModels.isEmpty {
                        TextField("Model", text: $settings.deepSeekModel,
                                  prompt: Text(AppSettings.defaultDeepSeekModel))
                            .font(.system(size: 12, design: .monospaced))
                            .multilineTextAlignment(.trailing)
                            .frame(width: 190)
                    } else {
                        Picker("", selection: $settings.deepSeekModel) {
                            ForEach(deepSeekModelOptions, id: \.self) { id in
                                Text(id).tag(id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 190)
                    }
                    Button {
                        loadDeepSeekModels()
                    } label: {
                        if deepSeekModelsState == .testing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.borderless)
                    .disabled(deepSeekModelsState == .testing || !settings.hasDeepSeekKey)
                    .help(t("Model listesini DeepSeek /models adresinden yenile",
                            "Refresh model list from DeepSeek /models"))
                }
            } label: {
                RowLabel("Model",
                         t("DeepSeek model kimliği. Liste sunucudan alınır; varsayılan genel sohbet modeli.",
                           "DeepSeek model ID. Fetched from server; defaults to general chat model."))
            }
            .onChange(of: settings.deepSeekModel) { deepSeekKeyState = .unknown }
            if case let .failed(message) = deepSeekModelsState {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
    }

    private var deepSeekModelOptions: [String] {
        var options = deepSeekModels
        let current = settings.resolvedDeepSeekModel
        if !options.contains(current) { options.insert(current, at: 0) }
        return options
    }

    /// Yalnızca DeepSeek seçili ve anahtar kayıtlıysa ve liste daha önce alınmadıysa getirir.
    private func loadDeepSeekModelsIfNeeded() {
        guard settings.brainKind == .deepSeekAPI, settings.hasDeepSeekKey,
              deepSeekModels.isEmpty else { return }
        loadDeepSeekModels()
    }

    /// `GET /models` ile model listesini tazeler. Sabit model listesi tutulmaz.
    private func loadDeepSeekModels() {
        guard settings.hasDeepSeekKey else { return }
        deepSeekModelsState = .testing
        let client = OpenAIClient(baseURL: OpenAIClient.deepSeekBaseURL, providerName: "DeepSeek",
                                  apiKey: settings.deepSeekKey, model: settings.resolvedDeepSeekModel)
        Task { @MainActor in
            do {
                let models = try await client.models()
                deepSeekModels = models
                deepSeekModelsState = .unknown
                // Boşalan alan seçili Picker'da görünsün diye varsayılana oturt.
                if settings.deepSeekModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    settings.deepSeekModel = AppSettings.defaultDeepSeekModel
                }
            } catch {
                deepSeekModelsState = .failed(error.localizedDescription)
            }
        }
    }

    @ViewBuilder
    private func keyStatusView(_ state: KeyState) -> some View {
        switch state {
        case .unknown:
            StatusBadge(state: .neutral, text: t("Kayıtlı", "Saved"))
        case .testing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(t("Test ediliyor…", "Testing…")).foregroundStyle(.secondary)
            }
        case .ok:
            StatusBadge(state: .ok, text: t("Çalışıyor", "Working"))
        case .failed:
            StatusBadge(state: .bad, text: t("Hata", "Error"))
        }
    }

    private func save() {
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        settings.apiKey = key
        draft = ""
        editing = false
        test(key)
    }

    private func test(_ key: String) {
        keyState = .testing
        let model = settings.model
        Task { @MainActor in
            keyState = await ClaudeAPIBrain(apiKey: key, model: model).test(model: model)
                .map { .failed($0) } ?? .ok
            refreshStatuses()
        }
    }

    private func saveOpenAI() {
        let key = openAIDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        settings.openAIKey = key
        openAIDraft = ""
        openAIEditing = false
        testOpenAI(key)
    }

    private func testOpenAI(_ key: String) {
        openAIKeyState = .testing
        let brain = OpenAIAPIBrain(apiKey: key, model: settings.resolvedOpenAIModel)
        Task { @MainActor in
            // Protokoldeki `model` parametresi Claude içindir; OpenAI beyni kendi modelini kullanır.
            openAIKeyState = await brain.test(model: settings.model)
                .map { .failed($0) } ?? .ok
            refreshStatuses()
        }
    }

    private func saveDeepSeek() {
        let key = deepSeekDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        settings.deepSeekKey = key
        deepSeekDraft = ""
        deepSeekEditing = false
        testDeepSeek(key)
    }

    private func testDeepSeek(_ key: String) {
        deepSeekKeyState = .testing
        let brain = DeepSeekAPIBrain(apiKey: key, model: settings.resolvedDeepSeekModel)
        Task { @MainActor in
            // Protokoldeki `model` parametresi Claude içindir; DeepSeek beyni kendi modelini kullanır.
            deepSeekKeyState = await brain.test(model: settings.model)
                .map { .failed($0) } ?? .ok
            refreshStatuses()
            if deepSeekKeyState == .ok { loadDeepSeekModels() }
        }
    }

    private func masked(_ key: String) -> String {
        guard key.count > 14 else { return String(repeating: "•", count: key.count) }
        return key.prefix(10) + String(repeating: "•", count: 8) + key.suffix(4)
    }
}

// MARK: - Ekranı okuma

private struct WatchingPane: View {
    @ObservedObject var settings = AppSettings.shared
    @State private var hasPermission = AppSettings.shared.captureMode.hasPermission

    private func t(_ tr: String, _ en: String) -> String {
        L10n.t(tr, en, language: settings.language)
    }

    var body: some View {
        Form {
            Section {
                Picker(selection: $settings.captureMode) {
                    ForEach(CaptureMode.allCases) { mode in
                        Text(mode == .text ? "\(mode.title) \(t("(önerilen)", "(recommended)"))" : mode.title).tag(mode)
                    }
                } label: {
                    RowLabel(t("Yöntem", "Method"), settings.captureMode.detail)
                }
                .onChange(of: settings.captureMode) { hasPermission = settings.captureMode.hasPermission }

                LabeledContent {
                    if hasPermission {
                        StatusBadge(state: .ok, text: t("İzin verildi", "Granted"))
                    } else {
                        HStack(spacing: 8) {
                            Button(t("İzin ver…", "Grant permission…")) {
                                settings.captureMode.requestAndOpenPermissionSettings()
                            }
                            .buttonStyle(.borderedProminent)
                            Button(t("Yeniden Başlat", "Relaunch")) {
                                AppRelauncher.relaunch()
                            }
                            .help(t("İzni açtığın hâlde durum değişmediyse uygulamayı yeniden başlat.",
                                    "Relaunch the app if status didn't update after enabling permission."))
                        }
                    }
                } label: {
                    RowLabel(
                        t("\(settings.captureMode.permissionName) izni", "\(settings.captureMode.permissionName) permission"),
                        hasPermission
                            ? t("macOS izni verilmiş.", "macOS permission granted.")
                            : t("Sistem Ayarları'nda listeden Ghostlens'i aç; durum kendiliğinden güncellenir. Eski bir satır varsa − ile kaldırıp + ile yeniden ekle.",
                                "Enable Ghostlens in System Settings; status updates automatically. If a stale entry exists, remove it with − and re-add with +.")
                    )
                }
            } header: {
                Text(t("Ekranı nasıl görsün", "How to read the screen"))
            }

            Section {
                LabeledContent {
                    Stepper(value: $settings.watchInterval, in: 0.5...10, step: 0.5) {
                        Text("\(format(settings.watchInterval)) \(t("sn", "s"))").monospacedDigit()
                    }
                } label: {
                    RowLabel(
                        t("Kontrol sıklığı", "Check interval"),
                        t("Ekran bu aralıkla kontrol edilir; yalnızca değişiklik varsa seçili beyne gider.",
                          "Screen is checked at this interval; sent to AI only when something changes.")
                    )
                }
                LabeledContent {
                    Stepper(value: $settings.minAutoGap, in: 2...120, step: 1) {
                        Text("\(Int(settings.minAutoGap)) \(t("sn", "s"))").monospacedDigit()
                    }
                } label: {
                    RowLabel(
                        t("Kendiliğinden yanıtlar arası", "Min gap between auto-replies"),
                        t("Ekran sık değişse bile en fazla bu sürede bir konuşur. Maliyeti sınırlar.",
                          "Even when the screen changes often, Ghostlens speaks at most this often to control cost.")
                    )
                }
                if settings.captureMode == .screenshot {
                    Picker(selection: sensitivity) {
                        Text(t("Düşük", "Low")).tag(6.0)
                        Text(t("Orta", "Medium")).tag(3.0)
                        Text(t("Yüksek", "High")).tag(1.5)
                    } label: {
                        RowLabel(
                            t("Değişiklik hassasiyeti", "Change sensitivity"),
                            t("Yüksek: küçük değişikliklerde de bakar, daha çok istek gönderir.",
                              "High: triggers on smaller visual changes and sends more requests.")
                        )
                    }
                }
            } header: {
                Text(t("Otomatik izleme", "Auto-watch"))
            } footer: {
                FooterText(t("Yalnızca paneldeki Otomatik izle açıkken geçerlidir.",
                             "Applies only when Auto-watch is turned on in the panel."))
            }

            Section {
                Toggle(isOn: $settings.autoClipboardImages) {
                    RowLabel(
                        t("Panoya alınan görselleri yorumla", "Analyze clipboard screenshots"),
                        t("⌃⌘⇧4 ile bir alanın görüntüsünü panoya al, asistan hemen baksın.",
                          "Capture a region to clipboard with ⌃⌘⇧4 and get an instant explanation.")
                    )
                }
                Toggle(isOn: $settings.autoClipboardText) {
                    RowLabel(
                        t("Kopyalanan metne kendiliğinden bak", "Auto-analyze copied text"),
                        t("⌘C ile kopyaladığın her metni yorumlar: açıklar, özetler, gerekirse çevirir. Kapalıyken paneldeki \"Panodakine bak\" düğmesini kullan.",
                          "Automatically explains, summarizes, or translates text copied with ⌘C. When off, use \"Check clipboard\" in the panel.")
                    )
                }
            } header: {
                Text(t("Pano", "Clipboard"))
            } footer: {
                FooterText(t("Pano yalnızca bir oturum sürerken izlenir; Bitir'e basınca durur.",
                             "Clipboard is monitored only during an active session; stops when you click Stop."))
            }
        }
        .formStyle(.grouped)
        .onAppear { hasPermission = settings.captureMode.hasPermission }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasPermission = settings.captureMode.hasPermission
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            hasPermission = settings.captureMode.hasPermission
        }
    }

    /// Eski sürümden kalan ara değerleri en yakın seçeneğe oturt.
    private var sensitivity: Binding<Double> {
        Binding(
            get: { [6.0, 3.0, 1.5].min(by: { abs($0 - settings.changeThreshold) < abs($1 - settings.changeThreshold) })! },
            set: { settings.changeThreshold = $0 }
        )
    }

    private func format(_ value: Double) -> String {
        if value == value.rounded() { return String(Int(value)) }
        let formatted = String(format: "%.1f", value)
        return settings.language == .tr ? formatted.replacingOccurrences(of: ".", with: ",") : formatted
    }
}

// MARK: - Gizlilik

private struct PrivacyPane: View {
    @ObservedObject var settings = AppSettings.shared

    private func t(_ tr: String, _ en: String) -> String {
        L10n.t(tr, en, language: settings.language)
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.hideFromScreenSharing) {
                    RowLabel(
                        t("Ekran paylaşımında ve kayıtlarda gizle", "Hide from screen sharing & recordings"),
                        t("Panel ve alan çerçevesi yalnızca senin ekranında görünür. Zoom, Meet, Teams ile paylaşırken ya da kayıt alırken karşı taraf görmez.",
                          "The panel and region frame stay visible only to you — hidden from Zoom, Meet, Teams, and screen recordings.")
                    )
                }
            } header: {
                Text(t("Görünmezlik", "Invisibility"))
            } footer: {
                FooterText(settings.hideFromScreenSharing
                    ? t("Hızlı test: panel açıkken ⌘⇧3 ile ekran görüntüsü al — çekilen görüntüde panelin görünmediğini doğrulayabilirsin. Bazı ekran yakalama araçları bu işarete uymayabilir; önemli bir toplantıdan önce bir kez dene.",
                        "Quick test: press ⌘⇧3 while the panel is open — you'll see the panel is completely absent from the screenshot. Some capture tools may ignore this flag; test once before an important meeting.")
                    : t("Gizli mod kapalı; panel ekran paylaşımlarında ve ekran görüntülerinde görünür.",
                        "Stealth mode is off; the panel will appear in screen shares and screenshots."))
            }

            Section(t("Ne gönderiliyor", "What is sent")) {
                InfoRow(icon: "paperplane",
                        text: t(
                            "Ekrandan okunan yazılar ve görüntüler yalnızca sen sorduğunda, otomatik izleme açıkken ekran değiştiğinde ya da panoya bir şey aldığında seçili sağlayıcıya gönderilir. Şu an seçili: \(destination).\(imageNote)",
                            "On-screen text and images are sent to your chosen provider only when you ask, when auto-watch detects a change, or when you copy to clipboard. Active provider: \(destination).\(imageNote)"
                        ))
                InfoRow(icon: "internaldrive",
                        text: t("Okunan ekran içeriği diske yazılmaz. Sohbet uygulama kapanınca silinir; yalnızca kalıcı talimat saklanır.",
                                "Screen content is never written to disk. Chat history is cleared on quit; only your standing instruction is saved."))
                InfoRow(icon: "key",
                        text: t("Parola yöneticilerinden kopyalananlar hiç okunmaz.",
                                "Items copied from password managers are never read."))
            }
        }
        .formStyle(.grouped)
    }

    /// Seçili beyin ona göre değişir; kullanıcı neyin nereye gittiğini tek bakışta görsün.
    private var destination: String {
        switch settings.brainKind {
        case .claudeAPI: return "Anthropic (Claude API)"
        case .openAIAPI: return "OpenAI (OpenAI API)"
        case .deepSeekAPI: return t("DeepSeek (Çin'deki sunucular)", "DeepSeek (servers in China)")
        case .claudeSubscription: return t("Anthropic (Claude aboneliği)", "Anthropic (Claude subscription)")
        case .chatGPTSubscription: return t("OpenAI (ChatGPT aboneliği)", "OpenAI (ChatGPT subscription)")
        }
    }

    private var imageNote: String {
        settings.brainKind.capabilities.supportsImages
            ? ""
            : t(" Bu sağlayıcıya görsel gönderilmez; yalnızca metin gider.",
                " Images are never sent to this provider; text only.")
    }
}

// MARK: - Hakkında

private struct AboutPane: View {
    @ObservedObject private var settings = AppSettings.shared
    let onOpenFeedback: (() -> Void)?

    private func t(_ tr: String, _ en: String) -> String {
        L10n.t(tr, en, language: settings.language)
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? t("geliştirme", "dev")
    }
    private var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
    }

    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("Ghostlens").font(.system(size: 20, weight: .semibold))
            Text(t("Sürüm \(version) (build \(build)) · MIT Açık Kaynak",
                   "Version \(version) (build \(build)) · MIT Open Source"))
                .foregroundStyle(.secondary)
            Text(t("Ekranını paylaş, yapay zekânı gizli tut. Kendi AI hesabınla çalışan, açık kaynak Mac asistanı.",
                   "Share your screen, keep your AI private. Open-source Mac assistant powered by your own AI account."))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Button(t("Güncellemeleri Denetle", "Check for Updates")) {
                        UpdateService.shared.checkForUpdates()
                    }
                    .buttonStyle(.borderedProminent)
                    Button(t("Sürüm Notları", "Release Notes")) {
                        if let url = URL(string: "https://ghostlens.fulcrax.com/surum-notlari.html") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                HStack(spacing: 10) {
                    Button(t("GitHub'da İncele", "View on GitHub")) {
                        if let url = URL(string: FeedbackComposer.repoURL) {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Button(t("Ghostlens'e Yön Ver", "Shape Ghostlens")) {
                        if let onOpenFeedback {
                            onOpenFeedback()
                        } else if let url = URL(string: "\(FeedbackComposer.repoURL)/issues/new/choose") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
            .padding(.top, 6)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Ortak parçalar

/// Başlık + altında ne işe yaradığını anlatan gri açıklama (Sistem Ayarları düzeni).
private struct RowLabel: View {
    let title: String
    let detail: String

    init(_ title: String, _ detail: String) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Bölüm altı açıklaması: sola yaslı, gri.
private struct FooterText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
    }
}

private struct InfoRow: View {
    let icon: String
    let text: String

    var body: some View {
        Label {
            Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: icon).foregroundStyle(.secondary)
        }
    }
}

private struct ShortcutRow: View {
    let keys: [String]
    let text: String

    var body: some View {
        LabeledContent(text) {
            HStack(spacing: 4) {
                ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                    Text(key)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.15)))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.25)))
                }
            }
        }
    }
}

/// Yapay Zekâ sekmesindeki beyin durum satırı: ad, kimlik notu ve o anki durum.
private struct BrainStatusRow: View {
    let kind: BrainKind
    let status: BrainStatus?
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        LabeledContent {
            if !kind.isAvailable {
                Text(L10n.t("Yakında", "Soon", language: settings.language))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else if let status {
                StatusBadge(state: status.badgeState, text: status.summary)
            } else {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L10n.t("Kontrol ediliyor…", "Checking…", language: settings.language))
                        .foregroundStyle(.secondary)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.name)
                Text(kind.credentialNote)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private extension BrainStatus {
    var badgeState: StatusBadge.State {
        switch self {
        case .ready: return .ok
        case .missingCredential: return .neutral
        case .notInstalled, .notSignedIn, .unavailable: return .bad
        }
    }
}

private struct StatusBadge: View {
    enum State { case ok, bad, neutral }
    let state: State
    let text: String

    var body: some View {
        let color: Color = state == .ok ? .green : (state == .bad ? .red : .secondary)
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.12)))
    }
}

// MARK: - Abonelik CLI bağlantısı

/// Claude / ChatGPT aboneliği için tek tıklık kurulum ve giriş bölümü. Terminal gerekmez:
/// CLI kurulu değilse resmî betikle kurulur, giriş tarayıcıda onaylanır, sonra kısa bir istekle
/// denenir. Dış sayfa yalnızca küçük "Elle kurulum" bağlantısında kalır.
private struct CLIConnectSection: View {
    @ObservedObject var setup: CLISetup
    @ObservedObject private var settings = AppSettings.shared
    @State private var showLog = false
    @State private var showCodeField = false
    @State private var code = ""

    private func t(_ tr: String, _ en: String) -> String {
        L10n.t(tr, en, language: settings.language)
    }

    private var provider: CLIProvider { setup.provider }

    var body: some View {
        Section {
            LabeledContent {
                HStack(spacing: 8) {
                    badge
                    primaryButton
                }
            } label: {
                RowLabel(provider.displayName, subtitle)
            }

            if showsSteps {
                SetupStepTrack(steps: steps)
            }

            if setup.phase.isBusy, setup.phase != .checking, !setup.activity.isEmpty {
                Text(setup.activity)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if setup.phase == .signingIn {
                signInHelpers
            }

            if case let .failed(_, message) = setup.phase {
                Label {
                    Text(message)
                        .font(.system(size: 11))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            }

            if !setup.log.isEmpty {
                DisclosureGroup(isExpanded: $showLog) {
                    logView
                } label: {
                    Text(t("Ayrıntılar", "Details")).font(.system(size: 11))
                }
            }

            HStack {
                Spacer()
                Link(t("Elle kurulum", "Manual setup"), destination: provider.manualSetupURL)
                    .font(.system(size: 11))
                    .help(t("Kurulumu Terminal'den kendin yapmak istersen resmî sayfa.",
                            "The official page, if you'd rather install from Terminal yourself."))
            }
        } header: {
            Text(provider == .claude ? t("Claude aboneliği", "Claude subscription")
                                     : t("ChatGPT aboneliği", "ChatGPT subscription"))
        } footer: {
            FooterText(provider == .claude
                ? t("Anthropic kullanım koşulları geçerlidir. Ghostlens oturum bilgilerini okumaz; giriş Claude Code'un kendisinde kalır.",
                    "Anthropic terms apply. Ghostlens never reads your session credentials; sign-in stays inside Claude Code.")
                : t("OpenAI kullanım koşulları geçerlidir. Ghostlens oturum bilgilerini okumaz; giriş Codex CLI'ın kendisinde kalır.",
                    "OpenAI terms apply. Ghostlens never reads your session credentials; sign-in stays inside Codex CLI."))
        }
        .onAppear { setup.refresh() }
    }

    // MARK: Parçalar

    private var subtitle: String {
        switch setup.phase {
        case .notInstalled:
            return t("Kurulu değil. Ghostlens resmî kurulumu senin yerine yapar; Terminal gerekmez.",
                     "Not installed. Ghostlens runs the official installer for you; no Terminal needed.")
        case .notSignedIn:
            return provider == .claude
                ? t("Kurulu. Claude hesabınla giriş yapınca hazır.", "Installed. Sign in with your Claude account to finish.")
                : t("Kurulu. ChatGPT hesabınla giriş yapınca hazır.", "Installed. Sign in with your ChatGPT account to finish.")
        case .installing:
            return t("Kuruluyor (sudo gerekmez, ~/.local/bin).", "Installing (no sudo, ~/.local/bin).")
        case .signingIn:
            return t("Tarayıcıda giriş bekleniyor.", "Waiting for browser sign-in.")
        default:
            return t("Resmî CLI senin girişinle çalışır; ayrı anahtar gerekmez.",
                     "The official CLI runs with your own sign-in; no separate key required.")
        }
    }

    @ViewBuilder
    private var badge: some View {
        switch setup.phase {
        case .idle, .checking:
            spinner(t("Denetleniyor…", "Checking…"))
        case .installing:
            spinner(t("Kuruluyor…", "Installing…"))
        case .signingIn:
            spinner(t("Giriş bekleniyor…", "Waiting…"))
        case .verifying:
            spinner(t("Deneniyor…", "Testing…"))
        case .notInstalled:
            StatusBadge(state: .neutral, text: t("Kurulu değil", "Not installed"))
        case let .notSignedIn(detail):
            StatusBadge(state: .neutral, text: detail.isEmpty ? t("Giriş yapılmadı", "Not signed in") : detail)
        case .signedIn:
            StatusBadge(state: .ok, text: t("Giriş yapıldı", "Signed in"))
        case .working:
            StatusBadge(state: .ok, text: t("Çalışıyor", "Working"))
        case .failed:
            StatusBadge(state: .bad, text: t("Hata", "Error"))
        }
    }

    @ViewBuilder
    private var primaryButton: some View {
        switch setup.phase {
        case .idle, .checking:
            EmptyView()
        case .installing, .signingIn, .verifying:
            Button(t("Vazgeç", "Cancel")) { setup.cancel() }
        case .notInstalled:
            Button(t("Kur ve bağlan", "Install & connect")) { setup.connect() }
                .buttonStyle(.borderedProminent)
        case .notSignedIn:
            Button(t("Giriş yap", "Sign in")) { setup.connect() }
                .buttonStyle(.borderedProminent)
        case .signedIn, .working:
            Button(t("Test et", "Test")) { setup.test() }
        case .failed:
            Button(t("Yeniden dene", "Try again")) { setup.connect() }
                .buttonStyle(.borderedProminent)
        }
    }

    private func spinner(_ text: String) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private var signInHelpers: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button(t("Giriş sayfasını aç", "Open sign-in page")) { setup.openLoginPage() }
                    .disabled(setup.loginURL == nil)
                    .help(t("Tarayıcı açılmadıysa ya da sekmeyi kapattıysan.",
                            "If the browser didn't open or you closed the tab."))
                Spacer()
            }
            if provider.acceptsPastedCode {
                DisclosureGroup(isExpanded: $showCodeField) {
                    HStack {
                        TextField(t("Tarayıcıdaki kodu yapıştır", "Paste the code from the browser"), text: $code)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                            .onSubmit(sendCode)
                        Button(t("Gönder", "Send"), action: sendCode)
                            .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } label: {
                    Text(t("Tarayıcı bir kod mu gösterdi?", "Did the browser show a code?"))
                        .font(.system(size: 11))
                }
            }
        }
    }

    private func sendCode() {
        setup.submitCode(code)
        code = ""
    }

    private var logView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(setup.log.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .textSelection(.enabled)
            }
            .frame(height: 110)
            .onChange(of: setup.log.count) { proxy.scrollTo("end", anchor: .bottom) }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    // MARK: Adım göstergesi

    private var showsSteps: Bool {
        switch setup.phase {
        case .installing, .signingIn, .verifying, .failed: return true
        case .working: return !setup.log.isEmpty
        default: return false
        }
    }

    private var steps: [SetupStepTrack.Step] {
        var stages: [CLISetup.Stage] = [.signIn, .verify]
        let installVisible: Bool = {
            if setup.didInstall || setup.phase == .installing { return true }
            if case .failed(.install, _) = setup.phase { return true }
            return false
        }()
        if installVisible { stages.insert(.install, at: 0) }

        return stages.map { stage in
            let title: String
            switch stage {
            case .install: title = t("Kur", "Install")
            case .signIn: title = t("Giriş", "Sign in")
            case .verify: title = t("Doğrula", "Verify")
            }
            let state: SetupStepTrack.State
            switch setup.phase {
            case .installing: state = stage == .install ? .active : .pending
            case .signingIn: state = stage < .signIn ? .done : (stage == .signIn ? .active : .pending)
            case .verifying: state = stage < .verify ? .done : .active
            case .working: state = .done
            case let .failed(failed, _): state = stage < failed ? .done : (stage == failed ? .failed : .pending)
            default: state = .pending
            }
            return .init(title: title, state: state)
        }
    }
}

/// "① Kur — ② Giriş — ③ Doğrula" biçiminde yatay ilerleme göstergesi.
private struct SetupStepTrack: View {
    enum State { case pending, active, done, failed }
    struct Step { let title: String; let state: State }
    let steps: [Step]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                if index > 0 {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.3))
                        .frame(width: 18, height: 1)
                }
                HStack(spacing: 5) {
                    marker(step.state, number: index + 1)
                    Text(step.title)
                        .font(.system(size: 11, weight: step.state == .active ? .semibold : .regular))
                        .foregroundStyle(step.state == .pending ? .secondary : .primary)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func marker(_ state: State, number: Int) -> some View {
        switch state {
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .active:
            ProgressView().controlSize(.mini).frame(width: 14, height: 14)
        case .pending:
            Image(systemName: "\(number).circle").foregroundStyle(.secondary)
        }
    }
}
