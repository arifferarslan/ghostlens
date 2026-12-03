import Dispatch
import Foundation

/// Claude Code CLI'ını tek bir canlı süreçte tutan oturum: süreç bir kez başlar, stdin açık kalır,
/// her soru aynı sürece tek satır stream-json olarak yazılır. Böylece ikinci sorudan itibaren
/// CLI'ın kendi geçmişi ve bağlantısı hazır olduğu için ilk kelime daha erken gelir.
///
/// Eşzamanlılık için `actor` seçildi: süreç, borular ve tur durumu tek yalıtılmış yerde durur;
/// "sor, ısıt, kapat" çağrıları seri hâle gelir ve kilit yönetimi gerekmez. Uzun süren boru
/// okuma/yazma işleri actor'ün dışındaki görevlerde yapılır; actor yalnızca durumu yönetir.
///
/// - Note: Güvenlik kuralları `ClaudeCodeClient` ile aynıdır ve yardımcılar oradan paylaşılır:
///   kabuk yok, `--tools ""`, oturum kalıcılığı ve MCP ayarları kapalı, API anahtarı ortamdan
///   çıkarılır, boş geçici klasör süreç bitince silinir.
actor ClaudeCodeSession {
    /// Tek erişim noktası. Isıtma, istek ve kapatma aynı actor üzerinden yapılır.
    static let shared = ClaudeCodeSession()

    /// Oturumun bağlı olduğu istem ve çaba. Değişirse süreç yeniden başlatılır.
    struct Configuration: Equatable {
        var system: String
        var model: ClaudeModel
        var effort: String
    }

    enum SessionError: LocalizedError {
        case busy
        case notInstalled
        case startFailed(String)
        case processDied(String)
        case timedOut

        var errorDescription: String? {
            switch self {
            case .busy:
                return "Claude Code oturumu başka bir yanıtla meşgul."
            case .notInstalled:
                return L10n.t("Claude Code kurulu değil. Ayarlar › Yapay Zekâ › Claude aboneliği bölümünde \"Kur ve bağlan\"a bas.",
                              "Claude Code is not installed. Open Settings › AI › Claude subscription and click \"Install & connect\".")
            case let .startFailed(detail):
                return "Claude Code oturumu başlatılamadı: \(detail)"
            case let .processDied(detail):
                return "Claude Code süreci beklenmedik şekilde bitti: \(detail)"
            case .timedOut:
                return "Claude Code 120 saniyede yanıt vermedi."
            }
        }

        /// Tek seferlik yola düşmek güvenli mi. Zaman aşımında ikinci bir 120 saniye beklememek,
        /// meşgulken ikinci bir süreç açmamak için düşülmez; iptalde hiç düşülmez.
        var allowsOneShotFallback: Bool {
            switch self {
            case .notInstalled, .startFailed, .processDied: return true
            case .busy, .timedOut: return false
            }
        }
    }

    private struct ActiveTurn {
        /// Akış başına üretilir. Akış kapandıktan sonra gelen gecikmiş bir iptal, yeni turu
        /// yanlışlıkla öldürmesin diye iptal bu simgeyle eşleştirilir.
        let token: UUID
        let id: Int
        let continuation: AsyncThrowingStream<ClaudeCodeClient.Event, Error>.Continuation
    }

    private init() {}

    // MARK: - Durum

    private var configuration: Configuration?
    private var process: Process?
    private var stdinPipe: Pipe?
    private var readerTask: Task<Void, Never>?
    private var stderrTask: Task<String, Never>?
    private var directory: URL?
    private var activeTurn: ActiveTurn?
    /// Her süreçte artar; eski sürecin okuyucusu yeni sürecin durumuna dokunmasın.
    private var generation = 0
    private var turnCounter = 0
    /// Bu süreçte tamamlanan kullanıcı turu sayısı. İlk turda önceki sohbet dökümü eklenir.
    private var turnsInProcess = 0
    /// Süreç istek beklemeden hazır mı; ölçümde "sıcak" sayılır.
    private var warm = false

    /// Süreç bu yapılandırmayla hazır ve istek bekliyorsa true. Ölçümde "soğuk/sıcak" buna dayanır.
    func isWarm(for configuration: Configuration) -> Bool {
        warm && process?.isRunning == true && self.configuration == configuration && activeTurn == nil
    }

    // MARK: - Isıtma ve kapatma

    /// Süreci istek göndermeden başlatır. CLI stdin'den mesaj beklediği için model çağrısı
    /// yapılmaz; abonelik kotası harcanmaz.
    func prepare(_ configuration: Configuration) {
        guard activeTurn == nil else { return }
        if process?.isRunning == true, self.configuration == configuration { return }
        if process != nil || directory != nil {
            Log.write("claude code oturumu: yeniden başlatılıyor (yapılandırma değişti)")
            teardown()
        }
        do {
            try startProcess(configuration)
            Log.write("claude code oturumu: ısıtıldı (\(configuration.model.cliAlias))")
        } catch {
            Log.write("claude code oturumu: ısıtılamadı: \(error.localizedDescription)")
        }
    }

    /// Süreci sonlandırır ve geçici klasörü siler. Sonraki istek yeni süreç başlatır.
    func close(reason: String) {
        guard process != nil || directory != nil || activeTurn != nil else { return }
        if let turn = activeTurn {
            activeTurn = nil
            turn.continuation.finish(throwing: CancellationError())
        }
        teardown()
        Log.write("claude code oturumu: kapatıldı (\(reason))")
    }

    /// Uygulama kapanırken kullanılır: `applicationWillTerminate` dönmeden süreç ve klasör
    /// temizlensin diye aktör işini kısa bir semaforla bekler. Asenkron bekleme şansı yoktur.
    nonisolated func shutdownForTermination() {
        let done = DispatchSemaphore(value: 0)
        Task {
            await self.close(reason: "uygulama kapanıyor")
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }

    // MARK: - Tur

    /// Tek bir kullanıcı turu. Dönen akış, o turun `result` satırına kadar olan olayları verir.
    /// Aynı anda tek tur çalışır; ikinci tur `.busy` hatası alır.
    nonisolated func stream(configuration: Configuration,
                            messages: [[String: Any]]) -> AsyncThrowingStream<ClaudeCodeClient.Event, Error> {
        AsyncThrowingStream { continuation in
            let token = UUID()
            let task = Task {
                await self.beginTurn(token: token, configuration: configuration,
                                     messages: messages, continuation: continuation)
            }
            // Tüketici iptal ederse (durdur düğmesi) süreç yeniden kullanılmaz: turu ve süreci kapat.
            continuation.onTermination = { [weak self] _ in
                task.cancel()
                Task { await self?.cancelTurn(token) }
            }
        }
    }

    private func beginTurn(token: UUID,
                           configuration: Configuration,
                           messages: [[String: Any]],
                           continuation: AsyncThrowingStream<ClaudeCodeClient.Event, Error>.Continuation) {
        guard !Task.isCancelled else {
            continuation.finish(throwing: CancellationError())
            return
        }
        guard activeTurn == nil else {
            continuation.finish(throwing: SessionError.busy)
            return
        }
        // Sistem istemi ya da model değiştiyse eski süreç yeni isteği doğru yanıtlayamaz.
        if process?.isRunning != true || self.configuration != configuration {
            if process != nil || directory != nil {
                Log.write("claude code oturumu: yeniden başlatılıyor (süreç yok ya da yapılandırma değişti)")
                teardown()
            }
            do {
                try startProcess(configuration)
            } catch {
                continuation.finish(throwing: error)
                return
            }
        }
        let input: String
        do {
            // CLI kendi geçmişini tutar; yalnızca yeni kullanıcı turu gider. Sürecin ilk turunda
            // önceki sohbet (varsa) düz metin dökümü olarak eklenir.
            input = try ClaudeCodeClient.userMessageLine(messages, includeTranscript: turnsInProcess == 0)
        } catch {
            continuation.finish(throwing: error)
            return
        }
        guard let stdinPipe else {
            continuation.finish(throwing: SessionError.processDied("girdi borusu yok"))
            return
        }

        turnCounter += 1
        let turn = ActiveTurn(token: token, id: turnCounter, continuation: continuation)
        activeTurn = turn
        warm = false

        let data = Data((input + "\n").utf8)
        let writer = stdinPipe.fileHandleForWriting
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try writer.write(contentsOf: data)
            } catch {
                await self?.stdinWriteFailed(turnID: turn.id, message: error.localizedDescription)
            }
        }

        Log.write("claude code oturumu: tur başladı (#\(turn.id), \(configuration.model.cliAlias), \(messages.count) mesaj)")

        // Tur süresi sınırı. Aşılırsa süreç sonlandırılır; sonraki istek yeni süreç başlatır.
        Task.detached(priority: .utility) { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(ClaudeCodeClient.timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.timeoutTurn(turn.id)
        }
    }

    private func stdinWriteFailed(turnID: Int, message: String) {
        guard let turn = activeTurn, turn.id == turnID else { return }
        Log.write("claude code oturumu: girdi yazılamadı (\(message))")
        activeTurn = nil
        teardown()
        turn.continuation.finish(throwing: SessionError.processDied("girdi yazılamadı: \(message)"))
    }

    private func timeoutTurn(_ id: Int) {
        guard let turn = activeTurn, turn.id == id else { return }
        Log.write("claude code oturumu: \(Int(ClaudeCodeClient.timeout)) sn aşıldı, süreç sonlandırılıyor")
        activeTurn = nil
        teardown()
        turn.continuation.finish(throwing: SessionError.timedOut)
    }

    private func cancelTurn(_ token: UUID) {
        // Yalnızca bu akışa ait tur iptal edilir; normal biten eski akışların gecikmiş
        // onTermination çağrıları yeni turu sonlandırmaz.
        guard let turn = activeTurn, turn.token == token else { return }
        Log.write("claude code oturumu: tur iptal edildi, süreç sonlandırılıyor")
        activeTurn = nil
        teardown()
        turn.continuation.finish(throwing: CancellationError())
    }

    // MARK: - Süreç

    private func startProcess(_ configuration: Configuration) throws {
        guard let executable = ClaudeCodeClient.executableURL else { throw SessionError.notInstalled }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ghostlens-oturum-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let process = Process()
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.executableURL = executable
        process.arguments = ClaudeCodeClient.arguments(system: configuration.system,
                                                      effort: configuration.effort,
                                                      model: configuration.model)
        process.environment = ClaudeCodeClient.environment(for: executable)
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.currentDirectoryURL = directory
        do {
            try process.run()
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw SessionError.startFailed(error.localizedDescription)
        }

        generation += 1
        let generation = self.generation
        self.process = process
        self.stdinPipe = stdinPipe
        self.directory = directory
        self.configuration = configuration
        self.turnsInProcess = 0
        self.warm = true

        // stderr ayrı boşaltılır: boru dolarsa süreç kilitlenmesin, en çok 4 KB tutulur.
        stderrTask = Task.detached(priority: .utility) { ClaudeCodeClient.readStderr(stderrPipe) }
        readerTask = Task.detached(priority: .userInitiated) { [weak self] in
            let reader = stdoutPipe.fileHandleForReading
            var buffer = Data()
            while true {
                let chunk = reader.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let newline = buffer.firstIndex(of: 0x0A) {
                    let line = Data(buffer[buffer.startIndex..<newline])
                    buffer.removeFirst(newline - buffer.startIndex + 1)
                    if !line.isEmpty { await self?.receive(line, generation: generation) }
                }
            }
            if !buffer.isEmpty { await self?.receive(buffer, generation: generation) }
            process.waitUntilExit()
            await self?.readerFinished(generation: generation)
        }
        Log.write("claude code oturumu: süreç başladı (\(configuration.model.cliAlias), PID \(process.processIdentifier))")
    }

    private func receive(_ line: Data, generation: Int) {
        guard generation == self.generation, let turn = activeTurn,
              let parsed = ClaudeCodeClient.parse(line) else { return }
        switch parsed {
        case let .text(text):
            turn.continuation.yield(.text(text))
        case let .result(error, stopReason, usage):
            activeTurn = nil
            turnsInProcess += 1
            warm = process?.isRunning == true
            if let error {
                Log.write("claude code oturumu: tur hata verdi: \(ClaudeCodeClient.shorten(error))")
                turn.continuation.finish(throwing: ClaudeCodeClient.ClientError.failed(0, ClaudeCodeClient.shorten(error)))
                return
            }
            if let usage { turn.continuation.yield(.usage(usage)) }
            turn.continuation.yield(.finished(stopReason: stopReason))
            turn.continuation.finish()
        }
    }

    /// stdout kapandı: süreç bitti ya da öldürüldü. Aktif tur varsa yarım tur durumundadır;
    /// süreç yeniden kullanılmaz, sonraki istek yeni süreç başlatır.
    private func readerFinished(generation: Int) async {
        guard generation == self.generation else { return }
        let stderr = stderrTask
        var stderrText = ""
        if let stderr { stderrText = await stderr.value }
        guard generation == self.generation else { return }

        let detail = ClaudeCodeClient.shorten(stderrText)
        let code = process.map { "çıkış kodu \($0.terminationStatus)" } ?? "çıkış kodu yok"
        let turn = activeTurn
        activeTurn = nil
        teardown()
        if let turn {
            Log.write("claude code oturumu: süreç tur sırasında bitti (\(code)) \(detail)")
            turn.continuation.finish(throwing: SessionError.processDied(detail.isEmpty ? code : "\(code): \(detail)"))
        } else {
            Log.write("claude code oturumu: süreç beklenmedik şekilde bitti (\(code))")
        }
    }

    /// Süreci ve boruları kapatır, klasörü siler, durumu sıfırlar. Akışı kapatmak çağırana aittir.
    private func teardown() {
        generation += 1
        if let stdinPipe { try? stdinPipe.fileHandleForWriting.close() }
        if let process, process.isRunning { process.terminate() }
        readerTask?.cancel()
        readerTask = nil
        stderrTask?.cancel()
        stderrTask = nil
        if let directory { try? FileManager.default.removeItem(at: directory) }
        directory = nil
        stdinPipe = nil
        process = nil
        configuration = nil
        turnsInProcess = 0
        warm = false
    }
}
