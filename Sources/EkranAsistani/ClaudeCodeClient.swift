import Foundation

/// Claude Code CLI'ını kullanıcının kendi girişiyle çalıştıran tek seferlik istemci. Her istek
/// için `claude` süreci bir kez başlatılır, stdin'e tek bir stream-json kullanıcı mesajı yazılır,
/// stdout satır satır okunur. Kalıcı oturum (`ClaudeCodeSession`) kullanılamadığında yedek yoldur.
///
/// Çalıştırılabilir dosya bulma, ortam, argümanlar ve satır ayrıştırma `internal static`
/// yardımcılardır; `ClaudeCodeSession` bunları kopyalamadan kullanır.
///
/// - Note: Ghostlens hiçbir token/oturum dosyasını okumaz, saklamaz, taşımaz. Kimlik doğrulama
///   tamamen kurulu CLI'a ve onun kendi oturumuna aittir.
struct ClaudeCodeClient {
    enum Event {
        case text(String)
        case usage(Usage)
        case finished(stopReason: String?)
    }

    /// `claude auth status` sonucu.
    enum SignInState {
        case signedIn
        case notSignedIn
        /// Komut bu CLI sürümünde tanınmadı. Mac'te doğrulanacak.
        case unknown
    }

    enum ClientError: LocalizedError {
        case notInstalled
        case timedOut
        case invalidRequest
        case failed(Int32, String)

        var errorDescription: String? {
            switch self {
            case .notInstalled:
                return L10n.t("Claude Code kurulu değil. Ayarlar › Yapay Zekâ › Claude aboneliği bölümünde \"Kur ve bağlan\"a bas.",
                              "Claude Code is not installed. Open Settings › AI › Claude subscription and click \"Install & connect\".")
            case .timedOut:
                return "Claude Code 120 saniyede yanıt vermedi."
            case .invalidRequest:
                return "Gönderilecek kullanıcı mesajı bulunamadı."
            case let .failed(code, detail):
                let reason = detail.isEmpty ? "çıktı yok" : detail
                return "Claude Code hata verdi (\(code)): \(reason)"
            }
        }
    }

    var model: ClaudeModel

    /// Toplam istek süresi sınırı. Aşılırsa süreç sonlandırılır. Kalıcı oturum da aynı sınırı kullanır.
    static let timeout: TimeInterval = 120

    /// Giriş durumu sorgusunun süresi; Ayarlar açılırken ekran beklemesin.
    private static let signInTimeout: TimeInterval = 5

    // MARK: - Çalıştırılabilir dosya ve ortam

