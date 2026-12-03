import AppKit
import Foundation

/// Abonelik beyinlerinin kullandığı resmî CLI'lar. Ghostlens bunları uygulama içinden kurar ve
/// girişlerini başlatır; kimlik doğrulama tamamen CLI'ın kendisinde kalır.
///
/// - Note: Ghostlens hiçbir oturum/token dosyasını okumaz, saklamaz, taşımaz. Kurulum resmî betikle
///   kullanıcı dizinine (`~/.local/bin`) yapılır; sudo istenmez. Betikler indirdikleri ikiliyi
///   yayıncının SHA-256 özetiyle kendileri doğrular.
enum CLIProvider: String, CaseIterable, Identifiable {
    case claude
    case codex

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex CLI"
        }
    }

    var brainKind: BrainKind {
        switch self {
        case .claude: return .claudeSubscription
        case .codex: return .chatGPTSubscription
        }
    }

    /// Resmî kurulum betiği.
    /// - Claude: https://claude.ai/install.sh (docs.claude.com kurulum sayfası).
    /// - Codex: https://chatgpt.com/codex/install.sh (github.com/openai/codex README;
    ///   kaynak: `scripts/install/install.sh`).
    var installScriptURL: URL {
        switch self {
        case .claude: return URL(string: "https://claude.ai/install.sh")!
        case .codex: return URL(string: "https://chatgpt.com/codex/install.sh")!
        }
    }

    /// Betiğin yönlendirmelerden sonra gelebileceği resmî alan adları. Başka bir yere
    /// yönlenirse betik çalıştırılmaz.
    var trustedScriptHosts: Set<String> {
        switch self {
        case .claude: return ["claude.ai", "downloads.claude.ai", "storage.googleapis.com"]
        // chatgpt.com/codex/install.sh, OpenAI'ın dağıtım adresine yönlenir.
        case .codex: return ["chatgpt.com", "releases.openai.com", "raw.githubusercontent.com", "github.com"]
        }
    }

    /// Betiği çalıştıracak yorumlayıcı (betiğin kendi shebang'i ile aynı).
    var interpreter: URL {
        switch self {
        case .claude: return URL(fileURLWithPath: "/bin/bash")
        case .codex: return URL(fileURLWithPath: "/bin/sh")
        }
    }

    /// Yedek: elle kurulum sayfası.
    var manualSetupURL: URL {
        switch self {
        case .claude: return URL(string: "https://docs.claude.com/en/docs/claude-code/setup")!
        case .codex: return URL(string: "https://github.com/openai/codex#installing-and-running-codex-cli")!
        }
    }

    /// Tarayıcı girişini başlatan argümanlar.
    /// - Claude 2.1.x: `claude auth login --claudeai` (abonelik; konsol/API faturası değil).
    /// - Codex: `codex login` (ChatGPT ile giriş; 127.0.0.1:1455 üzerinden geri dönüş bekler).
    var loginArguments: [String] {
        switch self {
        case .claude: return ["auth", "login", "--claudeai"]
        case .codex: return ["login"]
        }
    }

    /// Giriş sırasında tarayıcı bir kod gösterirse CLI bunu stdin'den kabul eder mi.
    /// Claude "Paste code here if prompted" der; Codex yalnızca yerel geri dönüşü bekler.
    var acceptsPastedCode: Bool { self == .claude }

    /// CLI tarayıcıyı GUI uygulamasından başlatıldığında da kendisi açıyor mu.
    /// Bu Mac'te denendi: Claude açtı; Codex (0.173.0) adresi yazdı ama sayfa açılmadı.
    /// Açmayan sağlayıcıda adresi Ghostlens açar.
    var opensBrowserItself: Bool { self == .claude }

    func executableURL() -> URL? {
        switch self {
        case .claude: return ClaudeCodeClient.executableURL
        case .codex: return CodexClient.executableURL()
        }
    }

    func environment(for executable: URL) -> [String: String] {
        switch self {
        case .claude: return ClaudeCodeClient.environment(for: executable)
        case .codex: return CodexClient.environment()
        }
    }

    /// Betik ortamı: etkileşimsiz, renksiz; kullanıcı dizinindeki kurulum yeri PATH'te.
    func installEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        for key in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "OPENAI_API_KEY", "CODEX_API_KEY"] {
            environment.removeValue(forKey: key)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        environment["PATH"] = ["\(home)/.local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
                               "/opt/homebrew/bin", "/usr/local/bin"].joined(separator: ":")
        environment["NO_COLOR"] = "1"
        environment["TERM"] = "dumb"
        if self == .codex {
            // Betik "Codex'i şimdi başlat?" gibi soruları sormaz, varsayılanı (hayır) seçer.
            environment["CODEX_NON_INTERACTIVE"] = "1"
        }
        return environment
    }

    func status() async -> BrainStatus {
        switch self {
        case .claude: return await ClaudeCodeBrain(model: AppSettings.shared.model).status()
        case .codex: return await CodexBrain().status()
        }
    }

    /// Kısa bir istekle uçtan uca dener; nil başarı demektir.
    func verify() async -> String? {
        switch self {
        case .claude:
            // Kalıcı oturum eski girişle açılmış olabilir; sonraki istek yenisini başlatsın.
            await ClaudeCodeSession.shared.close(reason: "giriş yenilendi")
            let model = AppSettings.shared.model
            return await ClaudeCodeBrain(model: model).test(model: model)
        case .codex:
            return await CodexBrain().test(model: AppSettings.shared.model)
        }
    }
}

