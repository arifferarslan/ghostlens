import AppKit
import Combine
import ImageIO

struct ChatEntry: Identifiable {
    enum Kind { case user, assistant, auto, info, error }

    let id = UUID()
    var kind: Kind
    var text: String
    var isStreaming = false
}

/// Bir isteğin başlangıcından ilk metin parçasına ("ilk kelime") kadar geçen süre. Yalnızca
/// ölçüm ve karşılaştırma içindir; ağ çağrısı yapılmaz. Son 20 ölçüm bellekte tutulur.
struct FirstTokenSample {
    let brain: String
    let model: String
    let milliseconds: Int
    let auto: Bool
    let warm: Bool
}

/// Bir izleme oturumu: seçilen alan, sohbet geçmişi, kalıcı talimat, arka plan izleme döngüsü ve pano.
@MainActor
final class Assistant: ObservableObject {
    enum Status: Equatable { case idle, watching, thinking }

    @Published private(set) var entries: [ChatEntry] = []
    @Published private(set) var region: WatchRegion?
    @Published private(set) var status: Status = .idle
    /// Bu oturumun yaklaşık API maliyeti (USD) ve token kullanımı; ayrıntı panelde gösterilir.
    @Published private(set) var sessionCost: Double = 0
    @Published private(set) var sessionUsage = Usage()
    @Published private(set) var autoCost: Double = 0
    /// Son 20 isteğin ilk kelime süresi. Paneldeki rozetin yardım metni son ölçümü gösterir.
    @Published private(set) var firstTokenSamples: [FirstTokenSample] = []
    /// Oturumda fiyatı bilinmeyen (OpenAI) kullanım olduysa true. Panelde tutar yerine kısa not gösterilir.
    /// Fiyat tablosu olmayan kullanım olduğu sürece true kalır; toplam tutar eksik kalabilir.
    /// DeepSeek fiyatları tanımlı olduğu için bu bayrağı açmaz.
    @Published private(set) var costUnknown = false
    /// "Ben bunu yaparken sen şunu kontrol et" türü kalıcı talimat. Doluysa her yanıtta ve ekran her değiştiğinde uygulanır.
    /// Diske kaydedilir; kullanıcı silene kadar oturumlar ve yeniden açılışlar boyunca geçerlidir.
    @Published var standingInstruction = UserDefaults.standard.string(forKey: "standingInstruction") ?? "" {
        didSet {
            UserDefaults.standard.set(standingInstruction, forKey: "standingInstruction")
            instructionChanged()
        }
    }
    /// Açıksa ekran her değişip durulduğunda kalıcı talimata göre kendiliğinden bakar.
    /// Kapalıyken talimat yalnızca kullanıcı bir şey sorduğunda (ya da pano yanıtında) uygulanır.
    @Published var autoWatch = false {
        didSet {
            instructionChanged()
            warnIfAutoWatchUnsupported()
        }
    }

    /// Bitir'e basılınca çağrılır. Durum değişmese de (ör. hazır → hazır) çerçeve kapanmalı.
    var onSessionEnded: (() -> Void)?
    var onStatusChange: ((Status) -> Void)?
    /// Pano olayına yanıt verirken paneli öne getirmek için.
    var onWantsPanel: (() -> Void)?
    /// Pano olaylarına ne zaman tepki verileceği (ör. yalnızca oturum sürerken).
    var acceptsClipboard: () -> Bool = { false }

    private struct Turn {
        var role: String
        var text: String
        var screenText: String?
        var imageBase64: String?
    }

    /// Ekranın bir anlık gözlemi: metin okuma modunda yazılar, görüntü modunda resim.
    private struct Observation {
        var screenText: String?
        var image: CGImage?
        var textKey: String?
        var signature: FrameSignature?

        func isSame(as other: Observation, threshold: Double) -> Bool {
            if let a = textKey, let b = other.textKey { return a == b }
            if let a = signature, let b = other.signature { return a.distance(to: b) <= threshold }
            return false
        }
    }

