import AppKit
import SwiftUI

/// Geliştiriciye gönderilen geri bildirim kategorileri.
/// Her kategori GitHub Issues'ta yapılandırılmış bir etikete karşılık gelir.
enum FeedbackCategory: String, CaseIterable, Identifiable {
    case feature = "feature-request"
    case ux = "ux"
    case bug = "bug"
    case aiProvider = "ai-provider"
    case privacyPerf = "privacy-perf"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .feature: return L10n.t("Özellik", "Feature")
        case .ux: return L10n.t("Kullanım & UX", "Usability & UX")
        case .bug: return L10n.t("Hata", "Bug")
        case .aiProvider: return L10n.t("Yeni AI / Model", "New AI / Model")
        case .privacyPerf: return L10n.t("Gizlilik & Hız", "Privacy & Speed")
        }
    }

    var icon: String {
        switch self {
        case .feature: return "sparkles"
        case .ux: return "wand.and.stars"
        case .bug: return "ladybug"
        case .aiProvider: return "cpu"
        case .privacyPerf: return "shield.lefthalf.filled"
        }
    }

    var titlePrefix: String {
        switch self {
        case .feature: return "[Özellik]"
        case .ux: return "[UX]"
        case .bug: return "[Hata]"
        case .aiProvider: return "[AI]"
        case .privacyPerf: return "[Gizlilik/Hız]"
        }
    }
}

/// Önerinin hangi akışı etkilediğini belirten ek etiketler.
enum FeedbackAreaTag: String, CaseIterable, Identifiable {
    case meetingFlow = "meeting-flow"
    case standingInstruction = "standing-instruction"
    case screenReading = "screen-reading"
    case shortcuts = "shortcuts"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .meetingFlow: return L10n.t("Toplantı akışı", "Meeting flow")
        case .standingInstruction: return L10n.t("Kalıcı talimat", "Standing instruction")
        case .screenReading: return L10n.t("Ekran okuma", "Screen reading")
        case .shortcuts: return L10n.t("Kısayollar", "Shortcuts")
        }
    }
}

/// Geliştiriciye (doğrudan API veya yedek GitHub Issues URL'si) gönderilecek etiketli öneriyi üretir.
/// Ekran içeriği, sohbet geçmişi veya API anahtarı eklemez.
enum FeedbackComposer {
    static let repoURL = "https://github.com/arifferarslan/ghostlens"

    struct Payload: Equatable {
        var category: FeedbackCategory
        var areaTags: Set<FeedbackAreaTag>
        var title: String
        var details: String
        var includeDiagnostics: Bool
        var appVersion: String
        var macOSVersion: String
        var brainName: String
        var captureMode: String
    }

    static func labels(for payload: Payload) -> [String] {
        var result = ["community-feedback", "ai-triage-ready", payload.category.rawValue]
        let sortedAreas = payload.areaTags.map(\.rawValue).sorted()
        result.append(contentsOf: sortedAreas)
        return result
    }

    static func formattedTitle(for payload: Payload) -> String {
        let clean = payload.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "\(payload.category.titlePrefix) Ghostlens önerisi" }
        return "\(payload.category.titlePrefix) \(clean)"
    }

    static func formattedBody(for payload: Payload) -> String {
        let cleanDetails = payload.details.trimmingCharacters(in: .whitespacesAndNewlines)
        let tagsLine = labels(for: payload).map { "`\($0)`" }.joined(separator: ", ")

        var lines: [String] = [
            "<!-- ghostlens-feedback-v1 | category:\(payload.category.rawValue) -->",
            "### Öneri / Geri Bildirim",
            cleanDetails.isEmpty ? "_(Açıklama eklenmedi)_" : cleanDetails,
            "",
            "### Etiketler",
            tagsLine,
        ]

        if payload.includeDiagnostics {
            lines.append(contentsOf: [
                "",
                "### Anonim Teknik Ortam",
                "- **Ghostlens:** \(payload.appVersion)",
                "- **macOS:** \(payload.macOSVersion)",
                "- **Aktif Beyin:** \(payload.brainName)",
                "- **Algılama Modu:** \(payload.captureMode)",
            ])
        }

        lines.append(contentsOf: [
            "",
            "_Ghostlens uygulamasındaki Ghostlens'e Yön Ver penceresinden gönderildi._",
        ])
        return lines.joined(separator: "\n")
    }

    static func issueURL(for payload: Payload) -> URL? {
        var components = URLComponents(string: "\(repoURL)/issues/new")
        components?.queryItems = [
            URLQueryItem(name: "labels", value: labels(for: payload).joined(separator: ",")),
            URLQueryItem(name: "title", value: formattedTitle(for: payload)),
            URLQueryItem(name: "body", value: formattedBody(for: payload)),
        ]
        return components?.url
    }
}

