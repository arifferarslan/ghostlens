import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let assistant = Assistant()
    private let selector = RegionSelector()
    private let overlay = RegionOverlay()
    private var panel: PanelController!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var feedbackWindow: NSWindow?
    private var hotKeys: [HotKey] = []
    private var languageCancellable: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = PanelController(assistant: assistant, actions: PanelActions(
            selectRegion: { [weak self] in self?.selectRegion() },
            hidePanel: { [weak self] in self?.panel.hide() },
            openSettings: { [weak self] in self?.openSettings() },
            openAISettings: { [weak self] in self?.openSettings(pane: .ai) },
            openFeedback: { [weak self] in self?.openFeedback() },
            checkForUpdates: { UpdateService.shared.checkForUpdates() }
        ))

        assistant.onStatusChange = { [weak self] status in
            self?.overlay.setActive(status == .thinking)
            self?.updateStatusIcon(status)
            if self?.assistant.isActive == false { self?.overlay.hide() }
        }
        assistant.onSessionEnded = { [weak self] in
            self?.overlay.hide()
        }

        showMainSurface()

        UpdateService.shared.start()
        setupStatusItem()
        setupEditMenu()
        observeLanguageChanges()
        hotKeys = [
            HotKey(keyCode: kVK_ANSI_2, modifiers: cmdKey | shiftKey) { [weak self] in self?.selectRegion() },
            HotKey(keyCode: kVK_ANSI_1, modifiers: cmdKey | shiftKey) { [weak self] in self?.panel.toggle() },
        ]
        // Test kancaları yalnız debug derlemesinde vardır; dağıtım paketi bu bildirimleri dinlemez.
        #if DEBUG
        // Test için: kısayola basmadan alan seçiciyi açar.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.arifferarslan.ekranasistani.select"), object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.selectRegion() } }
        // Test için: abonelik CLI akışını düğmeye basmadan tetikler.
        // userInfo: provider = claude | codex, action = connect | install | refresh | test | cancel
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.arifferarslan.ekranasistani.cli"), object: nil, queue: .main
        ) { note in
            MainActor.assumeIsolated {
                guard let raw = note.userInfo?["provider"] as? String,
                      let provider = CLIProvider(rawValue: raw) else { return }
                let setup = CLISetup.shared(for: provider)
                switch note.userInfo?["action"] as? String {
                case "connect": setup.connect()
                case "install": setup.connect(forceInstall: true)
                case "test": setup.test()
                case "cancel": setup.cancel()
                default: setup.refresh()
                }
            }
        }
        // Test için: paneli açıp görüntüsünü kayıt klasörüne yazar.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.arifferarslan.ekranasistani.snapshot"), object: nil, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                if note.userInfo?["settings"] != nil {
                    self?.snapshotSettings()
                    return
                }
                self?.panel.show(focus: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    let url = FileManager.default.homeDirectoryForCurrentUser
                        .appendingPathComponent("Library/Logs/ghostlens-panel.png")
                    self?.panel.snapshot(to: url)
                    Log.write("panel görüntüsü: \(url.path)")
                }
            }
        }
        // Test için: izlenen alanı okuyup sonucu kayda yazar.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.arifferarslan.ekranasistani.dump"), object: nil, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                // userInfo["rect"] = "x,y,w,h" (AX koordinatları) verilirse o alan okunur.
                var axRect: CGRect?
                if let parts = (note.userInfo?["rect"] as? String)?.split(separator: ",").compactMap({ Double($0) }),
                   parts.count == 4 {
                    axRect = CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
                } else if let region = self?.assistant.region {
                    axRect = region.isFullScreen ? nil : ScreenReader.axRect(from: region.rect)
                }
                Task.detached {
                    do {
                        let pid = (note.userInfo?["pid"] as? String).flatMap { pid_t($0) }
                        if let pid, note.userInfo?["tree"] != nil {
                            ScreenReader().dumpTree(pid: pid, clip: axRect)
                            return
                        }
                        let snap = try ScreenReader().read(axRect: pid == nil ? axRect : nil, pid: pid)
                        Log.write("döküm: \(snap.appName) · \(snap.windowTitle) resimler: \(snap.imageURLs.map { String($0.absoluteString.prefix(120)) })\n\(snap.text.prefix(600))")
                    } catch { Log.write("döküm hatası: \(error.localizedDescription)") }
                }
            }
        }
        #endif

        // Pano yanıtları yalnızca bir oturum sürerken çalışır; Bitir'den sonra kendiliğinden cevap verilmez.
        assistant.acceptsClipboard = { [weak self] in self?.assistant.isActive ?? false }
        assistant.onWantsPanel = { [weak self] in self?.panel.show(focus: false) }
    }

    /// Dil değiştiğinde AppKit menüleri, ayar sekmeleri ve pencere başlıklarını anında yeniler.
    private func observeLanguageChanges() {
        languageCancellable = AppSettings.shared.$language
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.setupEditMenu()
                    self.refreshStatusMenu()
                    if let tabs = self.settingsWindow?.contentViewController as? NSTabViewController {
                        SettingsPane.updateTitles(in: tabs)
                        let idx = tabs.selectedTabViewItemIndex
                        if idx >= 0 && idx < tabs.tabViewItems.count {
                            self.settingsWindow?.title = tabs.tabViewItems[idx].label
                        }
                    }
                    self.feedbackWindow?.title = L10n.t("Geliştiriciye Öneride Bulun — Ghostlens",
                                                        "Suggest to Developer — Ghostlens")
                }
            }
    }

    /// Uygulama zaten açıkken simgesine yeniden tıklanırsa ana paneli göster.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainSurface()
        return false
    }

    /// Kullanıcının gördüğü ilk yüzey: doğrudan Ghostlens paneli.
    private func showMainSurface() {
        panel.show()
    }

    /// Uygulama kapanırken Claude Code süreci de kapansın; geçici klasör silinsin.
    func applicationWillTerminate(_ notification: Notification) {
        ClaudeCodeSession.shared.shutdownForTermination()
    }

    // MARK: Akış

    private func selectRegion() {
        guard AccessGuard.allows("alan seçimi") else { return }
        let mode = AppSettings.shared.captureMode
        Log.write("alan seçimi istendi, mod: \(mode.rawValue), izin: \(mode.hasPermission)")
        guard mode.hasPermission else {
            panel.show()
            mode.requestPermission()
            mode.openPermissionSettings()
            return
        }
        let wasVisible = panel.isVisible
        panel.hide()
        selector.begin { [weak self] region in
            guard let self else { return }
            guard let region else {
                if wasVisible { self.panel.show() }
                return
            }
            Log.write("alan seçildi: \(region.rect) tam ekran: \(region.isFullScreen)")
            self.assistant.start(region: region)
            self.overlay.show(region)
            self.panel.place(near: region)
            self.panel.show()
        }
    }

    private func openSettings(pane: SettingsPane? = nil) {
        if settingsWindow == nil {
            // Standart macOS ayar penceresi: araç çubuğu sekmeleri, başlık seçili sekmenin adı olur.
            let controller = SettingsPane.makeController(onOpenFeedback: { [weak self] in
                self?.openFeedback()
            })
            let window = NSWindow(contentViewController: controller)
            window.styleMask = [.titled, .closable]
            window.toolbarStyle = .preference
            window.isReleasedWhenClosed = false
            window.applySharingPreference()
            settingsWindow = window
        }
        if let pane, let index = SettingsPane.allCases.firstIndex(of: pane),
           let tabs = settingsWindow?.contentViewController as? NSTabViewController {
            tabs.selectedTabViewItemIndex = index
        }
        settingsWindow?.center()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func openFeedback() {
        if feedbackWindow == nil {
            let hosting = NSHostingController(rootView: FeedbackView { [weak self] in
                self?.feedbackWindow?.close()
            })
            let window = NSWindow(contentViewController: hosting)
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.applySharingPreference()
            feedbackWindow = window
        }
        feedbackWindow?.title = L10n.t("Geliştiriciye Öneride Bulun — Ghostlens",
                                       "Suggest to Developer — Ghostlens")
        feedbackWindow?.center()
        NSApp.activate(ignoringOtherApps: true)
        feedbackWindow?.makeKeyAndOrderFront(nil)
    }

    #if DEBUG
    /// Test için: ayar penceresinin her sekmesini PNG olarak kayıt klasörüne yazar.
    private func snapshotSettings() {
        openSettings()
        guard let window = settingsWindow,
              let tabs = window.contentViewController as? NSTabViewController else { return }
        let logs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs")
        // Sekmeleri sırayla seç; her seçimden sonra çizilmesini bekleyip yakala.
        func step(_ index: Int) {
            guard index < tabs.tabViewItems.count else { return }
            tabs.selectedTabViewItemIndex = index
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                if let view = window.contentView?.superview ?? window.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?
                        .write(to: logs.appendingPathComponent("ghostlens-settings-\(index).png"))
                }
                step(index + 1)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { step(0) }
    }
    #endif

    // MARK: Menü çubuğu

    /// Menü çubuğunda görünmese de ⌘C / ⌘V / ⌘X / ⌘A / ⌘Z kısayolları bu menü üzerinden çalışır.
    private func setupEditMenu() {
        let editTitle = L10n.t("Düzen", "Edit")
        let edit = NSMenu(title: editTitle)
        edit.addItem(withTitle: L10n.t("Geri Al", "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: L10n.t("Yinele", "Redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: L10n.t("Kes", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L10n.t("Kopyala", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L10n.t("Yapıştır", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L10n.t("Tümünü Seç", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let editItem = NSMenuItem(title: editTitle, action: nil, keyEquivalent: "")
        editItem.submenu = edit
        let appMenu = NSMenu(title: "Ghostlens")
        appMenu.addItem(item(L10n.t("Ayarlar…", "Settings…"), key: ",", modifiers: [.command]) { [weak self] in
            self?.openSettings()
        })
        appMenu.addItem(item(L10n.t("Geliştiriciye Öneride Bulun…", "Suggest to Developer…")) { [weak self] in
            self?.openFeedback()
        })
        appMenu.addItem(item(L10n.t("Güncellemeleri Denetle…", "Check for Updates…")) {
            UpdateService.shared.checkForUpdates()
        })
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L10n.t("Ghostlens'ten Çık", "Quit Ghostlens"),
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem(title: "Ghostlens", action: nil, keyEquivalent: "")
        appItem.submenu = appMenu

        let main = NSMenu()
        main.addItem(appItem)
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateStatusIcon(.idle)
        refreshStatusMenu()
    }

    private func refreshStatusMenu() {
        let menu = NSMenu()
        menu.addItem(item(L10n.t("Alan seç ve başlat", "Select region & start"), key: "2") { [weak self] in
            self?.selectRegion()
        })
        menu.addItem(item(L10n.t("Paneli göster / gizle", "Show / hide panel"), key: "1") { [weak self] in
            self?.panel.toggle()
        })
        menu.addItem(item(L10n.t("Oturumu bitir", "End session")) { [weak self] in
            self?.assistant.stop()
        })
        menu.addItem(.separator())
        menu.addItem(item(L10n.t("Ayarlar…", "Settings…")) { [weak self] in self?.openSettings() })
        menu.addItem(item(L10n.t("Geliştiriciye Öneride Bulun…", "Suggest to Developer…")) { [weak self] in
            self?.openFeedback()
        })
        menu.addItem(item(L10n.t("Güncellemeleri Denetle…", "Check for Updates…")) {
            UpdateService.shared.checkForUpdates()
        })
        menu.addItem(item(L10n.t("Çıkış", "Quit")) { NSApp.terminate(nil) })
        statusItem.menu = menu
    }

    private func updateStatusIcon(_ status: Assistant.Status) {
        let name: String
        switch status {
        case .idle: name = assistant.isActive ? "eye" : "eye.slash"
        case .watching: name = "eye.fill"
        case .thinking: name = "sparkles"
        }
        statusItem?.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "Ghostlens")
    }

    private func item(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = [.command, .shift],
                      action: @escaping () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, keyEquivalent: key, handler: action)
        if !key.isEmpty { item.keyEquivalentModifierMask = modifiers }
        return item
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, keyEquivalent: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: keyEquivalent)
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }
}

// Başsız bütünlük sorgusu: negatif test betiği (scripts/negative-test.sh) için. Uygulamayı açmaz.
if CommandLine.arguments.contains("--integrity-check") {
    let intact = RuntimeIntegrity.currentProcessIsIntact()
    print(intact ? "integrity: ok" : "integrity: fail")
    exit(intact ? 0 : 3)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