    private let settings = AppSettings.shared
    private let reader = ScreenReader()
    private let capturer = ScreenCapturer()
    private let clipboard = ClipboardWatcher()
    private var history: [Turn] = []
    private var watchLoop: Task<Void, Never>?
    private var requestTask: Task<Void, Never>?
    private var requestIsAuto = false
    private var lastSent: Observation?
    private var lastAutoAt = Date.distantPast
    /// Abonelik modunda otomatik izlenemeyeceği kullanıcıya bir kez söylenir.
    private var warnedAutoWatchUnsupported = false
    /// Görsel göremeyen beyinde ekran görüntüsü yöntemi seçiliyse bir kez uyarılır.
    private var warnedImagesUnsupported = false
    /// Bu uygulama oturumunda yanıt üretmiş beyinler. API beyinlerinde bağlantı ve önbellek
    /// ısındığı için sonraki istekler ölçümde "sıcak" sayılır.
    private var servedBrainKinds: Set<BrainKind> = []

    /// Geçmişte tam hâliyle tutulan son ekran gözlemi sayısı. Eskilerin yerine not konur.
    private let observationsKeptInHistory = 2
    private let maxTurns = 40

    var isActive: Bool { region != nil }
    var isWatchEnabled: Bool { autoWatch }

    /// Seçili beyin otomatik izlemeye uygun mu. Abonelik beyni artık kalıcı süreç kullansa da
    /// otomatik izleme bu sürümde kapalı; ayrı bir karar olarak bırakıldı (#7 kapsamı dışında).
    var isAutoWatchSupported: Bool {
        settings.brainKind.capabilities.suitableForAutoWatch
    }

    init() {
        clipboard.onNewItem = { [weak self] item in self?.handleClipboard(item) }
        clipboard.start()
    }

    // MARK: - Oturum

    func start(region: WatchRegion) {
        guard AccessGuard.allows("izleme başlangıcı") else { return }
        let wasActive = isActive
        self.region = region
        lastSent = nil
        if !wasActive { resetCost() }
        let what = region.isFullScreen ? "aktif pencereyi" : "seçtiğin alanı"
        if wasActive {
            append(.info, "Artık \(what) izliyorum.")
        } else {
            append(.info, "\(what.prefix(1).uppercased() + what.dropFirst()) izliyorum. Sorunu yaz ya da bir talimat ver.")
        }
        startWatchLoop()
        warmUpSubscriptionSession()
        updateStatus()
    }

    func stop() {
        watchLoop?.cancel()
        watchLoop = nil
        requestTask?.cancel()
        requestTask = nil
        region = nil
        history.removeAll()
        lastSent = nil
        // Abonelik süreci oturumla birlikte kapanır; geçici klasör de silinir.
        Task { await ClaudeCodeSession.shared.close(reason: "oturum bitti") }
        let cost: String
        if !settings.brainKind.capabilities.reportsUsage {
            cost = " Kullanım aboneliğinden düşer."
        } else if sessionCost > 0 {
            cost = " Oturumun yaklaşık maliyeti: \(Self.formatCost(sessionCost))."
        } else {
            cost = ""
        }
        append(.info, "Oturum bitti.\(cost) Yeni oturum için ⌘⇧2.")
        updateStatus()
        onSessionEnded?()
    }

    /// Süren yanıtı durdurur (paneldeki durdur düğmesi).
    func cancelRequest() {
        requestTask?.cancel()
    }

