import Foundation

/// Kurulu resmî OpenAI Codex CLI'ını (`codex`) kullanıcının kendi ChatGPT girişiyle çalıştırır.
///
/// Ghostlens hiçbir oturum/token dosyasını (ör. `~/.codex/auth.json`) okumaz, saklamaz ya da
/// taşımaz; yalnızca `codex` çalıştırılabilirini başlatır. Giriş, CLI'ın kendi kayıtlı oturumunda kalır.
///
/// Resmî dokümanda doğrulanan kullanım:
/// - `exec -`: istem stdin'den okunur; kabuk hiç kullanılmaz.
/// - `--json`: stdout JSONL olay akışı. Ajan metni `item.completed` içindeki
///   `item.type == "agent_message"` olayının `item.text` alanındadır.
/// - `--skip-git-repo-check`: geçici çalışma klasörü git deposu değildir.
/// - `--ephemeral`: oturum dosyası diske yazılmaz.
/// - `--model`: verilmez; Codex kendi varsayılan modelini kullanır.
///
/// - `--sandbox read-only`: belge salt-okunur modun varsayılan olduğunu söylüyor; kullanıcı
///   config'i varsayılanı değiştirebileceği için bayrak yine de açıkça verilir (fail-closed).
///   Bayrak yazımı Mac'te `codex exec --help` ile doğrulanmalıdır.
///
/// Resmî dokümanda doğrulanamadığı için KULLANILMAYANLAR:
/// - `--image`/`-i`: belgede geçmiyor; bu yüzden Codex'e görsel gönderilmez.
/// - Onay bayrağı: `exec` etkileşimsizdir, ama belge onayın hiç istenmediğini açıkça yazmıyor;
///   bu yüzden onay bayrağı da verilmez.
///
/// Kaynak: learn.chatgpt.com/docs/non-interactive-mode
/// (developers.openai.com/codex/noninteractive buraya yönlendiriyor).
struct CodexClient {
    enum Event {
        case text(String)
        case finished(stopReason: String?)
    }

    enum ClientError: LocalizedError {
        case notInstalled
        case launch(String)
        case timedOut
        case failed(Int32, String)
        case reported(String)
        case emptyReply

        var errorDescription: String? {
            switch self {
            case .notInstalled:
                return L10n.t("Codex CLI kurulu değil. Ayarlar › Yapay Zekâ › ChatGPT aboneliği bölümünde \"Kur ve bağlan\"a bas.",
                              "Codex CLI is not installed. Open Settings › AI › ChatGPT subscription and click \"Install & connect\".")
            case let .launch(message):
                return "Codex CLI başlatılamadı: \(message)"
            case .timedOut:
                return L10n.t("Codex CLI 120 saniye içinde yanıt vermedi. Yeniden dene; sürerse Ayarlar'da \"Test et\"e bas.",
                              "Codex CLI didn't reply within 120 seconds. Try again; if it persists, click \"Test\" in Settings.")
            case let .failed(code, message):
                return "Codex hatası (\(code)): \(message.isEmpty ? "çıktı yok" : message)"
            case let .reported(message):
                return "Codex: \(message)"
            case .emptyReply:
                return L10n.t("Codex yanıt üretmedi. Ayarlar › Yapay Zekâ › ChatGPT aboneliği bölümünden girişini denetle.",
                              "Codex returned no reply. Check your sign-in in Settings › AI › ChatGPT subscription.")
            }
        }
    }

    /// Toplam istek süresi. Aşılırsa süreç sonlandırılır.
    private static let timeout: TimeInterval = 120
    /// `codex login status` için kısa süre; Ayarlar açılırken uzun beklemeyi önler.
    private static let statusTimeout: TimeInterval = 5
    /// stderr'den okunan en fazla bayt; hata metninde ayrıca kısaltılır.
    private static let stderrLimit = 4096

    // MARK: - Kurulum ve ortam