// MARK: - Doğrudan sunucu gönderimi (/v1/feedback)

struct FeedbackSubmitResult: Equatable, Sendable {
    var issueNumber: Int?
    var slackNotified: Bool
}

enum FeedbackSubmitError: Error, Equatable {
    case notConfigured
    case offline
    case rateLimited
    case unauthorized
    case serverError(String?)

    func message(language: AppLanguage) -> String {
        switch self {
        case .notConfigured:
            return L10n.t("Doğrudan gönderim sunucusu yapılandırılmamış. Metni kopyalayabilir veya GitHub'da açabilirsin.",
                          "Direct feedback server is not configured. You can copy the text or open it on GitHub.",
                          language: language)
        case .offline:
            return L10n.t("Sunucuya ulaşılamadı. İnternet bağlantını kontrol edip tekrar dene.",
                          "Could not reach the server. Check your internet connection and try again.",
                          language: language)
        case .rateLimited:
            return L10n.t("Çok sık bildirim gönderdin. Birkaç dakika sonra tekrar dene.",
                          "Too many submissions. Please try again in a few minutes.",
                          language: language)
        case .unauthorized:
            return L10n.t("Erişim belgesi doğrulanamadı. Pilot oturumunu yenileyip tekrar dene.",
                          "Access document could not be verified. Refresh your session and try again.",
                          language: language)
        case .serverError(let detail):
            if let detail, !detail.isEmpty { return detail }
            return L10n.t("Gönderim sırasında bir hata oluştu. Tekrar deneyebilir veya metni kopyalayabilirsin.",
                          "Something went wrong while sending. Please try again or copy the text.",
                          language: language)
        }
    }
}

enum FeedbackService {
    private struct WireDiagnostics: Encodable {
        var app_version: String
        var macos_version: String
        var brain_name: String
        var capture_mode: String
    }

    private struct WirePayload: Encodable {
        var category: String
        var area_tags: [String]
        var title: String
        var details: String
        var diagnostics: WireDiagnostics?
    }

    private struct WireResponse: Decodable {
        var ok: Bool?
        var issue_number: Int?
        var slack_notified: Bool?
        var error: String?
        var message: String?
    }

    /// Mühürsüz herkese açık sürümün (`scripts/release.sh`) önerileri gönderdiği sunucu.
    /// Gizli değildir; Worker'ın herkese açık adresidir (bkz. docs/yayin.md).
    static let publicServerURL = URL(string: "https://ghostlens-pilot.ghostlens-pilot-worker.workers.dev")!

    /// Release derlemede başka adres yoksa kullanılan sunucu. Debug'da `nil`: geliştirme denemeleri
    /// yanlışlıkla gerçek issue açmasın.
    #if DEBUG
    static let defaultFallbackBaseURL: URL? = nil
    #else
    static let defaultFallbackBaseURL: URL? = publicServerURL
    #endif

