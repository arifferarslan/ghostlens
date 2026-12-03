import AppKit

/// Panoyu izler. ⌃⌘⇧4 ile panoya alınan ekran görüntülerini ve kopyalanan metni yakalar.
/// Hiçbir izin gerektirmez.
@MainActor
final class ClipboardWatcher {
    enum Item {
        case image(CGImage)
        case text(String)
    }

    var onNewItem: ((Item) -> Void)?

    private let pasteboard = NSPasteboard.general
    private var lastChangeCount: Int
    private var timer: Timer?

    init() {
        lastChangeCount = pasteboard.changeCount
    }

    func start() {
        guard timer == nil else { return }
        // Başlamadan önce panoda olan şeyi yeni sayma.
        lastChangeCount = pasteboard.changeCount
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Uygulamanın kendi yazdığı pano içeriğini yeni olay sayma.
    func markSeen() {
        lastChangeCount = pasteboard.changeCount
    }

    /// Panodaki güncel metin (paneldeki "Panodakine bak" düğmesi için).
    var currentText: String? {
        pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func poll() {
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count

        // Parola yöneticileri kopyaladıkları değeri bu türle işaretler; onlara hiç dokunma.
        let types = pasteboard.types ?? []
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
        if types.contains(concealed) || types.contains(transient) { return }

        if types.contains(.png) || types.contains(.tiff),
           let image = NSImage(pasteboard: pasteboard),
           let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            onNewItem?(.image(cg))
        } else if let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty {
            onNewItem?(.text(text))
        }
    }
}