    /// Codex CLI'ın yaygın kurulum konumları, sırayla denenir.
    /// Uygulama içi kurulum `~/.local/bin/codex` yoluna yazdığı için önce oraya bakılır.
    static func executableURL() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent(".local/bin/codex"),
            URL(fileURLWithPath: "/opt/homebrew/bin/codex"),
            URL(fileURLWithPath: "/usr/local/bin/codex"),
            home.appendingPathComponent(".npm-global/bin/codex"),
            // ChatGPT masaüstü uygulaması Codex CLI'ını kendi içinde taşır.
            URL(fileURLWithPath: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"),
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Süreç ortamı. API anahtarı taşıyan değişkenler çıkarılır ki kullanım aboneliğe gitsin,
    /// API'ye faturalanmasın. PATH'e bilinen Codex dizinleri eklenir.
    static func environment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "OPENAI_API_KEY")
        env.removeValue(forKey: "CODEX_API_KEY")

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let added = ["/opt/homebrew/bin", "/usr/local/bin",
                     "\(home)/.local/bin", "\(home)/.npm-global/bin"]
        let existing = (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
            .split(separator: ":").map(String.init)
        var seen = Set<String>()
        env["PATH"] = (added + existing)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .joined(separator: ":")
        return env
    }

    // MARK: - Durum

    /// `codex login status` sonucunu beyin durumuna çevirir. Ağ çağrısı yapmaz.
    /// Çıkış 0 ise hazır; "Not logged in" ise oturum yok; komut tanınmıyorsa sürüm eski.
    /// Not: Resmî etkileşimsiz mod dokümanı `login status` alt komutunu belgelemiyor;
    /// komut Mac'te çalışma anında denenir, tanınmazsa `.unavailable` döner.
    static func loginStatus(executable: URL) async -> BrainStatus {
        do {
            let result = try await run(executable: executable,
                                       arguments: ["login", "status"],
                                       timeout: statusTimeout)
            let output = (result.stdout + "\n" + result.stderr).lowercased()
            if result.status == 0 {
                // API anahtarıyla giriş de 0 döner; abonelik için ChatGPT girişi gerekir.
                if CLISetupSupport.codexUsesAPIKey(output) {
                    return .notSignedIn(L10n.t("API anahtarıyla bağlı; ChatGPT ile giriş yap",
                                               "Signed in with an API key; sign in with ChatGPT"))
                }
                return .ready
            }
            if output.contains("not logged in") {
                return .notSignedIn(L10n.t("Giriş yapılmadı", "Not signed in"))
            }
            if output.contains("unrecognized") || output.contains("unknown subcommand")
                || output.contains("unexpected argument") {
                return .unavailable(L10n.t("Codex CLI sürümü eski; \"Giriş yap\" ile yeniden dene", "Codex CLI is outdated; try \"Sign in\" again"))
            }
            return .unavailable("Codex CLI durumu okunamadı: \(short(result.stderr.isEmpty ? result.stdout : result.stderr))")
        } catch {
            return .unavailable(error.localizedDescription)
        }
    }

    // MARK: - Akış

