import AppKit
import ApplicationServices

/// Erişilebilirlik (Accessibility) API'si ile ekrandaki yazıları okur. Ekran görüntüsü almaz,
/// ekran kaydı izni gerektirmez; yalnızca Erişilebilirlik izni ister.
/// `read` arka planda çağrılabilir; uzun ağaçları gezerken arayüzü kilitlemez.
final class ScreenReader: @unchecked Sendable {
    struct Snapshot: Equatable {
        var appName: String
        var windowTitle: String
        var selectedText: String
        var text: String
        /// Alanla en çok örtüşen resimlerin adresleri (web sayfalarındaki <img>). En büyük örtüşme önce.
        var imageURLs: [URL] = []

        var isEmpty: Bool { text.isEmpty && selectedText.isEmpty }

        /// Modele gönderilecek biçim.
        var promptBlock: String {
            var parts = ["Uygulama: \(appName)" + (windowTitle.isEmpty ? "" : " · Pencere: \(windowTitle)")]
            if !selectedText.isEmpty {
                parts.append("Kullanıcının seçili metni:\n\"\"\"\n\(selectedText)\n\"\"\"")
            }
            parts.append(text.isEmpty
                         ? "(Bu alanda okunabilir metin bulunamadı.)"
                         : "Alandaki metin:\n\"\"\"\n\(text)\n\"\"\"")
            return parts.joined(separator: "\n\n")
        }
    }

    enum ReadError: LocalizedError {
        case noPermission
        case noWindow

        var errorDescription: String? {
            switch self {
            case .noPermission:
                return "Erişilebilirlik izni yok. Ayarlar › Beyin sekmesinden izin ver."
            case .noWindow:
                return "Bu alanda okunabilir bir pencere bulunamadı."
            }
        }
    }

    static var hasPermission: Bool { AXIsProcessTrusted() }

