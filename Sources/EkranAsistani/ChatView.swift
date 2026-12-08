import AppKit
import SwiftUI

struct ChatView: View {
    @ObservedObject var assistant: Assistant
    let actions: PanelActions
    @ObservedObject private var settings = AppSettings.shared

    @State private var input = ""
    @State private var showInstruction = false
    @State private var hasPermission = AppSettings.shared.captureMode.hasPermission
    @State private var waitingForPermission = false
    @FocusState private var inputFocused: Bool

    private func t(_ tr: String, _ en: String) -> String {
        L10n.t(tr, en, language: settings.language)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            modeBar
            if showInstruction {
                instructionEditor
            } else if !trimmedInstruction.isEmpty {
                instructionStrip
            }
            Divider().opacity(0.35)
            messages
            composer
        }
        .padding(.top, 10)
        .tint(Theme.violet)
        .onAppear {
            inputFocused = true
            hasPermission = settings.captureMode.hasPermission
        }
        .onChange(of: settings.captureMode) {
            hasPermission = settings.captureMode.hasPermission
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasPermission = settings.captureMode.hasPermission
            if hasPermission { waitingForPermission = false }
        }
        .task {
            // İzin kapalıyken her saniye kontrol et; Sistem Ayarları'nda açıldığı an kart yeşile dönsün.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !hasPermission else { continue }
                let granted = settings.captureMode.hasPermission
                if granted {
                    withAnimation(.easeOut(duration: 0.2)) {
                        hasPermission = true
                        waitingForPermission = false
                    }
                }
            }
        }
        .animation(.easeOut(duration: 0.15), value: showInstruction)
    }

    // MARK: Başlık

    private var header: some View {
        HStack(spacing: 8) {
            statusPill
            Spacer(minLength: 4)
            if !settings.brainKind.capabilities.reportsUsage {
                subscriptionBadge
            } else if assistant.sessionCost > 0 || assistant.costUnknown {
                costBadge
            }
            // Boş ekranda büyük "Alan seç" düğmesi zaten var; burada yalnızca sohbet varken göster.
            if assistant.isActive || !assistant.entries.isEmpty {
                Button(action: actions.selectRegion) {
                    // Yer daralınca (ör. rozet eklenince) yazı düşer, yalnızca simge kalır; iki satıra bölünmez.
                    ViewThatFits(in: .horizontal) {
                        Label(assistant.isActive ? t("Alanı değiştir", "Change region") : t("Alan seç", "Select region"),
                              systemImage: "viewfinder")
                            .fixedSize()
                        Image(systemName: "viewfinder")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(t("İzlenecek ekran alanını seç (⌘⇧2)", "Select screen region to watch (⌘⇧2)"))
            }
            if assistant.isActive {
                Button(action: assistant.stop) {
                    Text(t("Bitir", "Stop"))
                        .font(.system(size: 11, weight: .semibold))
                        .fixedSize()
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .foregroundStyle(.red)
                        .background(Capsule().fill(Color.red.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .help(t("Oturumu bitir: izleme durur, pano yanıtlanmaz",
                        "End session: stops watching and clipboard responses"))
            }
            settingsButton
            moreMenu
            Button(action: actions.hidePanel) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Color.white.opacity(0.08)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(t("Paneli gizle (⌘⇧1). Oturum sürüyorsa arka planda devam eder.",
                    "Hide panel (⌘⇧1). Active sessions continue in the background."))
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    /// Doğrudan Ayarlar simgesi: `⋯` menüsünün hemen yanında, her zaman görünür.
    private var settingsButton: some View {
        Button(action: actions.openSettings) {
            Image(systemName: "gearshape")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.white.opacity(0.07)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(t("Ayarlar (⌘,)", "Settings (⌘,)"))
    }

    /// Durum ve izlenen hedef tek bakışta: "● İzliyor · Seçili alan".
    private var statusPill: some View {
        HStack(spacing: 6) {
            StatusDot(color: statusColor, pulsing: assistant.status != .idle)
            Text(statusText).font(.system(size: 12, weight: .semibold)).fixedSize()
            // Yer kalmazsa önce hedef yazısı kısalır; durum kelimesi bölünmez.
            if let target {
                Text("·").foregroundStyle(.tertiary)
                Text(target).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    /// Bu oturumun yaklaşık maliyeti; üstüne gelince ayrıntı.
    /// OpenAI'de fiyat tablosu olmadığı için tutar yerine kısa bir not gösterilir.
    private var costBadge: some View {
        Group {
            if assistant.costUnknown {
                costPill(t("tutar bilinmiyor", "cost unknown"),
                         help: t("Bu oturumda fiyatı bilinmeyen bir sağlayıcı (OpenAI) kullanıldı. Token kullanımı kaydedilir ama uygulamada OpenAI fiyat tablosu yok; tutar hesaplanmıyor.",
                                 "This session used a provider without a built-in price table (OpenAI). Token usage is tracked, but cost is not estimated."))
            } else {
                costPill("≈ \(Assistant.formatCost(assistant.sessionCost))", help: costDetail)
            }
        }
    }

    private func costPill(_ text: String, help: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .fixedSize()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .help(help)
    }

    private var costDetail: String {
        let usage = assistant.sessionUsage
        let inputTotal = usage.input + usage.cacheWrite + usage.cacheRead
        let cached = inputTotal > 0 ? Int(Double(usage.cacheRead) / Double(inputTotal) * 100) : 0
        return t(
            "Bu oturumun yaklaşık maliyeti. Otomatik kontroller: \(Assistant.formatCost(assistant.autoCost)). Girişin %\(cached)'i önbellekten okundu (yaklaşık onda bir fiyatına).",
            "Estimated cost for this session. Auto-checks: \(Assistant.formatCost(assistant.autoCost)). \(cached)% of input was read from cache (~10x cheaper)."
        )
    }

    /// Abonelikte tutar Ghostlens'e bildirilmez; maliyet yerine "abonelik" yazar. Tıklayınca Ayarlar açılır.
    private var subscriptionBadge: some View {
        Button(action: actions.openSettings) {
            Text(settings.brainKind.name.components(separatedBy: " ").first ?? t("abonelik", "subscription"))
                .font(.system(size: 10, weight: .medium))
                .fixedSize()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Capsule().fill(Color.white.opacity(0.07)))
        }
        .buttonStyle(.plain)
        .help(t(
            "Aktif beyin: \(settings.brainKind.name). Değiştirmek için tıkla. Ghostlens kullanım tutarını ve oturum bilgilerini okumaz.",
            "Active brain: \(settings.brainKind.name). Click to change. Ghostlens never reads your billing or session credentials."
        ))
    }

    private var target: String? {
        guard let region = assistant.region else { return nil }
        return region.isFullScreen ? t("Aktif pencere", "Active window") : t("Seçili alan", "Selected region")
    }

    private var moreMenu: some View {
        Menu {
            Button(t("Sohbeti temizle", "Clear chat"), systemImage: "trash") { assistant.clearConversation() }
                .disabled(assistant.entries.isEmpty)
            Divider()
            Button(t("Güncellemeleri Denetle…", "Check for Updates…"),
                   systemImage: "arrow.triangle.2.circlepath", action: actions.checkForUpdates)
            Button(t("Ghostlens'e Yön Ver…", "Shape Ghostlens…"),
                   systemImage: "lightbulb.max", action: actions.openFeedback)
            Button(t("Ayarlar…", "Settings…"), systemImage: "gearshape", action: actions.openSettings)
            Button(t("Paneli gizle  ⌘⇧1", "Hide panel  ⌘⇧1"), systemImage: "eye.slash", action: actions.hidePanel)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(t("Diğer", "More"))
    }

    private var statusColor: Color {
        switch assistant.status {
        case .thinking: return Theme.violet
        case .watching: return .green
        case .idle: return assistant.isActive ? Theme.cyan : .gray
        }
    }

    private var statusText: String {
        switch assistant.status {
        case .thinking: return t("Bakıyorum…", "Looking…")
        case .watching: return t("İzliyor", "Watching")
        case .idle: return assistant.isActive ? t("Hazır", "Ready") : t("Beklemede", "Idle")
        }
    }

    // MARK: Modlar

    /// Davranışı değiştiren üç anahtar ve altında panelin şu an nasıl davrandığını söyleyen satır.
    private var modeBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            FlowLayout(spacing: 6) {
                ModeChip(title: t("Kalıcı talimat", "Standing instruction"), icon: "pin.fill",
                         on: !trimmedInstruction.isEmpty, open: showInstruction,
                         help: t("Kalıcı talimat: sen silene kadar her yanıtta uygulanır",
                                 "Standing instruction: applied to every reply until you clear it")) {
                    showInstruction.toggle()
                }
                ModeChip(title: t("Otomatik izle", "Auto-watch"), icon: "eye.fill",
                         on: assistant.autoWatch, open: false,
                         help: t("Ekran değişince talimata göre kendiliğinden bakar",
                                 "Automatically inspects the screen when it changes")) {
                    assistant.autoWatch.toggle()
                }
                Label(t("Gizli", "Hidden"), systemImage: "eye.slash.fill")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.cyan.opacity(0.9))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(Theme.cyan.opacity(0.10)))
                    .overlay(Capsule().stroke(Theme.cyan.opacity(0.24)))
                    .help(settings.captureMode == .text
                          ? t("Ekran paylaşımında görünmez · Metin + Pano modu aktif (kayıt noktası çıkmaz). Test etmek için panel açıkken ⌘⇧3 ile ekran görüntüsü alabilirsin; görüntüde görünmez.",
                              "Hidden from screen sharing · Text + Clipboard mode active (no recording dot). To test, press ⌘⇧3 while open — it won't appear in the screenshot.")
                          : t("Ekran paylaşımında görünmez (Zoom, Meet, Teams göremez). Test etmek için panel açıkken ⌘⇧3 ile ekran görüntüsü alabilirsin; görüntüde görünmez.",
                              "Hidden from screen sharing (invisible to Zoom, Meet, Teams). To test, press ⌘⇧3 while open — it won't appear in the screenshot."))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Label(behaviorText, systemImage: "info.circle")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    /// Açık modlara göre panelin şu anki davranışı, düz cümleyle.
    private var behaviorText: String {
        var parts: [String] = []
        if !trimmedInstruction.isEmpty {
            parts.append(t("kalıcı talimatın her yanıtta uygulanıyor",
                           "your standing instruction applies to every reply"))
        }
        if assistant.autoWatch && assistant.isAutoWatchSupported {
            parts.append(t("ekran değişince kendiliğinden bakıyor",
                           "checks automatically when the screen changes"))
        } else if assistant.autoWatch {
            parts.append(t("otomatik izleme abonelik modunda kapalı",
                           "auto-watch is unavailable in subscription mode"))
        } else {
            parts.append(t("yalnızca sen sorduğunda cevap veriyor",
                           "only replies when you ask"))
        }
        let text = parts.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst() + "."
    }

    // MARK: Talimat

    private var trimmedInstruction: String {
        assistant.standingInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Düzenleyici kapalıyken etkin talimatı gösteren tek satırlık şerit. Tıklayınca düzenlenir.
    private var instructionStrip: some View {
        Button { showInstruction = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(Theme.cyan)
                Text(trimmedInstruction.replacingOccurrences(of: "\n", with: " "))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Text(t("Düzenle", "Edit")).foregroundStyle(.secondary)
            }
            .font(.system(size: 11))
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.cyan.opacity(0.25)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(t("Kalıcı talimat etkin: her yanıtta uygulanıyor",
                "Standing instruction active: applied to every reply"))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var instructionEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(t("Kalıcı talimat", "Standing instruction")).font(.system(size: 11, weight: .semibold))
                Spacer()
                if !assistant.standingInstruction.isEmpty {
                    Button(t("Sil", "Clear")) { assistant.standingInstruction = "" }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.red)
                }
                Button(t("Bitti", "Done")) { showInstruction = false }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.cancelAction)
            }
            .font(.system(size: 11, weight: .semibold))
            FlowLayout(spacing: 5) {
                ForEach(InstructionPreset.all(for: settings.language), id: \.title) { preset in
                    Button {
                        assistant.standingInstruction = preset.prompt
                    } label: {
                        Text(preset.title)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Color.white.opacity(0.07)))
                            .overlay(Capsule().stroke(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                    .help(preset.prompt)
                }
            }
            // Sabit yükseklik: uzun talimat kutunun içinde kayar, panelin geri kalanı yerinde durur.
            TextEditor(text: $assistant.standingInstruction)
                .font(.system(size: 12))
                .scrollContentBackground(.hidden)
                .padding(5)
                .frame(height: 96)
                .background(RoundedRectangle(cornerRadius: 9).fill(.black.opacity(0.22)))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.cyan.opacity(0.3)))
                .overlay(alignment: .topLeading) {
                    if assistant.standingInstruction.isEmpty {
                        Text(t("ör. Cevapları madde madde ver. Ya da: formu doldururken hataları kontrol et.",
                               "e.g. Reply in short bullet points. Or: check for mistakes as I fill out this form."))
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .allowsHitTesting(false)
                    }
                }
            Text(assistant.autoWatch
                 ? t("Sen silene kadar her yanıtta uygulanır. Otomatik izle açık: ekran değişince de buna göre bakar.",
                     "Applied to every reply until cleared. Auto-watch is on: also checks automatically when the screen changes.")
                 : t("Sen silene kadar her yanıtta uygulanır. Ekranı kendiliğinden kontrol etmesi için Otomatik izle'yi aç.",
                     "Applied to every reply until cleared. Turn on Auto-watch to inspect screen changes automatically."))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    // MARK: Mesajlar

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if assistant.entries.isEmpty { emptyState }
                    ForEach(assistant.entries) { entry in
                        EntryView(entry: entry, copy: assistant.copyToPasteboard).id(entry.id)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(12)
            }
            .onChange(of: assistant.entries.last?.text) {
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: assistant.entries.count) {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    private var needsSetup: Bool {
        SetupPolicy.shouldShowOnboarding(
            hasPermission: hasPermission,
            hasBrain: settings.hasSelectedBrainConfigured
        )
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 52, height: 52)
                .shadow(color: Theme.cyan.opacity(0.32), radius: 10)
            VStack(spacing: 4) {
                Text("Ghostlens").font(.system(size: 16, weight: .semibold))
                Text(t("Ekranını paylaş, yapay zekânı gizli tut.",
                       "Share your screen, keep your AI private."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if needsSetup {
                setupCard
            } else {
                Button(action: actions.selectRegion) {
                    HStack(spacing: 8) {
                        Image(systemName: "viewfinder")
                        Text(t("Alan seç", "Select region"))
                        KeyCaps(keys: ["⌘", "⇧", "2"], size: 9)
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(Theme.gradient))
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 7) {
                    TipRow(keys: ["⌘", "⇧", "1"], text: t("Paneli göster / gizle", "Show / hide panel"))
                    TipRow(keys: ["⌃", "⌘", "⇧", "4"], text: t("Görüntüyü panoya al, hemen yorumlasın",
                                                                 "Copy screenshot to clipboard for instant analysis"))
                    TipRow(keys: ["Fn", "Fn"], text: t("Sesli yaz (macOS dikte)", "Dictate with voice (macOS)"))
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
            }

            Divider().opacity(0.22).padding(.top, 2)

            Button(action: actions.openFeedback) {
                HStack(spacing: 6) {
                    Image(systemName: "lightbulb.max.fill").foregroundStyle(Theme.cyan)
                    Text(t("Ghostlens'e Yön Ver", "Shape Ghostlens"))
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.system(size: 9)).foregroundStyle(.tertiary)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.04)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help(t("Sıradaki özelliği sen belirle: önerini ya da hata bildirimini gönder.",
                    "Decide what comes next: send your idea or bug report."))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
    }

    /// Tek sakin kurulum kartı: yalnızca eksik olan 1-2 adımı gösterir, tamamlanınca kendiliğinden kaybolur.
    private var setupCard: some View {
        let brainReady = settings.hasSelectedBrainConfigured
        return VStack(alignment: .leading, spacing: 11) {
            Text(t("Başlamak için", "Before you start"))
                .font(.system(size: 12, weight: .semibold))

            StepRow(
                number: 1,
                title: t("\(settings.captureMode.permissionName) izni", "\(settings.captureMode.permissionName) permission"),
                detail: hasPermission
                    ? t("İzin verildi", "Permission granted")
                    : (waitingForPermission
                       ? t("Sistem Ayarları'nda Ghostlens'i aç (listede yoksa + ile Uygulamalar'dan ekle); burası kendiliğinden güncellenir.",
                           "Turn on Ghostlens in System Settings (if not listed, click + to add it from Applications); updates automatically.")
                       : t("Yalnızca seçtiğin alandaki yazıları okumak için gerekir.",
                           "Needed only to read text from the region you select.")),
                done: hasPermission,
                buttonTitle: hasPermission ? nil : t("İzin ver", "Allow"),
                action: {
                    waitingForPermission = true
                    settings.captureMode.requestAndOpenPermissionSettings()
                }
            )

            StepRow(
                number: 2,
                title: t("Yapay zekâ bağlantısı", "AI connection"),
                detail: brainReady
                    ? "\(settings.brainKind.name) · \(t("Hazır", "Ready"))"
                    : t("Claude, ChatGPT aboneliğin ya da API anahtarını bağla.",
                        "Connect your Claude/ChatGPT subscription or API key."),
                done: brainReady,
                buttonTitle: brainReady ? nil : t("Bağlan", "Connect"),
                action: actions.openAISettings
            )

            if hasPermission {
                Button(action: actions.selectRegion) {
                    HStack(spacing: 6) {
                        Image(systemName: "viewfinder")
                        Text(t("Alan seç", "Select region"))
                        KeyCaps(keys: ["⌘", "⇧", "2"], size: 9)
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.gradient))
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.violet.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.violet.opacity(0.22)))
    }

    // MARK: Giriş

    private var isThinking: Bool { assistant.status == .thinking }

    private var composer: some View {
        VStack(spacing: 8) {
            if !isThinking { suggestions }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(assistant.isActive
                          ? t("Sor… (Enter gönderir)", "Ask… (Enter to send)")
                          : t("Önce bir alan seç (⌘⇧2)", "Select a region first (⌘⇧2)"),
                          text: $input, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(1...6)
                    .focused($inputFocused)
                    .onSubmit(send)
                    .padding(.vertical, 3)
                if isThinking {
                    Button(action: assistant.cancelRequest) {
                        Image(systemName: "stop.circle.fill").font(.system(size: 20))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(t("Yanıtı durdur", "Stop response"))
                } else {
                    Button(action: send) {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 20))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(canSend ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.secondary.opacity(0.6)))
                    .disabled(!canSend)
                    .help(t("Gönder", "Send"))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.22)))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .stroke(inputFocused ? Theme.cyan.opacity(0.45) : Color.white.opacity(0.08)))
        }
        .padding(12)
    }

    private var canSend: Bool { !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Hazır sorular. Oturum yokken yalnızca oturum gerektirmeyenler görünür.
    /// Sığmayanlar alt satıra geçer; yatay kaydırma fare tekerleğiyle çalışmadığı için kullanılmaz.
    private var suggestions: some View {
        FlowLayout(spacing: 6) {
            ForEach(Assistant.QuickAction.allCases.filter { !$0.needsSession || assistant.isActive }, id: \.title) { action in
                Button { assistant.quickAsk(action) } label: {
                    Label(action.title, systemImage: action.icon)
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                        .overlay(Capsule().stroke(Color.white.opacity(0.08)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(action == .clipboard
                      ? t("Panoya kopyaladığın metne bak, ne olduğunu açıkla",
                          "Inspect text copied to your clipboard and explain it")
                      : action.prompt)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func send() {
        guard canSend else { return }
        let text = input
        input = ""
        assistant.ask(text)
    }
}

// MARK: - Parçalar

private struct InstructionPreset {
    let title: String
    let prompt: String

    static func all(for language: AppLanguage) -> [InstructionPreset] {
        switch language {
        case .tr:
            return [
                InstructionPreset(
                    title: "🎯 Toplantı (Kısa)",
                    prompt: "Toplantıdayım. Sorulursa en fazla 2-3 kısa maddeyle, doğrudan söylenecek şekilde cevap ver."
                ),
                InstructionPreset(
                    title: "📚 Sınav / Çeviri",
                    prompt: "Ekrandaki İngilizce başlıkları ve paragrafları anında anlaşılır Türkçeye çevir; kritik kavramları koru."
                ),
                InstructionPreset(
                    title: "📄 Sözleşme / Risk",
                    prompt: "Ekrandaki maddelerde riskli, tek taraflı veya dikkat edilmesi gereken tuzakları bul; ne talep etmem gerektiğini söyle."
                ),
                InstructionPreset(
                    title: "💻 Teknik / Mülakat",
                    prompt: "Teknik sorularda önce net cevabı 1 cümlede ver, sonra en kritik karmaşıklık veya edge-case noktasını ekle."
                ),
            ]
        case .en:
            return [
                InstructionPreset(
                    title: "🎯 Meeting (Brief)",
                    prompt: "I'm in a meeting. Answer in at most 2–3 short bullet points ready to say out loud."
                ),
                InstructionPreset(
                    title: "📚 Exam / Translate",
                    prompt: "Instantly translate on-screen English headings and paragraphs into clear Turkish while preserving key concepts."
                ),
                InstructionPreset(
                    title: "📄 Contract / Risk",
                    prompt: "Flag risky, one-sided, or tricky clauses on screen and tell me what change to ask for."
                ),
                InstructionPreset(
                    title: "💻 Tech / Interview",
                    prompt: "For technical questions, give the direct answer in 1 sentence first, then add the key complexity or edge case."
                ),
            ]
        }
    }
}

private struct ModeChip: View {
    let title: String
    let icon: String
    let on: Bool
    let open: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 9).padding(.vertical, 4)
                .foregroundStyle(on ? Color.white : Color.secondary)
                .background(Capsule().fill(on ? AnyShapeStyle(Theme.gradient.opacity(0.85))
                                              : AnyShapeStyle(Color.white.opacity(0.07))))
                .overlay(Capsule().stroke(open ? Theme.cyan.opacity(0.7) : Color.white.opacity(0.08)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct StatusDot: View {
    let color: Color
    let pulsing: Bool
    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .background(Circle().fill(color.opacity(0.35)).scaleEffect(pulse ? 2.2 : 1).opacity(pulse ? 0 : 1))
            .onAppear(perform: restart)
            .onChange(of: pulsing) { restart() }
    }

    private func restart() {
        pulse = false
        guard pulsing else { return }
        withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { pulse = true }
    }
}

private struct TipRow: View {
    let keys: [String]
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            KeyCaps(keys: keys, size: 9).frame(width: 92, alignment: .leading)
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }
}

private struct StepRow: View {
    let number: Int
    let title: String
    let detail: String
    let done: Bool
    let buttonTitle: String?
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .foregroundStyle(done ? Color.green : Theme.violet)
                .font(.system(size: 14))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 11, weight: .medium))
                Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if let buttonTitle {
                Button(buttonTitle, action: action)
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.1)))
            }
        }
    }
}

/// Yanıt beklenirken üç nokta.
private struct TypingDots: View {
    @State private var phase = 0.0

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3) { i in
                Circle()
                    .fill(Theme.cyan)
                    .frame(width: 5, height: 5)
                    .opacity(0.3 + 0.7 * max(0, sin((phase - Double(i) * 0.6))))
            }
        }
        .padding(.vertical, 4)
        .onAppear {
            withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) { phase = .pi * 2 }
        }
    }
}

private struct EntryView: View {
    let entry: ChatEntry
    let copy: (String) -> Void
    @ObservedObject private var settings = AppSettings.shared
    @State private var hovering = false
    @State private var copied = false

    private func t(_ tr: String, _ en: String) -> String {
        L10n.t(tr, en, language: settings.language)
    }

    var body: some View {
        switch entry.kind {
        case .user:
            HStack {
                Spacer(minLength: 40)
                Text(entry.text)
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.violet.opacity(0.38)))
            }
        case .assistant, .auto:
            HStack(alignment: .top, spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 18, height: 18)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 4) {
                    if entry.kind == .auto {
                        Label(t("Kendiliğinden", "Auto"), systemImage: "eye.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.cyan)
                    }
                    if entry.text.isEmpty && entry.isStreaming {
                        TypingDots()
                    } else {
                        Text(markdown(entry.text))
                            .font(.system(size: 13))
                            .lineSpacing(2)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !entry.isStreaming && !entry.text.isEmpty {
                        Button {
                            copy(entry.text)
                            copied = true
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 1_200_000_000)
                                copied = false
                            }
                        } label: {
                            Label(copied ? t("Kopyalandı", "Copied") : t("Kopyala", "Copy"),
                                  systemImage: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .opacity(hovering || copied ? 1 : 0)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
        case .info:
            Text(entry.text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
        case .error:
            Label(entry.text, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.red)
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.10)))
        }
    }

    private func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
