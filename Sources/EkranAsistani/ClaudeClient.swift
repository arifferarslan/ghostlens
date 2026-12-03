import Foundation

/// Claude Messages API istemcisi (ham HTTP + SSE akışı). Swift için resmi SDK yok.
struct ClaudeClient {
    enum Event {
        case text(String)
        case usage(Usage)
        case finished(stopReason: String?)
    }

    enum ClientError: LocalizedError {
        case missingKey
        case http(Int, String)

        var errorDescription: String? {
            switch self {
            case .missingKey:
                return "Claude API anahtarı girilmemiş. Menü çubuğundan Ayarlar'ı aç."
            case let .http(code, body):
                return "Claude API hatası (\(code)): \(body)"
            }
        }
    }

    var apiKey: String
    var model: ClaudeModel

    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    /// - Parameters:
    ///   - system: Sistem talimatı.
    ///   - messages: API biçiminde mesajlar (`role` + `content`).
    ///   - effort: "low" | "medium" | "high" ...
    func stream(system: String, messages: [[String: Any]], effort: String,
                maxTokens: Int = 16000) -> AsyncThrowingStream<Event, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard !apiKey.isEmpty else { throw ClientError.missingKey }

                    var body: [String: Any] = [
                        "model": model.rawValue,
                        "max_tokens": maxTokens,
                        "stream": true,
                        // Sistem istemi (kalıcı talimat dahil) sabit bir önbellek noktası; üstteki
                        // otomatik önbellek de büyüyen sohbet geçmişini önceki istekten okur.
                        "system": [["type": "text", "text": system, "cache_control": ["type": "ephemeral"]]],
                        "messages": messages,
                        "cache_control": ["type": "ephemeral"],
                        "output_config": ["effort": effort],
                    ]

                    var request = URLRequest(url: Self.endpoint)
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
                    request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
                    if model.supportsDefaultFallback {
                        // Güvenlik sınıflandırıcısı reddederse istek aynı çağrı içinde uygun bir modele devredilir.
                        body["fallbacks"] = "default"
                        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
                    }
                    request.httpBody = try JSONSerialization.data(withJSONObject: body)
                    request.timeoutInterval = 120

                    Log.write("istek: \(model.rawValue), \(messages.count) mesaj")
                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    Log.write("yanıt başladı: HTTP \(status)")
                    if status != 200 {
                        var text = ""
                        for try await line in bytes.lines { text += line }
                        throw ClientError.http(status, Self.errorMessage(from: text))
                    }

                    var stopReason: String?
                    var usage = Usage()
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        guard let data = payload.data(using: .utf8),
                              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              let type = json["type"] as? String else { continue }

                        switch type {
                        case "content_block_delta":
                            if let delta = json["delta"] as? [String: Any],
                               delta["type"] as? String == "text_delta",
                               let text = delta["text"] as? String {
                                continuation.yield(.text(text))
                            }
                        case "message_start":
                            if let raw = (json["message"] as? [String: Any])?["usage"] as? [String: Any] {
                                usage.merge(raw)
                            }
                        case "message_delta":
                            if let delta = json["delta"] as? [String: Any] {
                                stopReason = delta["stop_reason"] as? String ?? stopReason
                            }
                            if let raw = json["usage"] as? [String: Any] { usage.merge(raw) }
                        case "error":
                            let message = (json["error"] as? [String: Any])?["message"] as? String ?? payload
                            throw ClientError.http(status, message)
                        default:
                            break
                        }
                    }
                    continuation.yield(.usage(usage))
                    continuation.yield(.finished(stopReason: stopReason))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Anahtarın ve modelin çalıştığını küçük bir istekle dener. Başarılıysa nil, değilse okunur bir hata döner.
    func ping() async -> String? {
        do {
            for try await _ in stream(system: "Yalnızca 'tamam' yaz.",
                                      messages: [["role": "user", "content": "ping"]],
                                      effort: "low", maxTokens: 64) {}
            return nil
        } catch let ClientError.http(code, message) {
            switch code {
            case 401: return "Anahtar geçersiz. Doğru kopyaladığından emin ol."
            case 403: return "Bu anahtarın bu modele erişimi yok: \(message)"
            case 429: return "İstek sınırına takıldı, biraz sonra tekrar dene."
            case 400 where message.lowercased().contains("credit"):
                return "Hesapta yeterli kredi yok: \(message)"
            default: return "Hata (\(code)): \(message)"
            }
        } catch {
            return error.localizedDescription
        }
    }

    private static func errorMessage(from body: String) -> String {
        if let data = body.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = json["error"] as? [String: Any],
           let message = error["message"] as? String {
            return message
        }
        return body.isEmpty ? "boş yanıt" : String(body.prefix(400))
    }
}

/// Bir isteğin token kullanımı. Akışta önce `message_start`, sonra `message_delta` ile gelir.
struct Usage {
    var input = 0
    var cacheWrite = 0
    var cacheRead = 0
    var output = 0

    mutating func merge(_ raw: [String: Any]) {
        if let v = raw["input_tokens"] as? Int { input = v }
        if let v = raw["cache_creation_input_tokens"] as? Int { cacheWrite = v }
        if let v = raw["cache_read_input_tokens"] as? Int { cacheRead = v }
        if let v = raw["output_tokens"] as? Int { output = v }
    }

    static func + (a: Usage, b: Usage) -> Usage {
        Usage(input: a.input + b.input, cacheWrite: a.cacheWrite + b.cacheWrite,
              cacheRead: a.cacheRead + b.cacheRead, output: a.output + b.output)
    }

    /// Yaklaşık maliyet (USD). Önbelleğe yazma 1,25× giriş fiyatı (5 dakikalık süre).
    func cost(_ model: ClaudeModel) -> Double {
        let p = model.pricePerMTok
        let total = Double(input) * p.input + Double(cacheWrite) * p.input * 1.25
            + Double(cacheRead) * p.cacheRead + Double(output) * p.output
        return total / 1_000_000
    }
}

extension ClaudeModel {
    /// Liste fiyatları, milyon token başına USD.
    var pricePerMTok: (input: Double, output: Double, cacheRead: Double) {
        switch self {
        case .opus: return (4, 20, 0.20)
        case .sonnet: return (2, 10, 0.20)
        case .haiku: return (0.10, 0.50, 0.01)
        }
    }
}

/// API mesaj içeriği yardımcıları.
enum Content {
    static func text(_ text: String) -> [String: Any] {
        ["type": "text", "text": text]
    }

    static func jpeg(base64: String) -> [String: Any] {
        ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": base64]]
    }
}
