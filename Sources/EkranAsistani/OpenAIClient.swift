import Foundation

/// OpenAI uyumlu Chat Completions istemcisi (ham HTTP + SSE akışı).
/// Aynı istemci OpenAI ve DeepSeek ile kullanılır; fark yalnızca temel adres ve görünen addır.
/// Alan adları resmî dokümandan: developers.openai.com/api/reference/resources/chat/subresources/completions
struct OpenAIClient {
    enum Event {
        case text(String)
        case usage(Usage)
        case finished(stopReason: String?)
    }

    enum ClientError: LocalizedError {
        case missingKey(provider: String)
        case http(provider: String, code: Int, message: String)

        var errorDescription: String? {
            switch self {
            case let .missingKey(provider):
                return "\(provider) API anahtarı girilmemiş. Menü çubuğundan Ayarlar'ı aç."
            case let .http(provider, code, message):
                return OpenAIClient.friendlyError(provider: provider, code: code, message: message)
            }
        }
    }

    /// Sağlayıcının API kökü (ör. `https://api.openai.com/v1`). Yollar buna eklenir.
    var baseURL: URL
    /// Hata metinlerinde görünen kısa sağlayıcı adı ("OpenAI", "DeepSeek").
    var providerName: String
    var apiKey: String
    var model: String
    /// En fazla token alanının adı. OpenAI yeni modellerde `max_completion_tokens`,
    /// DeepSeek ise OpenAI uyumluluğunda `max_tokens` bekler.
    var maxTokensField: String = "max_completion_tokens"

    static let openAIBaseURL = URL(string: "https://api.openai.com/v1")!
    /// DeepSeek OpenAI uyumludur; yol sürüm öneki istemez.
    static let deepSeekBaseURL = URL(string: "https://api.deepseek.com")!

    private var endpoint: URL {
        baseURL.appendingPathComponent("chat").appendingPathComponent("completions")
    }
    private var modelsEndpoint: URL { baseURL.appendingPathComponent("models") }

    /// - Parameters:
    ///   - system: Sistem talimatı; ilk `system` mesajı olarak gönderilir.
    ///   - messages: Claude biçimindeki mesajlar; `openAIMessages` ile çevrilir.
    ///   - maxTokens: Üretilecek en fazla token; alan adı `maxTokensField` ile belirlenir.
    ///   - supportsImages: false ise görsel blokları gönderilmez (DeepSeek).
    /// - Note: Claude'daki `effort` alanının Chat Completions'ta doğrudan karşılığı yok; gönderilmiyor.
    func stream(system: String, messages: [[String: Any]],
                maxTokens: Int = 16000,
                supportsImages: Bool = true) -> AsyncThrowingStream<Event, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard !apiKey.isEmpty else { throw ClientError.missingKey(provider: providerName) }

                    var body: [String: Any] = [
                        "model": model,
                        "messages": Self.openAIMessages(system: system, messages: messages,
                                                        supportsImages: supportsImages),
                        "stream": true,
                        // Son parçada (boş `choices` ile) isteğin toplam kullanımını gönderir.
                        "stream_options": ["include_usage": true],
                    ]
                    body[maxTokensField] = maxTokens

                    var request = URLRequest(url: endpoint)
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    // Anahtar yalnızca başlıkta taşınır; loglanmaz ve hata metnine eklenmez.
                    request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                    request.httpBody = try JSONSerialization.data(withJSONObject: body)
                    request.timeoutInterval = 120

                    Log.write("istek: \(model), \(messages.count) mesaj")
                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    Log.write("yanıt başladı: HTTP \(status)")
                    if status != 200 {
                        var text = ""
                        for try await line in bytes.lines { text += line }
                        throw ClientError.http(provider: providerName, code: status,
                                               message: Self.errorMessage(from: text))
                    }

                    var stopReason: String?
                    var usage: Usage?
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        guard let data = payload.data(using: .utf8),
                              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                        else { continue }