// MARK: - Saf yardımcılar (test edilir)

enum CLISetupSupport {
    /// Betik dosyası için üst sınır; resmî betikler birkaç on KB'tır.
    static let maxScriptBytes = 1_000_000

    enum ScriptProblem: Equatable {
        case badStatus(Int)
        case untrustedHost(String)
        case tooLarge
        case notAScript
    }

    /// İndirilen betik çalıştırılmadan önce denetlenir: başarılı yanıt, resmî alan adı (HTTPS),
    /// makul boyut ve kabuk betiği başlığı.
    static func validateScript(data: Data, finalURL: URL?, statusCode: Int,
                               trustedHosts: Set<String>) -> ScriptProblem? {
        guard statusCode == 200 else { return .badStatus(statusCode) }
        guard let finalURL, finalURL.scheme == "https", let host = finalURL.host?.lowercased(),
              trustedHosts.contains(host) else {
            return .untrustedHost(finalURL?.host ?? "?")
        }
        guard data.count <= maxScriptBytes else { return .tooLarge }
        guard data.starts(with: Data("#!".utf8)),
              let text = String(data: data, encoding: .utf8),
              let firstLine = text.split(separator: "\n", maxSplits: 1).first,
              firstLine.contains("sh") else {
            return .notAScript
        }
        return nil
    }

