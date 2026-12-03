import AppKit

/// İzlenen alan: global AppKit koordinatlarında (sol alt köşe başlangıç) bir dikdörtgen ve ait olduğu ekran.
struct WatchRegion {
    var rect: CGRect
    var screen: NSScreen
    var isFullScreen: Bool

    var displayID: CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// ScreenCaptureKit'in beklediği, ekranın sol üst köşesine göre koordinatlar.
    var displayLocalRect: CGRect {
        let f = screen.frame
        return CGRect(x: rect.minX - f.minX,
                      y: f.maxY - rect.maxY,
                      width: rect.width,
                      height: rect.height)
    }
}

/// Shift+Cmd+4 benzeri alan seçici. Sürükle = alan, tıkla / Enter = aktif pencere, Esc = iptal.
final class RegionSelector {
    private var windows: [SelectionWindow] = []
    private var completion: ((WatchRegion?) -> Void)?

    func begin(completion: @escaping (WatchRegion?) -> Void) {
        // Önceki seçim yarım kaldıysa temizle; aksi hâlde kısayol bir daha hiç açılmaz.
        if !windows.isEmpty {
            windows.forEach { $0.orderOut(nil) }
            windows.removeAll()
            NSCursor.pop()
        }
        self.completion = completion
        if NSApp.isHidden { NSApp.unhide(nil) }
        NSApp.activate(ignoringOtherApps: true)

        for screen in NSScreen.screens {
            let window = SelectionWindow(screen: screen) { [weak self] region in
                self?.finish(region)
            }
            windows.append(window)
            window.orderFrontRegardless()
            Log.write("seçici penceresi: \(screen.frame) görünür: \(window.isVisible) ekranda: \(window.occlusionState.contains(.visible)) uygulama gizli: \(NSApp.isHidden) aktif: \(NSApp.isActive)")
        }
        // İmlecin bulunduğu ekrandaki pencere klavyeyi alsın.
        let mouse = NSEvent.mouseLocation
        let target = windows.first { $0.frame.contains(mouse) } ?? windows.first
        target?.makeKey()
        NSCursor.crosshair.push()
    }

    private func finish(_ region: WatchRegion?) {
        NSCursor.pop()
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        let completion = self.completion
        self.completion = nil
        completion?(region)
    }
}

/// Tam ekran uygulamaların üstünde de görünebilmesi için etkinleştirmeyen panel.
private final class SelectionWindow: NSPanel {
    init(screen: NSScreen, onDone: @escaping (WatchRegion?) -> Void) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        hidesOnDeactivate = false
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        setFrame(screen.frame, display: false)
        contentView = SelectionView(screen: screen, onDone: onDone)
        applySharingPreference()
    }

    override var canBecomeKey: Bool { true }
}

private final class SelectionView: NSView {
    private let screen: NSScreen
    private let onDone: (WatchRegion?) -> Void
    private var start: NSPoint?
    private var current: NSPoint?

    init(screen: NSScreen, onDone: @escaping (WatchRegion?) -> Void) {
        self.screen = screen
        self.onDone = onDone
        super.init(frame: NSRect(origin: .zero, size: screen.frame.size))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        window?.makeFirstResponder(self)
    }

    private var selection: NSRect? {
        guard let start, let current else { return nil }
        return NSRect(x: min(start.x, current.x), y: min(start.y, current.y),
                      width: abs(start.x - current.x), height: abs(start.y - current.y))
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.28).setFill()
        bounds.fill()

        if let sel = selection {
            NSGraphicsContext.current?.compositingOperation = .clear
            sel.fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver

            let border = NSBezierPath(roundedRect: sel.insetBy(dx: -1, dy: -1), xRadius: 4, yRadius: 4)
            border.lineWidth = 2
            Theme.nsCyan.setStroke()
            border.stroke()

            drawPill("\(Int(sel.width)) × \(Int(sel.height))", size: 11, monospaced: true,
                     at: NSPoint(x: sel.maxX - 4, y: sel.minY - 8), anchor: .topRight)
        }
        // Üstte sabit yardım kutusu (macOS HUD görünümünde).
        drawPill("Sürükle: alan seç   ·   Tıkla / ↩: aktif pencere   ·   Esc: iptal", size: 13, monospaced: false,
                 at: NSPoint(x: bounds.midX, y: bounds.maxY - 60), anchor: .topCenter)
    }

    private enum Anchor { case topCenter, topRight }

    private func drawPill(_ text: String, size: CGFloat, monospaced: Bool, at point: NSPoint, anchor: Anchor) {
        let font = monospaced ? NSFont.monospacedSystemFont(ofSize: size, weight: .medium)
                              : NSFont.systemFont(ofSize: size, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.white, .font: font]
        let string = text as NSString
        let textSize = string.size(withAttributes: attrs)
        let pad = NSSize(width: size * 1.1, height: size * 0.55)
        let w = textSize.width + pad.width * 2, h = textSize.height + pad.height * 2
        let x = anchor == .topCenter ? point.x - w / 2 : point.x - w
        let rect = NSRect(x: x, y: point.y - h, width: w, height: h)
        NSColor(white: 0.08, alpha: 0.82).setFill()
        NSBezierPath(roundedRect: rect, xRadius: h / 2, yRadius: h / 2).fill()
        NSColor(white: 1, alpha: 0.12).setStroke()
        NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: h / 2, yRadius: h / 2).stroke()
        string.draw(at: NSPoint(x: rect.minX + pad.width, y: rect.minY + pad.height), withAttributes: attrs)
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        current = start
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        guard let sel = selection, sel.width >= 20, sel.height >= 20 else {
            finishFullScreen()
            return
        }
        let global = sel.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
        onDone(WatchRegion(rect: global, screen: screen, isFullScreen: false))
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: onDone(nil)                    // Esc
        case 36, 76, 3: finishFullScreen()      // Enter, keypad Enter, F
        default: super.keyDown(with: event)
        }
    }

    private func finishFullScreen() {
        onDone(WatchRegion(rect: screen.frame, screen: screen, isFullScreen: true))
    }
}

/// İzlenen alanın etrafındaki ince çerçeve. Tıklamaları geçirir, ekran görüntüsüne girmez.
final class RegionOverlay {
    private var window: NSWindow?

    func show(_ region: WatchRegion) {
        hide()
        guard !region.isFullScreen else { return }
        let frame = region.rect.insetBy(dx: -3, dy: -3)
        let w = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        w.hidesOnDeactivate = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.level = .floating
        w.hasShadow = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        w.contentView = BorderView(frame: NSRect(origin: .zero, size: frame.size))
        w.applySharingPreference()
        w.orderFrontRegardless()
        window = w
    }

    func setActive(_ active: Bool) {
        (window?.contentView as? BorderView)?.active = active
    }

    func hide() {
        window?.orderOut(nil)
        window = nil
    }

    private final class BorderView: NSView {
        var active = false { didSet { needsDisplay = true } }

        override func draw(_ dirtyRect: NSRect) {
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 4, yRadius: 4)
            path.lineWidth = 2
            path.setLineDash([6, 4], count: 2, phase: 0)
            (active ? Theme.nsViolet : Theme.nsCyan).withAlphaComponent(0.9).setStroke()
            path.stroke()
        }
    }
}