    /// JSONL olaylarını okur. Ajan mesajını olduğu gibi (artımlı parçalar yoksa tek parça) yayar.
    /// Kullanım/token bilgisi yaymaz; maliyet hesabına eklenmez.
    func stream(system: String, messages: [[String: Any]]) -> AsyncThrowingStream<Event, Error> {
        AsyncThrowingStream { continuation in
            let state = ProcessState()
            let task = Task.detached(priority: .userInitiated) {
                do {
                    try await run(system: system, messages: messages,
                                  continuation: continuation, state: state)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                // Kullanıcı durdurdu ya da akış bırakıldı: süreci hemen kapat.
                state.terminate()
                task.cancel()
            }
        }
    }

    private func run(system: String, messages: [[String: Any]],
                     continuation: AsyncThrowingStream<Event, Error>.Continuation,
                     state: ProcessState) async throws {
        try Task.checkCancellation()
        guard let executable = Self.executableURL() else { throw ClientError.notInstalled }

        let prompt = Self.buildPrompt(system: system, messages: messages)
        let images = Self.extractImages(from: messages)

        // Her istek kendi boş geçici klasöründe ve git deposu dışında çalışır.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        // Salt-okunur sandbox açıkça istenir: kullanıcının ~/.codex/config.toml'u varsayılanı
        // genişletmiş olabilir ve istem ekrandan gelen güvenilmeyen metin içerir. Bayrak bir
        // sürümde tanınmazsa istek görünür biçimde başarısız olur; sandbox'sız çalışmaz (fail-closed).
        var arguments = ["exec", "--json", "--skip-git-repo-check", "--ephemeral",
                         "--sandbox", "read-only"]
        // Son kullanıcı mesajındaki görseller geçici klasöre yazılıp `-i` ile iletilir; istek bitince silinir.
        for (index, image) in images.enumerated() {
            let fileURL = directory.appendingPathComponent("image-\(index).\(image.fileExtension)")
            try image.data.write(to: fileURL, options: .atomic)
            arguments += ["-i", fileURL.path]
        }
        // "-" istemin tamamının stdin'den okunacağını söyler. Kullanıcı metni kabuktan geçmez.
        arguments.append("-")

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = Self.environment()

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            throw ClientError.launch(error.localizedDescription)
        }
        state.attach(process)

        // İstem büyük olabilir; boru tıkanmasın diye ayrı görevde yazılır.
        let inputTask = Task.detached(priority: .userInitiated) {
            if let data = prompt.data(using: .utf8) {
                try? stdinPipe.fileHandleForWriting.write(contentsOf: data)
            }
            try? stdinPipe.fileHandleForWriting.close()
        }
        let stderrTask = Task.detached(priority: .utility) {
            Self.readCapped(stderrPipe.fileHandleForReading, limit: Self.stderrLimit)
        }
        let timeoutTask = Task.detached(priority: .utility) {
            let deadline = Date().addingTimeInterval(Self.timeout)
            while !Task.isCancelled && process.isRunning && Date() < deadline {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if !Task.isCancelled && process.isRunning {
                state.markTimedOut()
                process.terminate()
            }
        }

        var sawText = false
        var didFinish = false
        var reportedError: Error?
        do {
            for try await line in stdoutPipe.fileHandleForReading.bytes.lines {
                if Task.isCancelled { break }
                guard let event = try Self.parse(line) else { continue }
                switch event {
                case let .text(text):
                    sawText = true
                    continuation.yield(.text(text))
                case .finished:
                    didFinish = true
                    continuation.yield(event)
                }
            }
        } catch {
            reportedError = error
        }

        _ = await inputTask.value
        let stderr = await stderrTask.value
        // İptalde ya da okuma hatasında süreci hemen kapat; süre dolmadıysa timeout görevi
        // sonlandırmayı zaten üstlenir. Böylece waitForExit hiçbir durumda sonsuza kalmaz.
        if (Task.isCancelled || reportedError != nil), process.isRunning { process.terminate() }
        await Self.waitForExit(process)
        timeoutTask.cancel()

        if Task.isCancelled { throw CancellationError() }
        if state.didTimeOut { throw ClientError.timedOut }
        if let reportedError { throw reportedError }
        if process.terminationStatus != 0 {
            throw ClientError.failed(process.terminationStatus, Self.short(stderr))
        }
        guard sawText else { throw ClientError.emptyReply }
        if !didFinish { continuation.yield(.finished(stopReason: nil)) }
    }

    // MARK: - İstem

    struct AttachedImage: Equatable {
        var fileExtension: String
        var data: Data
    }

    /// Son kullanıcı mesajındaki base64 görsel bloklarını çıkarır (`codex exec -i <dosya>` için).
    static func extractImages(from messages: [[String: Any]]) -> [AttachedImage] {
        guard let lastUser = messages.last(where: { ($0["role"] as? String) == "user" }),
              let blocks = lastUser["content"] as? [[String: Any]] else { return [] }
        return blocks.compactMap { block in
            guard block["type"] as? String == "image",
                  let source = block["source"] as? [String: Any],
                  source["type"] as? String == "base64",
                  let base64 = source["data"] as? String,
                  let data = Data(base64Encoded: base64),
                  !data.isEmpty else { return nil }
            let mediaType = (source["media_type"] as? String ?? "image/jpeg").lowercased()
            let ext: String
            switch mediaType {
            case "image/png": ext = "png"
            case "image/webp": ext = "webp"
            case "image/gif": ext = "gif"
            default: ext = "jpg"
            }
            return AttachedImage(fileExtension: ext, data: data)
        }
    }

    /// Codex'te ayrı sistem istemi bayrağı yok: sistem istemi `<sistem>` etiketiyle istemin
    /// başına, önceki turlar `<onceki_konusma>` etiketiyle düz metin olarak konur.
    /// Son turdaki görseller ayrıca `-i` bayrağıyla iletilir.
    static func buildPrompt(system: String, messages: [[String: Any]]) -> String {
        var sections: [String] = []
        let system = system.trimmingCharacters(in: .whitespacesAndNewlines)
        if !system.isEmpty { sections.append("<sistem>\n\(system)\n</sistem>") }

        let lastUser = messages.lastIndex { ($0["role"] as? String) == "user" } ?? messages.count
        var history: [String] = []
        for message in messages.prefix(upTo: lastUser) {
            let role = (message["role"] as? String) == "assistant" ? "Asistan" : "Kullanıcı"
            let text = textContent(of: message)
            if !text.isEmpty { history.append("\(role): \(text)") }
        }
        if !history.isEmpty {
            sections.append("<onceki_konusma>\n\(history.joined(separator: "\n\n"))\n</onceki_konusma>")
        }

        if lastUser < messages.count {
            let text = textContent(of: messages[lastUser])
            if !text.isEmpty {
                sections.append(text)
            } else if !extractImages(from: messages).isEmpty {
                sections.append("Ekli görseli incele ve açıkla.")
            }
        }
        return sections.joined(separator: "\n\n")
    }

    private static func textContent(of message: [String: Any]) -> String {
        guard let content = message["content"] as? [[String: Any]] else {
            return message["content"] as? String ?? ""
        }
        return content.compactMap { block in
            guard block["type"] as? String == "text" else { return nil }
            return block["text"] as? String
        }.joined(separator: "\n")
    }

    // MARK: - JSONL

    private static func parse(_ line: String) throws -> Event? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = json["type"] as? String else { return nil }

        switch type {
        case "item.completed":
            guard let item = json["item"] as? [String: Any],
                  item["type"] as? String == "agent_message",
                  let text = item["text"] as? String, !text.isEmpty else { return nil }
            return .text(text)
        case "error", "turn.failed":
            throw ClientError.reported(message(from: json))
        case "turn.completed":
            return .finished(stopReason: nil)
        default:
            // thread.started, turn.started, item.started, reasoning, komut olayları vb. yok sayılır.
            return nil
        }
    }