    /// Paneldeki bir yanıtı panoya kopyalar. Kendi kopyaladığımızı pano olayı sayma.
    func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        clipboard.markSeen()
    }

    func clearConversation() {
        requestTask?.cancel()
        history.removeAll()
        entries.removeAll()
        lastSent = nil
        // CLI kendi geçmişini tuttuğu için sohbeti temizlemek süreci de sıfırlamalı; aksi hâlde
        // sonraki soru CLI'ın hâlâ hatırladığı eski konuşmaya dayanırdı.
        Task { await ClaudeCodeSession.shared.close(reason: "sohbet temizlendi") }
        updateStatus()
    }

    // MARK: - Isıtma ve ölçüm

    /// Claude aboneliği seçiliyse alt süreci arka planda başlatır. Yalnızca süreç başlar; stdin'den
    /// mesaj beklediği için model çağrısı gönderilmez, abonelik kotası harcanmaz.
    private func warmUpSubscriptionSession() {
        guard settings.brainKind == .claudeSubscription,
              ClaudeCodeClient.executableURL != nil else { return }
        let configuration = ClaudeCodeSession.Configuration(system: systemPrompt(),
                                                            model: settings.model,
                                                            effort: "medium")
        Task { await ClaudeCodeSession.shared.prepare(configuration) }
    }

    /// Ölçümde "sıcak" sayılıp sayılmayacağı. Abonelikte süreç ısıtıldıysa ya da önceki turdan
    /// hazır bekliyorsa sıcak; diğer beyinlerde bu uygulama oturumunda aynı beyne istek gittiyse sıcak.
    private func isWarm(_ brain: Brain, request: BrainRequest) async -> Bool {
        if brain.kind == .claudeSubscription {
            let configuration = ClaudeCodeSession.Configuration(system: request.system,
                                                                model: request.model,
                                                                effort: request.effort)
            return await ClaudeCodeSession.shared.isWarm(for: configuration)
        }
        return servedBrainKinds.contains(brain.kind)
    }

    /// İlk metin parçasını görünce süreyi ölçer, log'a yazar ve son 20 ölçümü bellekte tutar.
    private func recordFirstToken(brain: Brain, request: BrainRequest, auto: Bool, warm: Bool, started: Date) {
        let milliseconds = max(0, Int((Date().timeIntervalSince(started) * 1000).rounded()))
        // OpenAI uyumlu beyinler kendi model kimliğini kullanır; istekteki Claude modeli orada geçersizdir.
        let modelName: String
        switch brain.kind {
        case .openAIAPI: modelName = settings.resolvedOpenAIModel
        case .deepSeekAPI: modelName = settings.resolvedDeepSeekModel
        default: modelName = request.model.rawValue
        }
        let sample = FirstTokenSample(brain: brain.kind.name, model: modelName,
                                      milliseconds: milliseconds, auto: auto, warm: warm)
        firstTokenSamples.append(sample)
        if firstTokenSamples.count > 20 {
            firstTokenSamples.removeFirst(firstTokenSamples.count - 20)
        }
        Log.write("ilk kelime: \(sample.brain) \(sample.model) \(sample.milliseconds) ms (\(auto ? "otomatik" : "soru"), \(warm ? "sıcak" : "soğuk"))")
    }

    // MARK: - Soru sorma

    func ask(_ question: String) {
        guard AccessGuard.allows("soru") else { return }
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        guard region != nil else {
            append(.error, "Önce ⌘⇧2 ile bir alan seç. Ya da ⌃⌘⇧4 ile bir görüntüyü panoya al.")
            return
        }
        send(display: question, prompt: question, includeScreen: true)
    }

    /// Hazır kısa sorular.
    func quickAsk(_ kind: QuickAction) {
        guard AccessGuard.allows("hızlı soru") else { return }
        if kind == .clipboard {
            guard let text = clipboard.currentText, !text.isEmpty else {
                append(.error, "Panoda metin yok. Önce bir metni ⌘C ile kopyala.")
                return
            }
            sendClipboardText(text)
        } else {
            ask(kind.prompt)
        }
    }

    enum QuickAction: CaseIterable {
        case translate, explain, nextStep, clipboard

        var title: String {
            switch self {
            case .translate: return L10n.t("Alanı çevir", "Translate region")
            case .explain: return L10n.t("Alanı açıkla", "Explain region")
            case .nextStep: return L10n.t("Ne yapmalıyım?", "What should I do?")
            case .clipboard: return L10n.t("Panodakine bak", "Check clipboard")
            }
        }

        var needsSession: Bool { self != .clipboard }

        var icon: String {
            switch self {
            case .translate: return "globe"
            case .explain: return "lightbulb"
            case .nextStep: return "list.bullet"
            case .clipboard: return "doc.on.clipboard"
            }
        }

        var prompt: String {
            switch self {
            case .translate:
                return L10n.t("Bu alandaki İngilizce metni Türkçeye çevir. Zor kelimeleri ve kalıpları kısaca açıkla.",
                              "Translate the text in this region clearly and briefly explain any tricky terms or idioms.")
            case .explain:
                return L10n.t("Burada ne oluyor? Kısaca, sade Türkçeyle açıkla.",
                              "What is happening here? Explain briefly in plain English.")
            case .nextStep:
                return L10n.t("Bu ekrana bakarak şu an ne yapmam gerektiğini adım adım söyle.",
                              "Based on this screen, tell me step by step what I should do next.")
            case .clipboard:
                return ""
            }
        }
    }

    /// Ortak gönderim yolu.
    /// - Parameters:
    ///   - display: Panelde kullanıcı balonunda görünen metin.
    ///   - prompt: Modele giden soru.
    ///   - includeScreen: İzlenen alanın güncel hâli eklensin mi.
    ///   - image: Panodan gelen görüntü gibi ek görsel.
    private func send(display: String, prompt: String, includeScreen: Bool, image: CGImage? = nil) {
        // Kullanıcının isteği otomatik analizden önce gelir.
        if requestIsAuto { requestTask?.cancel() }
        else if requestTask != nil {
            append(.info, "Önceki yanıt bitmeden yeni soru gönderilemez.")
            return
        }

        append(.user, display)
        requestIsAuto = false
        let region = self.region
        requestTask = Task { [weak self] in
            guard let self else { return }
            defer { self.finishRequest() }
            self.updateStatus(thinking: true)

            var turn = Turn(role: "user", text: prompt)
            if let image { turn.imageBase64 = image.limited().jpegBase64() }

            if includeScreen, let region {
                do {
                    let observation = try await self.observe(region)
                    if let last = self.lastSent, observation.isSame(as: last, threshold: self.settings.changeThreshold),
                       self.history.contains(where: { $0.screenText != nil || $0.imageBase64 != nil }) {
                        turn.text = "(Ekran son gönderimden beri değişmedi.)\n\n" + prompt
                    } else {
                        self.apply(observation, to: &turn)
                        if observation.image != nil, !self.settings.brainKind.capabilities.supportsImages {
                            self.warnImagesUnsupported()
                        }
                        self.lastSent = observation
                    }
                } catch {
                    self.append(.error, error.localizedDescription)
                    turn.text = "(Ekran okunamadı.)\n\n" + prompt
                }
            }

            self.history.append(turn)
            await self.runStreamingReply(effort: "medium")
        }
    }

    // MARK: - Pano

    private func handleClipboard(_ item: ClipboardWatcher.Item) {
        let kind: String
        if case .image = item { kind = "görsel" } else { kind = "metin" }
        guard AccessGuard.allows("pano yorumu") else { return }
        guard acceptsClipboard() else {
            Log.write("pano (\(kind)): oturum yok, atlandı")
            return
        }
        switch item {
        case let .image(image):
            // ⌃⌘⇧4 öne çıkan uygulamayı değiştirmez; alan seçtikten hemen sonra öndeki uygulama
            // Ghostlens olabilir. Bu yüzden görsellerde "panelden mi kopyalandı" kontrolü yapılmaz.
            guard settings.autoClipboardImages else {
                Log.write("pano (görsel): ayarda kapalı, atlandı")
                return
            }
            // Görseli göremeyen beyne göndermek, modelin görmediği şeyi uydurmasına yol açar.
            guard settings.brainKind.capabilities.supportsImages else {
                Log.write("pano (görsel): beyin görsel desteklemiyor, atlandı")
                onWantsPanel?()
                append(.info, "\(settings.brainKind.name) görselleri göremiyor. Görseli yorumlatmak için görselleri gören bir beyin seç (Claude API, Claude aboneliği, ChatGPT aboneliği ya da OpenAI API).")
                return
            }
            Log.write("pano (görsel): yanıtlanıyor")
            onWantsPanel?()
            send(display: "📋 Panoya alınan görüntü",
                 prompt: "Panoya aldığım bu görüntüye bak. İngilizce metin varsa Türkçeye çevir ve kısaca açıkla. Bir hata ya da soru varsa ne yapmam gerektiğini söyle.",
                 includeScreen: false, image: image)
        case let .text(text):
            // Kullanıcı panelden bir yanıtı kopyaladıysa onu yeniden yorumlama.
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                Log.write("pano (metin): panelden kopyalandı, atlandı")
                return
            }
            guard settings.autoClipboardText, text.count >= 2 else {
                Log.write("pano (metin): ayarda kapalı ya da çok kısa, atlandı")
                return
            }
            Log.write("pano (metin): yanıtlanıyor")
            onWantsPanel?()
            sendClipboardText(text)
        }
    }

    private func sendClipboardText(_ text: String) {
        let clipped = String(text.prefix(8_000))
        let preview = clipped.count > 80 ? clipped.prefix(80) + "…" : clipped
        send(display: "📋 \(preview)",
             prompt: "Kopyaladığım şu metne bak. Ne olduğunu kısaca açıkla ve bana nasıl yardımcı olabileceğini söyle: bir soru ya da hataysa çözümünü, uzunsa özetini ver; İngilizceyse Türkçesini de ekle.\n\"\"\"\n\(clipped)\n\"\"\"",
             includeScreen: false)
    }

    // MARK: - Ekranı gözlemleme

    private func observe(_ region: WatchRegion) async throws -> Observation {
        switch settings.captureMode {
        case .text:
            let axRect = region.isFullScreen ? nil : ScreenReader.axRect(from: region.rect)
            let reader = self.reader
            let snapshot = try await Task.detached(priority: .userInitiated) {
                try reader.read(axRect: axRect)
            }.value
            // Alanda bir resim varsa (ör. Google Görseller'deki soru) adresinden indirip ekle.
            // Ekran görüntüsü almadan resmin içeriğini görmenin yolu bu. Görsel göremeyen
            // beyinde indirme ve gönderme yapılmaz.
            var image: CGImage?
            if settings.brainKind.capabilities.supportsImages, let url = snapshot.imageURLs.first {
                image = await fetchImage(url)
            }
            var text = snapshot.promptBlock
            if image != nil { text += "\n\n(Alandaki resim bu mesaja eklendi; sorunun asıl içeriği resimde olabilir.)" }
            let key = snapshot.promptBlock + (snapshot.imageURLs.first?.absoluteString ?? "")
            return Observation(screenText: text, image: image, textKey: key)
        case .screenshot:
            let image = try await capturer.capture(region)
            return Observation(image: image, signature: FrameSignature(image))
        }
    }

    /// Son indirilen resim; izleme döngüsü aynı resmi tekrar tekrar indirmesin.
    private var cachedImage: (url: URL, image: CGImage)?

    private func fetchImage(_ url: URL) async -> CGImage? {
        if let cachedImage, cachedImage.url == url { return cachedImage.image }
        let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            var request = URLRequest(url: url, timeoutInterval: 8)
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            guard let (data, _) = try? await URLSession.shared.data(for: request),
                  data.count < 15_000_000,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            return image.limited()
        }.value
        Log.write("resim indirme: \(image != nil ? "tamam" : "başarısız") \(url.absoluteString.prefix(100))")
        if let image { cachedImage = (url, image) }
        return image
    }

    private func apply(_ observation: Observation, to turn: inout Turn) {
        if let text = observation.screenText { turn.screenText = text }
        if let image = observation.image {
            // Görsel göremeyen beyne görüntü göndermek modelin görmediği şeyi uydurmasına yol açar.
            if settings.brainKind.capabilities.supportsImages {
                turn.imageBase64 = image.jpegBase64()
            } else {
                Log.write("görsel: \(settings.brainKind.name) desteklemiyor, eklenmedi")
            }
        }
    }

    // MARK: - Akış

    private func runStreamingReply(effort: String) async {
        // Seçili beyin bu sürümde yoksa istek atma; kullanıcıya nedenini söyle.
        guard let brain = BrainFactory.make(settings.brainKind, settings: settings) else {
            append(.error, "Seçili beyin henüz kullanılamıyor. Ayarlar › Yapay Zekâ'dan bir beyin seç.")
            if history.last?.role == "user" { history.removeLast() }
            return
        }
        let model = settings.model
        let index = entries.count
        entries.append(ChatEntry(kind: .assistant, text: "", isStreaming: true))
        let started = Date()
        defer { Log.write("yanıt bitti: \(String(format: "%.1f", Date().timeIntervalSince(started))) sn") }

        var reply = ""
        var firstTokenLogged = false
        do {
            let request = BrainRequest(system: systemPrompt(), messages: apiMessages(), effort: effort, model: model)
            let warm = await isWarm(brain, request: request)
            for try await event in brain.stream(request) {
                switch event {
                case let .text(chunk):
                    if !firstTokenLogged {
                        firstTokenLogged = true
                        recordFirstToken(brain: brain, request: request, auto: false, warm: warm, started: started)
                    }
                    reply += chunk
                    if index < entries.count { entries[index].text = reply }
                case let .usage(usage):
                    // Abonelik beyni maliyet raporlamaz. OpenAI'de fiyat tablosu yok; kullanım kaydedilir ama tutara eklenmez.
                    if brain.capabilities.reportsUsage {
                        record(usage, brain: brain.kind, model: model, auto: false)
                    }
                case let .finished(stopReason):
                    if stopReason == "refusal" {
                        reply += reply.isEmpty ? "Bu isteğe yanıt verilemedi." : "\n\n(Yanıt yarıda kesildi.)"
                        if index < entries.count { entries[index].text = reply }
                    }
                }
            }
        } catch is CancellationError {
            if reply.isEmpty { reply = "(iptal edildi)" }
        } catch {
            if (error as? URLError)?.code == .cancelled {
                if reply.isEmpty { reply = "(iptal edildi)" }
            } else {
                Log.write("yanıt hatası: \(error.localizedDescription)")
                append(.error, error.localizedDescription)
            }
        }

        servedBrainKinds.insert(brain.kind)
        if index < entries.count {
            entries[index].isStreaming = false
            if reply.isEmpty { entries.remove(at: index) } else { entries[index].text = reply }
        }
        if reply.isEmpty {
            // Yanıtsız kalan kullanıcı mesajını geri al ki roller sırayla gitsin.
            if history.last?.role == "user" { history.removeLast() }
        } else {
            history.append(Turn(role: "assistant", text: reply))
            trimHistory()
        }
    }

    // MARK: - İzleme döngüsü

    private func startWatchLoop() {
        watchLoop?.cancel()
        watchLoop = Task { [weak self] in
            var previous: Observation?
            while !Task.isCancelled {
                guard let self else { return }
                let interval = max(0.5, self.settings.watchInterval)
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard !Task.isCancelled, let region = self.region,
                      self.isWatchEnabled, self.requestTask == nil else { continue }
                // Beyin değişmiş olabilir; durum rozetini tazele.
                self.updateStatus()
                // Abonelik modunda otomatik izleme bu sürümde kapalı (ayrı karar).
                guard self.isAutoWatchSupported else {
                    self.warnIfAutoWatchUnsupported()
                    continue
                }

                guard let current = try? await self.observe(region) else { continue }
                let threshold = self.settings.changeThreshold

                // Ekran hâlâ değişiyorsa (kaydırma, yazma) durulmasını bekle.
                if let prev = previous, !current.isSame(as: prev, threshold: threshold) {
                    previous = current
                    continue
                }
                previous = current

                if let last = self.lastSent, current.isSame(as: last, threshold: threshold) { continue }
                if current.screenText != nil && current.image == nil
                    && current.textKey?.contains("Alandaki metin:") != true { continue }
                guard Date().timeIntervalSince(self.lastAutoAt) >= self.settings.minAutoGap else { continue }

                self.runAutoAnalysis(current)
            }
        }
    }

    private func instructionChanged() {
        // Talimat değişince mevcut ekran yeni talimata göre yeniden değerlendirilsin.
        lastSent = nil
        updateStatus()
    }

    /// Otomatik izleme abonelik modunda desteklenmiyor; kullanıcıya bir kez söyle.
    private func warnIfAutoWatchUnsupported() {
        guard autoWatch, !isAutoWatchSupported, !warnedAutoWatchUnsupported else { return }
        warnedAutoWatchUnsupported = true
        append(.info, "Otomatik izleme abonelik modunda bu sürümde kapalı. Soru-cevap çalışmaya devam eder.")
    }

    /// Seçili beyin görsel göremiyor ama ekran görüntüsü yöntemi açık; bir kez bilgi ver.
    private func warnImagesUnsupported() {
        guard !warnedImagesUnsupported else { return }
        warnedImagesUnsupported = true
        append(.info, "\(settings.brainKind.name) görselleri göremiyor; ekran görüntüsü gönderilmedi. Ayarlar › Ekranı Okuma'dan Metin + Pano yöntemini seç.")
    }

    private static let silentToken = "<sessiz>"

    private func runAutoAnalysis(_ observation: Observation) {
        guard AccessGuard.allows("otomatik izleme") else { stop(); return }
        lastSent = observation
        lastAutoAt = Date()
        requestIsAuto = true

        let prompt = """
        [Otomatik izleme] Ekran değişti, güncel hâli yukarıda. Talimatlarıma göre şu an söylemen gereken \
        bir şey varsa kısaca söyle. Söylenecek yeni bir şey yoksa yalnızca \(Self.silentToken) yaz.
        """
        var turn = Turn(role: "user", text: prompt)
        apply(observation, to: &turn)

        requestTask = Task { [weak self] in
            guard let self else { return }
            defer { self.finishRequest() }
            self.updateStatus(thinking: true)

            guard let brain = BrainFactory.make(settings.brainKind, settings: settings) else {
                append(.error, "Seçili beyin henüz kullanılamıyor. Ayarlar › Yapay Zekâ'dan bir beyin seç.")
                return
            }

            var reply = ""
            var firstTokenLogged = false
            do {
                // Otomatik kontroller ucuz modelle ve yalnızca son birkaç mesajla yapılır.
                let model = settings.autoModel
                let messages = apiMessages(appending: turn, lastTurns: autoHistoryTurns)
                let request = BrainRequest(system: systemPrompt(), messages: messages, effort: "low", model: model)
                let warm = await isWarm(brain, request: request)
                let started = Date()
                for try await event in brain.stream(request) {
                    switch event {
                    case let .text(chunk):
                        if !firstTokenLogged {
                            firstTokenLogged = true
                            recordFirstToken(brain: brain, request: request, auto: true, warm: warm, started: started)
                        }
                        reply += chunk
                    case let .usage(usage):
                        if brain.capabilities.reportsUsage {
                            record(usage, brain: brain.kind, model: model, auto: true)
                        }
                    case .finished: break
                    }
                }
                servedBrainKinds.insert(brain.kind)
            } catch {
                if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                    Log.write("otomatik kontrol hatası: \(error.localizedDescription)")
                    append(.error, error.localizedDescription)
                }
                return
            }

            let trimmed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.contains(Self.silentToken) else { return }
            history.append(turn)
            history.append(Turn(role: "assistant", text: trimmed))
            trimHistory()
            append(.auto, trimmed)
            NSSound(named: "Tink")?.play()
        }
    }

    private func finishRequest() {
        requestTask = nil
        requestIsAuto = false
        updateStatus()
    }

    // MARK: - İstem ve geçmiş

    private func systemPrompt() -> String {
        var prompt = """
        Sen kullanıcının Mac ekranında seçtiği alanı izleyen, gerçek zamanlı çalışan bir yardımcısın. \
        Kullanıcı mesajlarında (değiştiyse) o alanın güncel hâli gelir: ya ekrandan okunan yazılar \
        (uygulama adı, pencere, seçili metin ve alandaki metin) ya da ekran görüntüsü. Bu, kullanıcının o an \
        gördüğü şeydir. Okunan yazılar arayüzden çıkarıldığı için düğme adları, menüler gibi parçalar da içerebilir; \
        asıl içeriğe odaklan.

        Kullanıcı Türk. İngilizce kaynaklarla çalışıyor ama İngilizcesi orta seviyede. Bu yüzden:
        - Her zaman Türkçe yanıt ver. Kısa, net ve doğrudan ol; uzun giriş yapma.
        - Ekrandaki önemli İngilizce terimleri gerektiğinde orijinaliyle parantez içinde ver.
        - Çeviri istendiğinde doğal Türkçe kullan, kelimesi kelimesine çevirme.
        - Ekranda olmayan bir şeyi uydurma. Alandaki metin boşsa ya da anlamsızsa bunu söyle; gerekirse \
        ⌃⌘⇧4 ile alanın görüntüsünü panoya almasını öner.
        - Yanıt panelde gösterilir: kısa paragraflar ve gerekirse madde işaretleri kullan, başlık kullanma.
        """
        let instruction = standingInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !instruction.isEmpty {
            prompt += """


            Kullanıcının kalıcı talimatı aşağıda. Bu talimat yukarıdaki genel kurallardan önce gelir; çelişirse talimata uy. \
            Her yanıtında uygula: kullanıcının sorularında, panodan gelenlerde ve (açıksa) otomatik izlemede.
            <kalici_talimat>
            \(instruction)
            </kalici_talimat>
            """
        }
        if isWatchEnabled {
            prompt += "\n\n\"[Otomatik izleme]\" ile başlayan mesajlar kullanıcıdan değil, izleme sisteminden gelir. Gerçekten yararlı yeni bir şey yoksa yalnızca \(Self.silentToken) yaz."
        }
        return prompt
    }

    /// Otomatik kontrollerde gönderilen en fazla mesaj sayısı (yeni gözlem dahil).
    private let autoHistoryTurns = 5

    private func apiMessages(appending extra: Turn? = nil, lastTurns: Int? = nil) -> [[String: Any]] {
        var turns = history
        if let extra { turns.append(extra) }
        if let lastTurns, turns.count > lastTurns {
            turns = Array(turns.suffix(lastTurns))
            while turns.first?.role == "assistant" { turns.removeFirst() }
        }

        // Yalnızca son birkaç ekran gözlemini tam tut; eskiler token yakmasın.
        var imagesLeft = observationsKeptInHistory
        var textsLeft = observationsKeptInHistory
        var result: [[String: Any]] = []
        for turn in turns.reversed() {
            var content: [[String: Any]] = []
            if let image = turn.imageBase64 {
                if imagesLeft > 0 {
                    content.append(Content.jpeg(base64: image))
                    imagesLeft -= 1
                } else {
                    content.append(Content.text("[eski görüntü kaldırıldı]"))
                }
            }
            if let screen = turn.screenText {
                if textsLeft > 0 {
                    content.append(Content.text("[Ekranın güncel hâli]\n\(screen)"))
                    textsLeft -= 1
                } else {
                    content.append(Content.text("[eski ekran metni kaldırıldı]"))
                }
            }
            content.append(Content.text(turn.text))
            result.append(["role": turn.role, "content": content])
        }
        return result.reversed()
    }

    private func trimHistory() {
        while history.count > maxTurns {
            history.removeFirst(2)
        }
        while history.first?.role == "assistant" { history.removeFirst() }
    }

    // MARK: - Maliyet

    /// - Parameters:
    ///   - brain: Maliyetin hangi fiyat tablosuyla hesaplanacağını belirler.
    ///   - model: Claude modeli; yalnızca Claude API yolunda kullanılır.
    /// - Note: Kullanım her durumda kaydedilir; tutar toplamı fiyatı bilinen isteklerden oluşur.
    private func record(_ usage: Usage, brain: BrainKind, model: ClaudeModel, auto: Bool) {
        sessionUsage = sessionUsage + usage
        let label: String
        let costText: String
        switch brain {
        case .claudeAPI:
            let cost = usage.cost(model)
            sessionCost += cost
            if auto { autoCost += cost }
            label = model.rawValue
            costText = "≈ \(Self.formatCost(cost))"
        case .deepSeekAPI:
            // Fiyatlar tek yerde: DeepSeekPricing (milyon token başına USD).
            let cost = usage.deepSeekCost()
            sessionCost += cost
            if auto { autoCost += cost }
            label = settings.resolvedDeepSeekModel
            costText = "≈ \(Self.formatCost(cost))"
        default:
            // Abonelik beyinleri buraya gelmez (reportsUsage false); OpenAI'nin fiyat tablosu yok.
            costUnknown = true
            label = settings.resolvedOpenAIModel
            costText = "tutar bilinmiyor"
        }
        Log.write("kullanım (\(auto ? "otomatik" : "soru"), \(label)): giriş \(usage.input), önbelleğe yazılan \(usage.cacheWrite), önbellekten okunan \(usage.cacheRead), çıkış \(usage.output), \(costText)")
    }

    private func resetCost() {
        sessionCost = 0
        autoCost = 0
        sessionUsage = Usage()
        costUnknown = false
    }

    static func formatCost(_ value: Double) -> String {
        if value < 0.01 { return "<$0,01" }
        return "$" + String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",")
    }

    private func append(_ kind: ChatEntry.Kind, _ text: String) {
        entries.append(ChatEntry(kind: kind, text: text))
    }

    private func updateStatus(thinking: Bool = false) {
        let new: Status
        if thinking { new = .thinking }
        else if region != nil && isWatchEnabled && isAutoWatchSupported { new = .watching }
        else { new = .idle }
        if status != new {
            status = new
            onStatusChange?(new)
        }
    }
}