                        // Akış içinde hata da `data:` satırıyla gelebilir.
                        if let error = json["error"] as? [String: Any] {
                            let message = error["message"] as? String ?? payload
                            throw ClientError.http(provider: providerName, code: 0, message: message)
                        }
                        // `usage` yalnızca son parçada dolu gelir; diğer parçalarda null.
                        if let raw = json["usage"] as? [String: Any] {
                            usage = Self.parseUsage(raw)
                        }
                        guard let choices = json["choices"] as? [[String: Any]],
                              let choice = choices.first else { continue }
                        if let reason = choice["finish_reason"] as? String {
                            stopReason = reason
                        }
                        if let delta = choice["delta"] as? [String: Any],
                           let text = delta["content"] as? String, !text.isEmpty {
                            continuation.yield(.text(text))
                        }
                    }
                    if let usage { continuation.yield(.usage(usage)) }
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
                                      maxTokens: 16) {}
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Sağlayıcının sunduğu model kimliklerini `GET /models` ile alır. Sabit liste tutulmaz.
    func models() async throws -> [String] {
        guard !apiKey.isEmpty else { throw ClientError.missingKey(provider: providerName) }
        var request = URLRequest(url: modelsEndpoint)
        request.httpMethod = "GET"
        // Anahtar yalnızca başlıkta taşınır; loglanmaz ve hata metnine eklenmez.
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 30

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw ClientError.http(provider: providerName, code: status,
                                   message: Self.errorMessage(from: body))
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["data"] as? [[String: Any]] else { return [] }
        return items.compactMap { $0["id"] as? String }.sorted()
    }

    /// Sağlayıcının ham hata metnini kısa Türkçe cümleye çevirir.
    /// Kullanıcıya gösterilen 401/402/429 mesajları burada tek yerde tutulur.
    fileprivate static func friendlyError(provider: String, code: Int, message: String) -> String {
        let lower = message.lowercased()
        switch code {
        case 401:
            return "\(provider) anahtarı geçersiz. Doğru kopyaladığından emin ol."
        case 402:
            return "\(provider) bakiyesi yetersiz. Hesabına bakiye yükle."
        case 403:
            return "\(provider): bu anahtarın bu modele erişimi yok."
        case 404:
            return "\(provider): model bulunamadı ya da anahtarın erişimi yok."
        case 429 where lower.contains("quota") || lower.contains("billing")
            || lower.contains("credit") || lower.contains("balance"):
            return "\(provider) hesabında kullanılabilir kota/bakiye yok."
        case 429:
            return "\(provider) hız sınırına takıldı. Biraz sonra tekrar dene."
        case 0:
            return "\(provider) hatası: \(message)"
        default:
            return "\(provider) hatası (\(code)): \(message)"
        }
    }

    // MARK: - Mesaj çevirisi

    /// Claude biçimindeki mesajları OpenAI Chat Completions biçimine çevirir.
    /// Saf bir fonksiyondur: ağ çağrısı yapmaz, anahtarı kullanmaz.
    /// - Sistem istemi ilk `system` mesajı olur; önceki turlar metin olarak kalır.
    /// - `cache_control` gibi Claude'a özgü alanlar atılır.
    /// - `supportsImages` false ise görsel blokları atlanır (DeepSeek).
    /// - Bilinmeyen içerik blokları atlanır ve loga yazılır.
    static func openAIMessages(system: String, messages: [[String: Any]],
                               supportsImages: Bool = true) -> [[String: Any]] {
        var result: [[String: Any]] = [["role": "system", "content": system]]
        for message in messages {
            guard let role = message["role"] as? String else {
                Log.write("OpenAI uyumlu çeviri: rolü olmayan mesaj atlandı")
                continue
            }
            result.append(["role": role, "content": openAIContent(message["content"],
                                                                  supportsImages: supportsImages)])
        }
        return result
    }

    private static func openAIContent(_ content: Any?, supportsImages: Bool) -> Any {
        if let text = content as? String { return text }
        guard let blocks = content as? [[String: Any]] else { return "" }
        var parts: [[String: Any]] = []
        for block in blocks {
            switch block["type"] as? String {
            case "text":
                if let text = block["text"] as? String {
                    // `cache_control` bilinçli olarak taşınmıyor.
                    parts.append(["type": "text", "text": text])
                }
            case "image":
                guard supportsImages else {
                    Log.write("OpenAI uyumlu çeviri: sağlayıcı görsel desteklemiyor, blok atlandı")
                    continue
                }
                if let source = block["source"] as? [String: Any] {
                    if source["type"] as? String == "base64",
                       let mediaType = source["media_type"] as? String,
                       let data = source["data"] as? String {
                        parts.append(["type": "image_url",
                                      "image_url": ["url": "data:\(mediaType);base64,\(data)"]])
                    } else if source["type"] as? String == "url",
                              let url = source["url"] as? String {
                        parts.append(["type": "image_url", "image_url": ["url": url]])
                    } else {
                        Log.write("OpenAI uyumlu çeviri: desteklenmeyen görsel kaynağı atlandı")
                    }
                } else {
                    Log.write("OpenAI uyumlu çeviri: kaynağı olmayan görsel atlandı")
                }
            case let type?:
                Log.write("OpenAI uyumlu çeviri: bilinmeyen içerik bloğu atlandı (\(type))")
            case nil:
                Log.write("OpenAI uyumlu çeviri: türü olmayan içerik bloğu atlandı")
            }
        }
        // Tüm bloklar atlandıysa OpenAI'ye boş dizi yerine boş metin gönder.
        return parts.isEmpty ? "" : parts
    }

    /// OpenAI uyumlu kullanım alanlarını `Usage`a eşler.
    /// OpenAI önbelleği `prompt_tokens_details.cached_tokens`, DeepSeek ise
    /// `prompt_cache_hit_tokens` / `prompt_cache_miss_tokens` alanlarıyla bildirir.
    /// `input` önbelleğe isabet etmeyen istemdir; böylece maliyet doğru fiyatlanır.
    static func parseUsage(_ raw: [String: Any]) -> Usage {
        let prompt = raw["prompt_tokens"] as? Int ?? 0
        let cached = raw["prompt_cache_hit_tokens"] as? Int
            ?? (raw["prompt_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int
            ?? 0
        let completion = raw["completion_tokens"] as? Int ?? 0
        let input = raw["prompt_cache_miss_tokens"] as? Int ?? Swift.max(0, prompt - cached)
        return Usage(input: input, cacheWrite: 0, cacheRead: cached, output: completion)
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

/// DeepSeek liste fiyatları, milyon token başına USD. Uygulamada tek yerde tutulur.
/// `deepseek-chat` ve `deepseek-reasoner` aynı fiyatlandırmayı kullanır.
enum DeepSeekPricing {
    static let input: Double = 0.28
    static let cacheRead: Double = 0.028
    static let output: Double = 0.42
}

extension Usage {
    /// DeepSeek fiyatlarıyla yaklaşık maliyet (USD). Önbellekten okunan girdi daha ucuzdur.
    func deepSeekCost() -> Double {
        (Double(input) * DeepSeekPricing.input
            + Double(cacheRead) * DeepSeekPricing.cacheRead
            + Double(output) * DeepSeekPricing.output) / 1_000_000
    }
}
