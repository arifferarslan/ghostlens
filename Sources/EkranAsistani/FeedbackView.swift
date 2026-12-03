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

/// Geliştiriciye (GitHub Issues) gönderilecek etiketli öneriyi ve URL'yi üretir.
/// Hiçbir aracı sunucu kullanmaz; ekran içeriği, sohbet geçmişi veya API anahtarı eklemez.
enum FeedbackComposer {
    static let repoURL = "https://github.com/arifferarslan/ghostlens"

    struct Payload {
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
            "_Ghostlens uygulama içi Geliştiriciye Öneride Bulun penceresinden gönderildi._",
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
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "lightbulb.max.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.gradient)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("Geliştiriciye Öneride Bulun", "Suggest to Developer"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(t("Bir fikrin, eksiğin ya da hata bildirimin mi var? Doğrudan geliştiriciye etiketli olarak ilet.",
                           "Have an idea, missing workflow, or bug report? Send it directly to the developer with structured tags."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            Divider().opacity(0.35)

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
                TextField(t("ör. Toplantı modu için tek tuşla sessiz özet kısayolu",
                            "e.g. One-key silent summary shortcut for meetings"),
                          text: $title)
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
                            Text(t("Ne zaman ihtiyaç duydun? Nasıl çalışsa işini çok kolaylaştırırdı?",
                                   "When did you need this? How would it make your workflow smoother?"))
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

                Button {
                    if let url = FeedbackComposer.issueURL(for: payload) {
                        NSWorkspace.shared.open(url)
                        onClose()
                    }
                } label: {
                    Label(t("Geliştiriciye Gönder", "Send to Developer"), systemImage: "paperplane.fill")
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
        .padding(18)
        .frame(width: 470)
        .tint(Theme.violet)
    }
}
