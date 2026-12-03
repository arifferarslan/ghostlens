import AppKit
import SwiftUI
import Combine

/// Her zaman üstte duran, yarı şeffaf (buzlu cam) sohbet paneli.
@MainActor
final class PanelController {
    private let panel: FloatingPanel
    private var opacityObserver: AnyCancellable?

    init(assistant: Assistant, actions: PanelActions) {
        panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 520))

        let blur = NSVisualEffectView()
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 14
        blur.layer?.masksToBounds = true

        let hosting = NSHostingView(rootView: ChatView(assistant: assistant, actions: actions))
        // İçerik (ör. talimat düzenleyicisi) açılıp kapanınca pencere boyu değişmesin; boyut yalnızca kullanıcıda.
        hosting.sizingOptions = []
        hosting.translatesAutoresizingMaskIntoConstraints = false
        blur.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: blur.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: blur.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: blur.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: blur.bottomAnchor),
        ])
        panel.contentView = blur

        opacityObserver = AppSettings.shared.$panelOpacity.sink { [weak panel] value in
            panel?.alphaValue = CGFloat(value)
        }
        placeTopRight()
    }

    var isVisible: Bool { panel.isVisible }

    func show(focus: Bool = true) {
        if !panel.isVisible { panel.orderFrontRegardless() }
        if focus {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKey()
        }
    }

    func hide() { panel.orderOut(nil) }

    #if DEBUG
    /// Test için: panel içeriğini PNG olarak kaydeder (ekran kaydı izni gerektirmez).
    func snapshot(to url: URL) {
        guard let view = panel.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
    #endif

    func toggle() { isVisible ? hide() : show() }

    /// Paneli izlenen alanı kapatmayacak bir yere koy: alanın sağı, olmazsa solu, olmazsa ekranın sağ üstü.
    func place(near region: WatchRegion) {
        guard !region.isFullScreen else { return }
        let visible = region.screen.visibleFrame
        let size = panel.frame.size
        let gap: CGFloat = 12
        var origin = NSPoint(x: region.rect.maxX + gap, y: region.rect.maxY - size.height)
        if origin.x + size.width > visible.maxX {
            origin.x = region.rect.minX - gap - size.width
        }
        if origin.x < visible.minX {
            placeTopRight(on: region.screen)
            return
        }
        origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        panel.setFrameOrigin(origin)
    }

    private func placeTopRight(on screen: NSScreen? = NSScreen.main) {
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: visible.maxX - size.width - 16, y: visible.maxY - size.height - 16))
    }
}

struct PanelActions {
    var selectRegion: () -> Void
    var hidePanel: () -> Void
    var openSettings: () -> Void
    var openAISettings: () -> Void
    var openFeedback: () -> Void
    var checkForUpdates: () -> Void
}

final class FloatingPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   // Başlık çubuğu yok: üstte boş şerit kalmasın. Kapatma paneldeki × düğmesinde,
                   // taşıma boş alandan sürükleyerek, boyutlandırma kenarlardan.
                   styleMask: [.borderless, .resizable, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isMovableByWindowBackground = true
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        minSize = NSSize(width: 300, height: 260)
        applySharingPreference()
    }

    override var canBecomeKey: Bool { true }
}