    /// GUI uygulamaları kabuğun PATH'ini almaz; bilinen kurulum yerlerini sırayla dener.
    static var executableURL: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent(".local/bin/claude"),
            home.appendingPathComponent(".claude/local/claude"),
            URL(fileURLWithPath: "/opt/homebrew/bin/claude"),
            URL(fileURLWithPath: "/usr/local/bin/claude"),
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Alt sürecin PATH'ine eklenen dizinler.
    private static var extraPaths: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent(".local/bin").path,
            home.appendingPathComponent(".claude/local").path,
            "/opt/homebrew/bin",
            "/usr/local/bin",
        ]
    }

    /// Ortam kopyası: API anahtarı değişkenleri çıkarılır; aksi halde CLI abonelik yerine
    /// API faturalandırır. PATH zenginleştirilir ki alt süreç araçlarını bulabilsin.
    static func environment(for executable: URL) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "ANTHROPIC_API_KEY")
        environment.removeValue(forKey: "ANTHROPIC_AUTH_TOKEN")
        var paths: [String] = []
        for path in [executable.deletingLastPathComponent().path] + extraPaths where !paths.contains(path) {
            paths.append(path)
        }
        if let current = environment["PATH"] {
            for path in current.split(separator: ":") where !paths.contains(String(path)) {
                paths.append(String(path))
            }
        }
        environment["PATH"] = paths.joined(separator: ":")
        return environment
    }

    // MARK: - Argümanlar

    /// CLI argümanları. Kullanıcı metni asla argümana gömülmez; yalnızca stdin'den gider.
    /// `--tools ""` tüm araçları kapatır (dosya, kabuk ve web erişimi yok). `--bare` bilinçli
    /// olarak kullanılmaz; o mod abonelik girişini okumaz.
    static func arguments(system: String, effort: String, model: ClaudeModel) -> [String] {
        var arguments = [
            "-p",
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--verbose",
            "--include-partial-messages",
            "--tools", "",
            "--no-session-persistence",
            "--strict-mcp-config",
            "--setting-sources", "",
            "--disable-slash-commands",
            "--permission-prompts", "none",
            "--system-prompt", system,
            "--model", model.cliAlias,
        ]
        if Self.effortLevels.contains(effort) {
            arguments += ["--effort", effort]
        }
        return arguments
    }

    /// CLI'ın kabul ettiği çaba düzeyleri. Geçersiz bir değer argümana eklenmez.
    private static let effortLevels = ["low", "medium", "high"]

    // MARK: - Akış

    /// - Parameters:
    ///   - system: Sistem talimatı (argüman olarak gider).
    ///   - messages: Claude Messages biçiminde mesajlar (`role` + `content`).
    ///   - effort: "low" | "medium" | "high".
    func stream(system: String, messages: [[String: Any]], effort: String) -> AsyncThrowingStream<Event, Error> {
        AsyncThrowingStream { continuation in
            guard let executable = Self.executableURL else {
                continuation.finish(throwing: ClientError.notInstalled)
                return
            }
            let input: String
            do {
                input = try Self.userMessageLine(messages)
            } catch {
                continuation.finish(throwing: error)
                return
            }

            let process = Process()
            let stdinPipe = Pipe()
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.executableURL = executable
            process.arguments = Self.arguments(system: system, effort: effort, model: model)
            process.environment = Self.environment(for: executable)
            process.standardInput = stdinPipe
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            Log.write("claude code: istek başladı (\(model.cliAlias), \(messages.count) mesaj)")

            let task = Task.detached(priority: .userInitiated) {
                do {
                    // Her istek kendi boş klasöründe çalışır; süreç bitince silinir.
                    let directory = FileManager.default.temporaryDirectory
                        .appendingPathComponent("ghostlens-\(UUID().uuidString)", isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: directory) }
                    process.currentDirectoryURL = directory

                    try Task.checkCancellation()
                    try process.run()
                    if Task.isCancelled { process.terminate() }
                    let started = Date()

                    // Zaman aşımında süreci sonlandır; stdout kapanınca okuma döngüsü biter.
                    let timeoutTask = Task {
                        do {
                            try await Task.sleep(nanoseconds: UInt64(Self.timeout * 1_000_000_000))
                        } catch {
                            return
                        }
                        if process.isRunning { process.terminate() }
                    }

                    // stderr ayrı okunur: boru dolarsa süreç kilitlenmesin, en çok 4 KB tutulur.
                    let stderrTask = Task.detached(priority: .utility) { Self.readStderr(stderrPipe) }

                    // Tek satır kullanıcı mesajı stdin'den gider; sonra stdin kapatılır.
                    let writer = stdinPipe.fileHandleForWriting
                    try? writer.write(contentsOf: Data((input + "\n").utf8))
                    try? writer.close()

                    var sawResult = false
                    var stopReason: String?
                    var usage: Usage?
                    var resultError: String?

                    func handle(_ line: Data) {
                        guard let parsed = Self.parse(line) else { return }
                        switch parsed {
                        case let .text(text):
                            continuation.yield(.text(text))
                        case let .result(error, reason, parsedUsage):
                            sawResult = true
                            resultError = error
                            if let reason { stopReason = reason }
                            if let parsedUsage { usage = parsedUsage }
                        }
                    }

                    // stdout satır satır: yalnızca tam satırlar JSON olarak çözülür.
                    let reader = stdoutPipe.fileHandleForReading
                    var buffer = Data()
                    while true {
                        let chunk = reader.availableData
                        if chunk.isEmpty { break }
                        buffer.append(chunk)
                        while let newline = buffer.firstIndex(of: 0x0A) {
                            let line = Data(buffer[buffer.startIndex..<newline])
                            buffer.removeFirst(newline - buffer.startIndex + 1)
                            if !line.isEmpty { handle(line) }
                        }
                    }
                    if !buffer.isEmpty { handle(buffer) }

                    process.waitUntilExit()
                    timeoutTask.cancel()
                    let stderrText = await stderrTask.value
                    try? reader.close()

                    if Task.isCancelled { throw CancellationError() }
                    if Date().timeIntervalSince(started) >= Self.timeout { throw ClientError.timedOut }
                    if let resultError {
                        throw ClientError.failed(process.terminationStatus, Self.shorten(resultError))
                    }
                    if !sawResult {
                        throw ClientError.failed(process.terminationStatus, Self.shorten(stderrText))
                    }
                    if let usage { continuation.yield(.usage(usage)) }
                    continuation.yield(.finished(stopReason: stopReason))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
                if process.isRunning { process.terminate() }
            }
        }
    }

    /// stdout'tan gelen tek bir stream-json satırının anlamı. Tek seferlik yol ve kalıcı oturum
    /// aynı ayrıştırmayı kullanır; tanınmayan satırlar (system, assistant, …) nil döner.
    enum ParsedLine {
        case text(String)
        case result(error: String?, stopReason: String?, usage: Usage?)
    }

    static func parse(_ line: Data) -> ParsedLine? {
        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = json["type"] as? String else { return nil }
        switch type {
        case "stream_event":
            // Metin parçaları: iç içe olaydaki content_block_delta / text_delta.
            guard let event = json["event"] as? [String: Any],
                  event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any],
                  delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String else { return nil }
            return .text(text)
        case "result":
            let error: String? = json["is_error"] as? Bool == true
                ? json["result"] as? String ?? "bilinmeyen hata"
                : nil
            var usage: Usage?
            if let raw = json["usage"] as? [String: Any] {
                var parsed = Usage()
                parsed.merge(raw)
                usage = parsed
            }
            return .result(error: error, stopReason: json["stop_reason"] as? String, usage: usage)
        default:
            return nil
        }
    }

    // MARK: - Giriş durumu

    /// Kurulu CLI'ın giriş durumunu sorar. Oturum dosyaları okunmaz; yalnızca komut çalıştırılır.
    /// - Note: `claude auth status` komutu ve çıkış kodu burada doğrulandı; çıktısı farklıysa
    ///   Mac'te kontrol edilecek.
    static func signInState() async -> SignInState {
        guard let executable = Self.executableURL else { return .unknown }
        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = ["auth", "status"]
        process.environment = Self.environment(for: executable)
        process.standardOutput = output
        process.standardError = output

        return await withCheckedContinuation { continuation in
            let completion = SignInCompletion(continuation)

            process.terminationHandler = { process in
                let data = output.fileHandleForReading.readDataToEndOfFile()
                let text = (String(data: data, encoding: .utf8) ?? "").lowercased()
                if completion.wasTimedOut {
                    completion.resume(.unknown)
                } else if process.terminationStatus == 0 {
                    completion.resume(.signedIn)
                } else if text.contains("unknown command") || text.contains("unrecognized")
                            || text.contains("not a valid command") || text.contains("unknown option") {
                    // Komut bu CLI sürümünde yok (Mac'te doğrulanacak).
                    completion.resume(.unknown)
                } else {
                    completion.resume(.notSignedIn)
                }
            }

            do {
                try process.run()
            } catch {
                completion.resume(.unknown)
                return
            }

            DispatchQueue.global().asyncAfter(deadline: .now() + Self.signInTimeout) {
                if completion.markTimedOut() && process.isRunning { process.terminate() }
            }
        }
    }

    /// Giriş durumu sorgusunun yanıtını ve zaman aşımını tek kilitten yönetir. Süreç sonlanma
    /// işleyicisi ile gecikmeli sonlandırma `@Sendable` kapanışlardan çağrılır; yanıt bir kez döner.
    private final class SignInCompletion: @unchecked Sendable {
        private let lock = NSLock()
        private let continuation: CheckedContinuation<SignInState, Never>
        private var finished = false
        private var timedOut = false

        init(_ continuation: CheckedContinuation<SignInState, Never>) {
            self.continuation = continuation
        }

        func resume(_ state: SignInState) {
            lock.lock()
            let shouldResume = !finished
            if shouldResume { finished = true }
            lock.unlock()
            if shouldResume { continuation.resume(returning: state) }
        }

        /// Zamanlayıcı henüz yanıt verilmediyse `true` döner; süreç buna göre sonlandırılır.
        func markTimedOut() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return false }
            timedOut = true
            return true
        }

        /// Sonlanma işleyicisi geldiğinde sürenin aşılıp aşılmadığını söyler.
        var wasTimedOut: Bool {
            lock.lock()
            defer { lock.unlock() }
            return timedOut
        }
    }

    // MARK: - Girdi

    /// stdin'e yazılacak tek satırlık stream-json kullanıcı mesajı.
    /// Son kullanıcı turunun blokları (metin + satır içi base64 görseller) aynen gider; önceki
    /// turlar yalnızca metin olarak ilk içeriğin başına düz metin hâlinde eklenir.
    /// - Parameter includeTranscript: Kalıcı oturumda yalnızca ilk turda true olur; sonraki
    ///   turlarda CLI kendi geçmişini tuttuğu için eski sohbeti tekrar göndermeyiz.
    static func userMessageLine(_ messages: [[String: Any]], includeTranscript: Bool = true) throws -> String {
        guard let lastUserIndex = messages.lastIndex(where: { $0["role"] as? String == "user" }) else {
            throw ClientError.invalidRequest
        }
        var content: [[String: Any]] = []
        if includeTranscript, let transcript = transcript(from: messages[..<lastUserIndex]) {
            content.append(Content.text("<onceki_konusma>\n\(transcript)\n</onceki_konusma>"))
        }
        content.append(contentsOf: userBlocks(messages[lastUserIndex]["content"]))
        guard !content.isEmpty else { throw ClientError.invalidRequest }

        let message: [String: Any] = [
            "type": "user",
            "message": ["role": "user", "content": content],
        ]
        let data = try JSONSerialization.data(withJSONObject: message)
        return String(decoding: data, as: UTF8.self)
    }

    /// Önceki turların düz metin dökümü. Yalnızca metin blokları alınır; eski görseller atılır.
    private static func transcript(from messages: ArraySlice<[String: Any]>) -> String? {
        var lines: [String] = []
        for message in messages {
            let texts = textBlocks(message["content"])
            guard !texts.isEmpty else { continue }
            let label = message["role"] as? String == "assistant" ? "Asistan" : "Kullanıcı"
            lines.append("\(label): \(texts.joined(separator: "\n"))")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n\n")
    }

    /// Mesaj içeriğini blok dizisine çevirir; düz metin ve tek blok da kabul edilir.
    private static func blocks(_ content: Any?) -> [[String: Any]] {
        if let array = content as? [[String: Any]] { return array }
        if let text = content as? String { return [Content.text(text)] }
        if let dictionary = content as? [String: Any] { return [dictionary] }
        return []
    }

    private static func textBlocks(_ content: Any?) -> [String] {
        blocks(content).compactMap { block in
            guard block["type"] as? String == "text" else { return nil }
            return block["text"] as? String
        }
    }

    /// Son kullanıcı turunun blokları: metin ve satır içi base64 görseller. Araçlar kapalı olduğu
    /// için görseller geçici dosyaya yazılmaz; doğrudan mesajın içinde gider.
    private static func userBlocks(_ content: Any?) -> [[String: Any]] {
        blocks(content).compactMap { block in
            guard let type = block["type"] as? String else { return nil }
            switch type {
            case "text":
                return block
            case "image":
                guard let source = block["source"] as? [String: Any],
                      source["type"] as? String == "base64" else { return nil }
                return block
            default:
                return nil
            }
        }
    }

    // MARK: - Yardımcılar

    /// stderr'i boşaltır (boru tıkanmasın) ve en çok 4 KB tutar.
    static func readStderr(_ pipe: Pipe) -> String {
        let handle = pipe.fileHandleForReading
        var data = Data()
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            if data.count < 4096 {
                data.append(chunk.prefix(4096 - data.count))
            }
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// Hata metnini panelde taşmayacak kadar kısaltır.
    static func shorten(_ text: String, limit: Int = 400) -> String {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.count > limit ? String(cleaned.prefix(limit)) + "…" : cleaned
    }
}

extension ClaudeModel {
    /// Claude Code CLI'ının kabul ettiği model takma adı.
    var cliAlias: String {
        switch self {
        case .opus: return "opus"
        case .sonnet: return "sonnet"
        case .haiku: return "haiku"
        }
    }
}