    /// Güncelleme sonrası eski derlemeden kalan bozuk/eski Erişilebilirlik kaydını temizler.
    /// Yalnızca izin şu an `false` ise çalışır; çalışan uygulamayı kapatmaz.
    static func resetStalePermissionIfNeeded() {
        guard !hasPermission, let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", "Accessibility", bundleID]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let deadline = Date().addingTimeInterval(2)
            while process.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.02)
            }
            if process.isRunning { process.terminate() }
        } catch {
            Log.write("tccutil sıfırlama atlandı: \(error.localizedDescription)")
        }
    }

    static func requestPermission() {
        resetStalePermissionIfNeeded()
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openPermissionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Tek okumada en fazla bu kadar karakter gönderilir.
    private let maxChars = 12_000
    private let maxElements = 5_000
    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private let lock = NSLock()
    private var enhancedPIDs: Set<pid_t> = []
    private var _lastExternalApp: NSRunningApplication?
    private var activationObserver: NSObjectProtocol?
    /// Okuma sırasında bulunan resimler. `read` aynı anda tek bir yerden çağrılır (readLock).
    private var images: [(url: URL, overlap: CGFloat)] = []
    private let readLock = NSLock()

    private var lastExternalApp: NSRunningApplication? {
        get { lock.lock(); defer { lock.unlock() }; return _lastExternalApp }
        set { lock.lock(); _lastExternalApp = newValue; lock.unlock() }
    }

    init() {
        lastExternalApp = NSWorkspace.shared.frontmostApplication
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            guard let self, app.processIdentifier != self.ownPID else { return }
            self.lastExternalApp = app
        }
    }

    /// - Parameter axRect: AX koordinatlarında okunacak alan. `nil` ise aktif pencerenin tamamı okunur.
    /// - Parameter pid: Verilirse (test için) o uygulamanın odaktaki penceresi okunur.
    func read(axRect: CGRect?, pid: pid_t? = nil) throws -> Snapshot {
        guard ScreenReader.hasPermission else { throw ReadError.noPermission }
        readLock.lock()
        defer { readLock.unlock() }

        let target: (app: NSRunningApplication, window: AXUIElement)
        if let pid, let app = NSRunningApplication(processIdentifier: pid),
           let w = element(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute) {
            target = (app, w)
        } else if let axRect {
            guard let found = window(at: CGPoint(x: axRect.midX, y: axRect.midY)) else { throw ReadError.noWindow }
            target = found
        } else {
            guard let found = activeWindow() else { throw ReadError.noWindow }
            target = found
        }
        let clip = axRect

        let appElement = AXUIElementCreateApplication(target.app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        let justEnabled = enableWebAccessibility(appElement, pid: target.app.processIdentifier)

        var lines: [String] = []
        var visited = 0
        var total = 0
        var roles: [String: Int] = [:]
        images = []
        collect(target.window, clip: clip, depth: 0, visited: &visited, total: &total, lines: &lines, roles: &roles)
        // Chrome/Electron erişilebilirlik ağacını açıldıktan sonra birkaç yüz milisaniyede kurar.
        // İlk okuma boş ya da yalnızca pencere başlığıyla dönerse ağaç dolana kadar kısa aralıklarla yeniden dene.
        var attempt = 0
        while ScreenReader.shouldRetryFirstRead(justEnabled: justEnabled, lines: lines, attempt: attempt) {
            attempt += 1
            Thread.sleep(forTimeInterval: 0.35)
            lines = []; visited = 0; total = 0; roles = [:]; images = []
            collect(target.window, clip: clip, depth: 0, visited: &visited, total: &total, lines: &lines, roles: &roles)
        }
        let top = roles.sorted { $0.value > $1.value }.prefix(12).map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        let imageURLs = images.sorted { $0.overlap > $1.overlap }.prefix(2).map(\.url)
        Log.write("okuma: \(target.app.localizedName ?? "?") öğe=\(visited) karakter=\(total) resim=\(images.count) roller: \(top)")

        return Snapshot(
            appName: target.app.localizedName ?? "Bilinmeyen uygulama",
            windowTitle: string(target.window, kAXTitleAttribute) ?? "",
            selectedText: selectedText(appElement),
            text: lines.joined(separator: "\n"),
            imageURLs: imageURLs
        )
    }

    // MARK: - Pencere bulma

    /// AX koordinatları ana ekranın sol üst köşesinden başlar; AppKit sol alttan.
    static func axRect(from rect: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Verilen noktadaki en üstteki (bize ait olmayan) normal pencere.
    /// CGWindowList'ten yalnızca sınır ve sahip bilgisi okunur; bu ekran kaydı izni gerektirmez.
    private func window(at point: CGPoint) -> (NSRunningApplication, AXUIElement)? {
        guard let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                     kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in infos {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.contains(point),
                  let app = NSRunningApplication(processIdentifier: pid) else { continue }

            let appElement = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(appElement, 0.5)
            let windows: [AXUIElement] = elements(appElement, kAXWindowsAttribute)
            let match = windows.first { frame(of: $0).map { close($0, bounds) } ?? false }
                ?? windows.first { frame(of: $0)?.contains(point) ?? false }
            if let match { return (app, match) }
        }
        return nil
    }

    /// "Tüm ekran" modunda: kullanıcının en son kullandığı (bizim dışımızdaki) uygulamanın odaktaki penceresi.
    private func activeWindow() -> (NSRunningApplication, AXUIElement)? {
        var app = NSWorkspace.shared.frontmostApplication
        if app?.processIdentifier == ownPID { app = lastExternalApp }
        guard let app else { return nil }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        if let focused: AXUIElement = element(appElement, kAXFocusedWindowAttribute) { return (app, focused) }
        if let main: AXUIElement = element(appElement, kAXMainWindowAttribute) { return (app, main) }
        return nil
    }

    private func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 4 && abs(a.minY - b.minY) < 4 &&
        abs(a.width - b.width) < 4 && abs(a.height - b.height) < 4
    }

    static let firstReadRetryLimit = 8

    /// Web erişilebilirliği bu okumada ilk kez açıldıysa ağaç henüz dolmamış olabilir.
    /// Chrome bu sırada yalnızca pencere başlığını verir; tek satır da boş sayılır.
    static func shouldRetryFirstRead(justEnabled: Bool, lines: [String], attempt: Int) -> Bool {
        justEnabled && lines.count <= 1 && attempt < firstReadRetryLimit
    }

    /// Chrome ve Electron uygulamaları web içeriğinin erişilebilirlik ağacını ancak istenince açar.
    /// - Returns: Bu uygulama için ilk kez açıldıysa `true`.
    @discardableResult
    private func enableWebAccessibility(_ app: AXUIElement, pid: pid_t) -> Bool {
        lock.lock()
        let isNew = enhancedPIDs.insert(pid).inserted
        lock.unlock()
        guard isNew else { return false }
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        return true
    }

    // MARK: - Metin toplama

    private static let skippedRoles: Set<String> = [
        "AXScrollBar", "AXMenuBar", "AXMenu", "AXToolbar", "AXImage", "AXSplitter", "AXValueIndicator",
    ]
    private static let containerOnlyRoles: Set<String> = [
        "AXWindow", "AXGroup", "AXScrollArea", "AXSplitGroup", "AXLayoutArea", "AXList", "AXOutline",
        "AXTable", "AXRow", "AXColumn", "AXTabGroup", "AXWebArea", "AXSection",
    ]

    #if DEBUG
    /// Test için: pencerenin ağacını rol ve çerçeveleriyle kayda yazar.
    func dumpTree(pid: pid_t, clip: CGRect?, limit: Int = 600) {
        guard let w = element(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute) else { return }
        var count = 0
        var out = ["ağaç, alan: \(String(describing: clip))"]
        func walk(_ e: AXUIElement, _ depth: Int) {
            guard count < limit else { return }
            count += 1
            let role = string(e, kAXRoleAttribute) ?? "?"
            let f = frame(of: e).map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "-"
            let kids = elements(e, kAXChildrenAttribute) as [AXUIElement]
            let hit = clip.flatMap { c in frame(of: e).map { $0.intersects(c) ? "✓" : "✗" } } ?? ""
            out.append(String(repeating: " ", count: depth) + "\(role) \(f) \(hit) c=\(kids.count)")
            for k in kids { walk(k, depth + 1) }
        }
        walk(w, 0)
        Log.write(out.joined(separator: "\n"))
    }
    #endif

    private func collect(_ element: AXUIElement, clip: CGRect?, depth: Int,
                         visited: inout Int, total: inout Int, lines: inout [String],
                         roles: inout [String: Int]) {
        guard depth < 60, visited < maxElements, total < maxChars else { return }
        visited += 1

        let role = string(element, kAXRoleAttribute) ?? ""
        roles[role, default: 0] += 1
        if role == "AXImage" { noteImage(element, clip: clip) }
        if ScreenReader.skippedRoles.contains(role) { return }

        if let clip, let f = frame(of: element), f.width > 0, f.height > 0, !f.intersects(clip) {
            return
        }

        if let text = ownText(element, role: role, clip: clip) {
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty, lines.last != cleaned {
                let room = maxChars - total
                let piece = cleaned.count > room ? String(cleaned.prefix(room)) + "…" : cleaned
                lines.append(piece)
                total += piece.count + 1
            }
            // Metin alanlarının çocukları genelde aynı metni tekrar eder.
            if role == "AXTextArea" || role == "AXTextField" || role == "AXStaticText" { return }
        }

        for child in elements(element, kAXChildrenAttribute) as [AXUIElement] {
            collect(child, clip: clip, depth: depth + 1, visited: &visited, total: &total, lines: &lines, roles: &roles)
            if total >= maxChars { return }
        }
    }

    /// Bir öğenin kendine ait metni. Uzun metin alanlarında (Terminal, editörler) yalnızca görünen kısım alınır.
    private func ownText(_ element: AXUIElement, role: String, clip: CGRect?) -> String? {
        if ScreenReader.containerOnlyRoles.contains(role) { return nil }

        if role == "AXTextArea" || role == "AXTextField" {
            if let visible = visibleString(element) { return visible }
        }
        if let value = string(element, kAXValueAttribute), !value.isEmpty { return value }
        if let title = string(element, kAXTitleAttribute), !title.isEmpty { return title }
        if role == "AXButton" || role == "AXLink" || role == "AXHeading" || role == "AXCell" {
            return string(element, kAXDescriptionAttribute)
        }
        return nil
    }

    /// Web sayfasındaki bir resmin adresini ve alanla örtüşmesini kaydeder. Küçük simgeler atlanır.
    private func noteImage(_ element: AXUIElement, clip: CGRect?) {
        guard let f = frame(of: element), f.width >= 80, f.height >= 80 else { return }
        let overlapRect = clip.map { f.intersection($0) } ?? f
        guard !overlapRect.isNull, overlapRect.width * overlapRect.height > 0 else { return }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXURLAttribute as CFString, &value) == .success,
              let url = value as? URL,
              ["http", "https", "data"].contains(url.scheme?.lowercased() ?? "") else { return }
        images.append((url, overlapRect.width * overlapRect.height))
    }

    private func visibleString(_ element: AXUIElement) -> String? {
        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXVisibleCharacterRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, kAXStringForRangeParameterizedAttribute as CFString, rangeValue, &result) == .success else { return nil }
        return result as? String
    }

    private func selectedText(_ app: AXUIElement) -> String {
        guard let focused: AXUIElement = element(app, kAXFocusedUIElementAttribute) else { return "" }
        let text = string(focused, kAXSelectedTextAttribute) ?? ""
        return String(text.prefix(4_000))
    }

    // MARK: - AX yardımcıları

    private func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let array = value as? [AXUIElement] else { return [] }
        return array
    }

    private func frame(of element: AXUIElement) -> CGRect? {
        var posValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let posValue, let sizeValue else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(posValue as! AXValue, .cgPoint, &point)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }
}