    /// Terminal renk/imleç kodlarını temizler.
    static func stripANSI(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\u{1B}\\][^\u{07}]*\u{07}", with: "", options: .regularExpression)
    }

    /// Ham çıktıyı ekranda gösterilecek satırlara böler.
    static func lines(from chunk: String) -> [String] {
        stripANSI(chunk)
            .components(separatedBy: CharacterSet(charactersIn: "\r\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Giriş komutunun yazdığı yetkilendirme adresi (tarayıcı açılmazsa elle açmak için).
    static func loginURL(in line: String) -> URL? {
        guard let range = line.range(of: "https://[^\\s\"'<>]+", options: .regularExpression),
              let url = URL(string: String(line[range])),
              let host = url.host?.lowercased() else { return nil }
        // Yalnızca sağlayıcıların kendi giriş sayfaları; çıktıdaki belge bağlantıları değil.
        let allowed = ["claude.ai", "claude.com", "console.anthropic.com", "auth.openai.com", "chatgpt.com"]
        guard allowed.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return nil }
        guard url.path.contains("auth") || url.path.contains("login") || url.query != nil else { return nil }
        return url
    }

    /// Hata özeti: son birkaç anlamlı satır.
    static func summary(of lines: [String], limit: Int = 3) -> String {
        let meaningful = lines.filter { !$0.hasPrefix("==>") }
        let tail = (meaningful.isEmpty ? lines : meaningful).suffix(limit)
        let text = tail.joined(separator: "\n")
        return text.count > 400 ? String(text.suffix(400)) : text
    }

    /// Codex `login status` API anahtarıyla girişte de 0 döner; abonelik için bu yeterli değil.
    static func codexUsesAPIKey(_ output: String) -> Bool {
        output.lowercased().contains("api key configured")
    }
}

// MARK: - Süreç

/// Çıktısını satır satır yayan, stdin'e yazılabilen süreç sarmalayıcısı.
final class StreamingProcess: @unchecked Sendable {
    private let process = Process()
    private let output = Pipe()
    private let input = Pipe()
    private let lock = NSLock()
    private var pending = ""

    init(executable: URL, arguments: [String], environment: [String: String], directory: URL? = nil) {
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        if let directory { process.currentDirectoryURL = directory }
        process.standardOutput = output
        process.standardError = output
        process.standardInput = input
    }

    var isRunning: Bool { process.isRunning }

    /// Süreci başlatır ve bitene kadar bekler; her satır `onLine` ile ana iş parçacığına gelir.
    func run(onLine: @escaping @MainActor (String) -> Void) async throws -> Int32 {
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            guard let self else { return }
            let complete = self.append(String(decoding: data, as: UTF8.self))
            for line in CLISetupSupport.lines(from: complete) {
                Task { @MainActor in onLine(line) }
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { [weak self] process in
                guard let self else { return }
                self.output.fileHandleForReading.readabilityHandler = nil
                let rest = self.output.fileHandleForReading.readDataToEndOfFile()
                let tail = self.flush(String(decoding: rest, as: UTF8.self))
                for line in CLISetupSupport.lines(from: tail) {
                    Task { @MainActor in onLine(line) }
                }
                continuation.resume(returning: process.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                output.fileHandleForReading.readabilityHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }

    func write(_ text: String) {
        guard process.isRunning, let data = (text + "\n").data(using: .utf8) else { return }
        try? input.fileHandleForWriting.write(contentsOf: data)
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }

    /// Yarım kalan satırı bir sonraki parçaya saklar; tamamlanan kısmı döndürür.
    private func append(_ chunk: String) -> String {
        lock.lock(); defer { lock.unlock() }
        pending += chunk
        // "Paste code here if prompted >" gibi satır sonu olmayan istemler de görünsün diye
        // kısa bir parça satır sonu beklemeden yayılır.
        guard let cut = pending.lastIndex(where: { $0 == "\n" || $0 == "\r" }) else {
            if pending.hasSuffix("> ") || pending.hasSuffix(": ") {
                defer { pending = "" }
                return pending
            }
            return ""
        }
        let complete = String(pending[...cut])
        pending = String(pending[pending.index(after: cut)...])
        return complete
    }

    private func flush(_ chunk: String) -> String {
        lock.lock(); defer { lock.unlock() }
        let rest = pending + chunk
        pending = ""
        return rest
    }
}

// MARK: - Akış

/// Ayarlar'daki "Kur ve bağlan" akışı: gerekirse kurar, tarayıcıda girişi başlatır, girişi
/// birkaç saniyede bir yoklar ve sonunda kısa bir istekle uçtan uca dener.
/// Ayarlar penceresi kapansa da sürer; her sağlayıcı için tek örnek vardır.
@MainActor
final class CLISetup: ObservableObject {
    static let claude = CLISetup(provider: .claude)
    static let codex = CLISetup(provider: .codex)

    static func shared(for provider: CLIProvider) -> CLISetup {
        provider == .claude ? claude : codex
    }

    enum Stage: Int, Comparable {
        case install, signIn, verify
        static func < (a: Stage, b: Stage) -> Bool { a.rawValue < b.rawValue }
    }

    enum Phase: Equatable {
        /// Henüz bakılmadı.
        case idle
        case checking
        case notInstalled
        /// Kurulu ama giriş yok (ya da durum okunamadı). Metin kısa açıklamadır.
        case notSignedIn(String)
        /// Giriş var; henüz denenmedi.
        case signedIn
        case installing
        case signingIn
        case verifying
        /// Uçtan uca denendi, yanıt geldi.
        case working
        case failed(Stage, String)

        var isBusy: Bool {
            switch self {
            case .checking, .installing, .signingIn, .verifying: return true
            default: return false
            }
        }
    }

    let provider: CLIProvider
    @Published private(set) var phase: Phase = .idle {
        didSet {
            if phase != oldValue { Log.write("cli[\(provider.rawValue)] \(oldValue) → \(phase)") }
        }
    }
    /// Kurulum/giriş çıktısı (son satırlar). Ayrıntılar bölümünde gösterilir.
    @Published private(set) var log: [String] = []
    /// O anki adımın kısa açıklaması.
    @Published private(set) var activity = ""
    /// Giriş komutunun yazdığı adres; tarayıcı açılmazsa elle açılır.
    @Published private(set) var loginURL: URL?
    /// Bu akışta kurulum adımı yapıldı mı (adım göstergesi için).
    @Published private(set) var didInstall = false

    private var flow: Task<Void, Never>?
    private var current: StreamingProcess?

    /// Giriş bekleme sınırı; tarayıcıda onay bu sürede verilmezse akış durur.
    private let signInTimeout: TimeInterval = 20 * 60
    private let installTimeout: TimeInterval = 15 * 60
    private let pollInterval: TimeInterval = 3
    private let logLimit = 200

    private init(provider: CLIProvider) {
        self.provider = provider
    }

    private func t(_ tr: String, _ en: String) -> String { L10n.t(tr, en) }

    // MARK: Eylemler

    /// Durumu sessizce tazeler. Akış sürüyorsa dokunmaz; "Çalışıyor" bilgisini korur.
    func refresh() {
        guard !phase.isBusy else { return }
        let previous = phase
        if case .idle = previous { phase = .checking }
        Task { @MainActor in
            let status = await provider.status()
            guard !phase.isBusy || phase == .checking else { return }
            switch status {
            case .ready:
                phase = (previous == .working) ? .working : .signedIn
            case .notInstalled:
                phase = .notInstalled
            case let .notSignedIn(text), let .unavailable(text), let .missingCredential(text):
                if case .failed = previous { return } // görünür hatayı silme
                phase = .notSignedIn(text)
            }
        }
    }

    /// Tek tık: gerekiyorsa kur, giriş yoksa giriş yap, sonra dene.
    /// - Parameter forceInstall: Yalnız test kancası için: CLI başka yerde bulunsa da resmî kurulumu çalıştırır.
    func connect(forceInstall: Bool = false) {
        guard flow == nil else { return }
        log = []
        loginURL = nil
        didInstall = false
        flow = Task { @MainActor in
            defer {
                flow = nil
                current = nil
                activity = ""
            }
            do {
                if forceInstall || provider.executableURL() == nil {
                    didInstall = true
                    try await install()
                }
                try Task.checkCancellation()
                if try await !isSignedIn() {
                    try await signIn()
                }
                try Task.checkCancellation()
                try await verifyStage()
            } catch is CancellationError {
                appendLog(t("İptal edildi.", "Cancelled."))
                phase = .idle
                refresh()
            } catch let failure as Failure {
                phase = .failed(failure.stage, failure.message)
            } catch {
                phase = .failed(.install, error.localizedDescription)
            }
        }
    }

    /// Yalnızca uçtan uca dener ("Test et").
    func test() {
        guard flow == nil else { return }
        flow = Task { @MainActor in
            defer { flow = nil; activity = "" }
            do {
                try await verifyStage()
            } catch let failure as Failure {
                phase = .failed(failure.stage, failure.message)
            } catch {
                phase = .idle
                refresh()
            }
        }
    }

    func cancel() {
        current?.terminate()
        flow?.cancel()
    }

    /// Tarayıcı bir kod gösterdiyse giriş komutuna iletir (yalnızca Claude).
    /// Kod Ghostlens'te saklanmaz; doğrudan CLI'ın stdin'ine yazılır.
    func submitCode(_ code: String) {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, phase == .signingIn else { return }
        current?.write(trimmed)
        appendLog(t("Kod giriş komutuna iletildi.", "Code passed to the sign-in command."))
    }

    func openLoginPage() {
        if let loginURL { NSWorkspace.shared.open(loginURL) }
    }

    // MARK: Adımlar

    private struct Failure: Error {
        let stage: Stage
        let message: String
    }

    private func install() async throws {
        phase = .installing
        activity = t("Resmî kurulum betiği indiriliyor…", "Downloading the official installer…")
        appendLog("→ \(provider.installScriptURL.absoluteString)")

        let request = URLRequest(url: provider.installScriptURL, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 30)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Failure(stage: .install,
                          message: t("Kurulum betiği indirilemedi. İnternet bağlantını denetle.",
                                     "Couldn't download the installer. Check your internet connection.")
                            + "\n" + error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if let problem = CLISetupSupport.validateScript(data: data, finalURL: response.url, statusCode: status,
                                                        trustedHosts: provider.trustedScriptHosts) {
            let detail: String
            switch problem {
            case let .badStatus(code): detail = "HTTP \(code)"
            case let .untrustedHost(host): detail = t("beklenmeyen adres: \(host)", "unexpected host: \(host)")
            case .tooLarge: detail = t("dosya beklenenden büyük", "file larger than expected")
            case .notAScript: detail = t("dosya kurulum betiği değil", "not an installer script")
            }
            throw Failure(stage: .install,
                          message: t("İndirilen kurulum betiği doğrulanamadı, çalıştırılmadı (\(detail)).",
                                     "The downloaded installer failed validation and was not run (\(detail))."))
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ghostlens-setup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let script = directory.appendingPathComponent("install.sh")
        try data.write(to: script, options: .atomic)

        activity = t("\(provider.displayName) indiriliyor ve kuruluyor… Bu bir iki dakika sürebilir.",
                     "Downloading and installing \(provider.displayName)… This can take a minute or two.")
        let process = StreamingProcess(executable: provider.interpreter, arguments: [script.path],
                                       environment: provider.installEnvironment(), directory: directory)
        current = process
        let code = try await runWithTimeout(process, timeout: installTimeout)
        current = nil
        try Task.checkCancellation()
        guard code == 0 else {
            throw Failure(stage: .install,
                          message: t("Kurulum tamamlanamadı (çıkış \(code)).", "Installation failed (exit \(code)).")
                            + "\n" + CLISetupSupport.summary(of: log))
        }
        guard provider.executableURL() != nil else {
            throw Failure(stage: .install,
                          message: t("Kurulum bitti ama \(provider.displayName) beklenen yerde (~/.local/bin) bulunamadı.",
                                     "Installation finished but \(provider.displayName) wasn't found in ~/.local/bin."))
        }
        appendLog(t("✓ \(provider.displayName) kuruldu.", "✓ \(provider.displayName) installed."))
    }

    private func isSignedIn() async throws -> Bool {
        if case .ready = await provider.status() { return true }
        return false
    }

    private func signIn() async throws {
        guard let executable = provider.executableURL() else {
            throw Failure(stage: .signIn, message: t("\(provider.displayName) bulunamadı.", "\(provider.displayName) not found."))
        }
        phase = .signingIn
        activity = t("Tarayıcıda açılan sayfada hesabınla girişi onayla. Onaylayınca burası kendiliğinden güncellenir.",
                     "Approve the sign-in in the browser page that just opened. This updates on its own once you approve.")
        let process = StreamingProcess(executable: executable, arguments: provider.loginArguments,
                                       environment: provider.environment(for: executable))
        current = process

        // Giriş komutu ayrı bir görevde sürer; bu döngü durumu birkaç saniyede bir yoklar.
        let runner = Task { @MainActor [weak self] () -> Int32 in
            (try? await process.run { line in self?.handleLoginLine(line) }) ?? -1
        }
        let deadline = Date().addingTimeInterval(signInTimeout)
        var signedIn = false
        while Date() < deadline {
            do {
                try await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))
            } catch {
                process.terminate()
                _ = await runner.value
                throw CancellationError()
            }
            if try await isSignedIn() { signedIn = true; break }
            if !process.isRunning { break }
        }
        if signedIn {
            // CLI genelde kendisi çıkar; çıkmazsa kısa bir süre sonra kapatılır.
            for _ in 0..<10 where process.isRunning {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            process.terminate()
            _ = await runner.value
        } else {
            let timedOut = process.isRunning
            process.terminate()
            let code = await runner.value
            if try await isSignedIn() { signedIn = true } else if timedOut {
                throw Failure(stage: .signIn,
                              message: t("Giriş \(Int(signInTimeout / 60)) dakika içinde tamamlanmadı. Yeniden dene.",
                                         "Sign-in wasn't completed within \(Int(signInTimeout / 60)) minutes. Try again."))
            } else {
                throw Failure(stage: .signIn,
                              message: t("Giriş tamamlanmadı (çıkış \(code)).", "Sign-in didn't complete (exit \(code)).")
                                + "\n" + CLISetupSupport.summary(of: log))
            }
        }
        current = nil
        loginURL = nil
        appendLog(t("✓ Giriş yapıldı.", "✓ Signed in."))
    }

    private func verifyStage() async throws {
        phase = .verifying
        activity = t("Kısa bir istekle bağlantı deneniyor…", "Testing the connection with a short request…")
        if let error = await provider.verify() {
            try Task.checkCancellation()
            throw Failure(stage: .verify, message: error)
        }
        try Task.checkCancellation()
        phase = .working
    }

    // MARK: Yardımcılar

    private func handleLoginLine(_ line: String) {
        if loginURL == nil, let url = CLISetupSupport.loginURL(in: line) {
            loginURL = url
            // Yetkilendirme adresi günlüğe yazılmaz; tek kullanımlık durum parametresi taşır.
            if provider.opensBrowserItself {
                appendLog(t("Giriş adresi alındı; tarayıcıyı \(provider.displayName) açıyor.",
                            "Got the sign-in address; \(provider.displayName) is opening the browser."))
            } else {
                NSWorkspace.shared.open(url)
                appendLog(t("Giriş sayfası tarayıcıda açıldı.", "Opened the sign-in page in the browser."))
            }
            return
        }
        if line.contains("https://") { return }
        // Adres ayrı satırda geldiği ve günlüğe yazılmadığı için bu yönergeler yalnız kalır;
        // arayüzdeki "Giriş sayfasını yeniden aç" düğmesi aynı işi görür.
        let lower = line.lowercased()
        if lower.contains("browser didn't open") || lower.contains("browser did not open")
            || lower.contains("navigate to this url") || lower.contains("headless machine") { return }
        appendLog(line)
    }

    private func appendLog(_ line: String) {
        Log.write("cli[\(provider.rawValue)] | \(line)")
        log.append(line)
        if log.count > logLimit { log.removeFirst(log.count - logLimit) }
    }

    private func runWithTimeout(_ process: StreamingProcess, timeout: TimeInterval) async throws -> Int32 {
        let watchdog = Task {
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            if !Task.isCancelled { process.terminate() }
        }
        defer { watchdog.cancel() }
        return try await withTaskCancellationHandler {
            try await process.run { [weak self] line in self?.appendLog(line) }
        } onCancel: {
            process.terminate()
        }
    }
}