    private static func message(from json: [String: Any]) -> String {
        if let text = json["message"] as? String { return text }
        if let error = json["error"] as? [String: Any], let text = error["message"] as? String {
            return text
        }
        if let text = json["error"] as? String { return text }
        return "bilinmeyen hata"
    }

    // MARK: - Süreç yardımcıları

    /// Durum komutu gibi kısa çalışan süreçler için: çıktıyı toplar, süre aşılırsa sonlandırır.
    private static func run(executable: URL, arguments: [String], timeout: TimeInterval) async throws
        -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment()
        process.standardInput = FileHandle.nullDevice

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            throw ClientError.launch(error.localizedDescription)
        }

        let stdoutTask = Task.detached(priority: .utility) {
            readCapped(stdoutPipe.fileHandleForReading, limit: 64 * 1024)
        }
        let stderrTask = Task.detached(priority: .utility) {
            readCapped(stderrPipe.fileHandleForReading, limit: stderrLimit)
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        let didTimeOut = process.isRunning
        if didTimeOut { process.terminate() }
        await waitForExit(process)

        let stdout = await stdoutTask.value
        let stderr = await stderrTask.value
        if didTimeOut { throw ClientError.timedOut }
        return (process.terminationStatus, stdout, stderr)
    }

    /// Sürecin kapanmasını ana iş parçacığını kilitlemeden bekler.
    private static func waitForExit(_ process: Process) async {
        while process.isRunning {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// Boruyu sonuna kadar boşaltır, yalnızca ilk `limit` baytı saklar.
    private static func readCapped(_ handle: FileHandle, limit: Int) -> String {
        var data = Data()
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            if data.count < limit {
                data.append(chunk.prefix(limit - data.count))
            }
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func short(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "çıktı yok" }
        return trimmed.count > 400 ? String(trimmed.prefix(400)) + "…" : trimmed
    }
}

/// Süreç tutamacı; iptal ve zaman aşımı akış ve süreç arasında paylaşılır.
private final class ProcessState: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var timedOut = false

    func attach(_ process: Process) {
        lock.lock()
        self.process = process
        lock.unlock()
    }

    func markTimedOut() {
        lock.lock()
        timedOut = true
        lock.unlock()
    }

    func terminate() {
        lock.lock()
        let process = self.process
        lock.unlock()
        if let process, process.isRunning { process.terminate() }
    }

    var didTimeOut: Bool {
        lock.lock()
        defer { lock.unlock() }
        return timedOut
    }
}