    /// `/v1/feedback` ucunu çözer.
    /// Release derlemede sıra: pilot erişimi adresi, mühürlü sunucu adresi (`BuildSeal`), herkese açık sunucu.
    static func endpointURL(
        env: [String: String] = ProcessInfo.processInfo.environment,
        info: [String: Any] = Bundle.main.infoDictionary ?? [:],
        pilotBaseURL: URL? = nil,
        fallbackBaseURL: URL? = defaultFallbackBaseURL
    ) -> URL? {
        var candidate: URL?
        #if DEBUG
        if let raw = env["GHOSTLENS_FEEDBACK_URL"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty, let url = URL(string: raw) {
            candidate = url
        } else if let raw = (info["GhostlensFeedbackURL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty, let url = URL(string: raw) {
            candidate = url
        }
        #endif
        if candidate == nil {
            if let pilotBaseURL {
                candidate = pilotBaseURL
            } else if let sealed = BuildSeal.values(), let url = URL(string: sealed.url) {
                candidate = url
            } else {
                #if DEBUG
                candidate = PilotAccessService.Config.load()?.baseURL
                #endif
            }
        }
        if candidate == nil {
            candidate = fallbackBaseURL
        }
        guard let base = candidate,
              base.scheme == "https" || base.host == "127.0.0.1" || base.host == "localhost" else {
            return nil
        }
        let normalized = base.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if normalized.hasSuffix("v1/feedback") {
            return base
        }
        return base.appendingPathComponent("v1").appendingPathComponent("feedback")
    }

    static func requestBody(for payload: FeedbackComposer.Payload) throws -> Data {
        let diag: WireDiagnostics? = payload.includeDiagnostics
            ? WireDiagnostics(
                app_version: payload.appVersion,
                macos_version: payload.macOSVersion,
                brain_name: payload.brainName,
                capture_mode: payload.captureMode
            )
            : nil
        let wire = WirePayload(
            category: payload.category.rawValue,
            area_tags: payload.areaTags.map(\.rawValue).sorted(),
            title: payload.title.trimmingCharacters(in: .whitespacesAndNewlines),
            details: payload.details.trimmingCharacters(in: .whitespacesAndNewlines),
            diagnostics: diag
        )
        return try JSONEncoder().encode(wire)
    }

    static func submit(
        payload: FeedbackComposer.Payload,
        endpointURL: URL? = nil,
        accessHeader: String? = nil,
        session: URLSession = .shared
    ) async throws -> FeedbackSubmitResult {
        guard let url = endpointURL ?? self.endpointURL() else {
            throw FeedbackSubmitError.notConfigured
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "content-type")
        if let accessHeader, !accessHeader.isEmpty {
            request.setValue(accessHeader, forHTTPHeaderField: "x-ghostlens-access")
        }
        request.httpBody = try requestBody(for: payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw FeedbackSubmitError.offline
        }
        guard let http = response as? HTTPURLResponse else {
            throw FeedbackSubmitError.serverError(nil)
        }
        let decoded = try? JSONDecoder().decode(WireResponse.self, from: data)
        if (200..<300).contains(http.statusCode) {
            return FeedbackSubmitResult(
                issueNumber: decoded?.issue_number,
                slackNotified: decoded?.slack_notified ?? false
            )
        }
        switch http.statusCode {
        case 401, 403:
            throw FeedbackSubmitError.unauthorized
        case 429:
            throw FeedbackSubmitError.rateLimited
        case 503:
            if decoded?.error == "feedback_not_configured" {
                throw FeedbackSubmitError.notConfigured
            }
            throw FeedbackSubmitError.serverError(decoded?.message)
        default:
            throw FeedbackSubmitError.serverError(decoded?.message)
        }
    }
}

/// Uygulama içinden doğrudan geliştiriciye etiketli öneri ve geri bildirim göndermek için pencere içeriği.
struct FeedbackView: View {
    let onClose: () -> Void
    @ObservedObject private var settings = AppSettings.shared

    @State private var category: FeedbackCategory = .feature
    @State private var areaTags: Set<FeedbackAreaTag> = []
    @State private var title = ""
    @State private var details = ""
    @State private var includeDiagnostics = true
    @State private var copied = false
    @State private var isSubmitting = false
    @State private var submittedResult: FeedbackSubmitResult?
    @State private var submitError: FeedbackSubmitError?

    private func t(_ tr: String, _ en: String) -> String {
        L10n.t(tr, en, language: settings.language)
    }

    private var payload: FeedbackComposer.Payload {
        let info = Bundle.main.infoDictionary
        let ver = info?["CFBundleShortVersionString"] as? String ?? "0.1"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        return FeedbackComposer.Payload(
            category: category,
            areaTags: areaTags,
            title: title,
            details: details,
            includeDiagnostics: includeDiagnostics,
            appVersion: "\(ver) (\(build))",
            macOSVersion: os,
            brainName: settings.brainKind.name,
            captureMode: settings.captureMode.rawValue
        )
    }

    private var canSubmit: Bool {
        !isSubmitting && (
            !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }

    private var titlePlaceholder: String {
        if category == .bug {
            return t("ör. Alan seçerken pencere kapanıyor",
                     "e.g. Window closes when selecting a region")
        }
        return t("ör. Toplantı modu için tek tuşla sessiz özet kısayolu",
                 "e.g. One-key silent summary shortcut for meetings")
    }

    private var detailsPlaceholder: String {
        if category == .bug {
            return t("Ne yapıyordun? Ne olmasını bekledin, yerine ne oldu?",
                     "What were you doing? What did you expect, and what happened instead?")
        }
        return t("Ne zaman ihtiyaç duydun? Nasıl çalışsa işini çok kolaylaştırırdı?",
                 "When did you need this? How would it make your workflow smoother?")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "lightbulb.max.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.gradient)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("Ghostlens'e Yön Ver", "Shape Ghostlens"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(t("Sıradaki özelliği sen belirle. Fikrini, eksik bulduğun akışı ya da hatayı yaz; GitHub hesabı gerekmez.",
                           "You decide what comes next. Share an idea, a missing workflow, or a bug — no GitHub account needed."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            Divider().opacity(0.35)

            if let result = submittedResult {
                successView(result)
            } else {
                formView
            }
        }
        .padding(18)
        .frame(width: 470)
        .tint(Theme.violet)
    }

    private func successView(_ result: FeedbackSubmitResult) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 36))
                .foregroundStyle(Theme.cyan)
                .padding(.top, 8)
            Text(t("Önerin ulaştı, teşekkürler!", "Suggestion received, thank you!"))
                .font(.system(size: 14, weight: .semibold))
            Text(
                result.issueNumber.map { num in
                    t("Önerin #\(num) numarasıyla kayda geçti. Sıradaki sürümlere yön verdiğin için teşekkürler.",
                      "Your suggestion was logged as #\(num). Thanks for shaping what comes next.")
                } ?? t("Önerin kayda geçti. Sıradaki sürümlere yön verdiğin için teşekkürler.",
                       "Your suggestion was logged. Thanks for shaping what comes next.")
            )
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)

            Divider().opacity(0.35).padding(.top, 6)

            HStack(spacing: 8) {
                Button(t("Yeni Öneri Yaz", "Send Another")) {
                    submittedResult = nil
                    submitError = nil
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 6)

                Spacer()

                Button {
                    onClose()
                } label: {
                    Text(t("Tamam", "Done"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Theme.gradient))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var formView: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(t("Kategori", "Category"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                FlowLayout(spacing: 6) {
                    ForEach(FeedbackCategory.allCases) { item in
                        let selected = category == item
                        Button { category = item } label: {
                            Label(item.title, systemImage: item.icon)
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .foregroundStyle(selected ? Color.white : Color.secondary)
                                .background(Capsule().fill(selected ? AnyShapeStyle(Theme.gradient.opacity(0.9))
                                                                    : AnyShapeStyle(Color.white.opacity(0.08))))
                                .overlay(Capsule().stroke(selected ? Theme.cyan.opacity(0.6) : Color.white.opacity(0.1)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(t("İlgili alanlar (isteğe bağlı)", "Related areas (optional)"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                FlowLayout(spacing: 6) {
                    ForEach(FeedbackAreaTag.allCases) { tag in
                        let on = areaTags.contains(tag)
                        Button {
                            if on { areaTags.remove(tag) } else { areaTags.insert(tag) }
                        } label: {
                            Text("#\(tag.title)")
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .foregroundStyle(on ? Theme.cyan : Color.secondary)
                                .background(Capsule().fill(on ? Theme.cyan.opacity(0.16) : Color.white.opacity(0.06)))
                                .overlay(Capsule().stroke(on ? Theme.cyan.opacity(0.45) : Color.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(t("Kısa başlık", "Short title"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField(titlePlaceholder, text: $title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.22)))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12)))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(t("Detay", "Details"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextEditor(text: $details)
                    .font(.system(size: 12.5))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 110)
                    .background(RoundedRectangle(cornerRadius: 9).fill(.black.opacity(0.22)))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.12)))
                    .overlay(alignment: .topLeading) {
                        if details.isEmpty {
                            Text(detailsPlaceholder)
                                .font(.system(size: 12))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .allowsHitTesting(false)
                        }
                    }
            }

            Toggle(isOn: $includeDiagnostics) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(t("Anonim sürüm ve mod bilgisini ekle", "Include anonymous version & mode info"))
                        .font(.system(size: 11.5, weight: .medium))
                    Text(t("Ekran içeriği, sohbet veya API anahtarı kesinlikle eklenmez.",
                           "Screen contents, chat history, and API keys are never included."))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.checkbox)

            if let error = submitError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                    Text(error.message(language: settings.language))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if let url = FeedbackComposer.issueURL(for: payload) {
                        Button(t("GitHub'da Aç", "Open on GitHub")) {
                            NSWorkspace.shared.open(url)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.cyan)
                    }
                }
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.orange.opacity(0.28)))
            }

            Divider().opacity(0.35)

            HStack(spacing: 8) {
                Button {
                    let markdown = "# \(FeedbackComposer.formattedTitle(for: payload))\n\n\(FeedbackComposer.formattedBody(for: payload))"
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(markdown, forType: .string)
                    copied = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copied = false
                    }
                } label: {
                    Label(copied ? t("Kopyalandı", "Copied") : t("Metni Kopyala", "Copy Text"),
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .disabled(!canSubmit)

                Spacer()

                Button(t("Vazgeç", "Cancel"), action: onClose)
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .disabled(isSubmitting)

                Button {
                    Task { await sendFeedback() }
                } label: {
                    HStack(spacing: 6) {
                        if isSubmitting {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: "paperplane.fill")
                        }
                        Text(isSubmitting ? t("Gönderiliyor…", "Sending…")
                                          : t("Önerini Gönder", "Send Suggestion"))
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 9).fill(canSubmit ? AnyShapeStyle(Theme.gradient)
                                                                                 : AnyShapeStyle(Color.secondary.opacity(0.35))))
                }
                .buttonStyle(.plain)
                .disabled(!canSubmit)
            }
        }
    }

    @MainActor
    private func sendFeedback() async {
        submitError = nil
        isSubmitting = true
        defer { isSubmitting = false }

        let currentPayload = payload
        let pilot = PilotAccessService.shared
        let endpoint = FeedbackService.endpointURL(pilotBaseURL: pilot.apiBaseURL)
        let accessHeader = pilot.currentSignedAccessHeader()

        do {
            let result = try await FeedbackService.submit(
                payload: currentPayload,
                endpointURL: endpoint,
                accessHeader: accessHeader
            )
            title = ""
            details = ""
            areaTags = []
            submittedResult = result
        } catch let error as FeedbackSubmitError {
            submitError = error
        } catch {
            submitError = .serverError(nil)
        }
    }
}
