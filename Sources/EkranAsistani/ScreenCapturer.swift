import AppKit
import ScreenCaptureKit

enum CaptureError: LocalizedError {
    case noPermission
    case displayNotFound

    var errorDescription: String? {
        switch self {
        case .noPermission:
            return "Ekran kaydı izni yok. Sistem Ayarları › Gizlilik ve Güvenlik › Ekran ve Sistem Ses Kaydı'ndan Ghostlens'e izin ver, sonra uygulamayı yeniden aç."
        case .displayNotFound:
            return "Seçilen ekran bulunamadı. Alanı yeniden seç."
        }
    }
}

/// Seçilen alanın anlık görüntüsünü alır. Uygulamanın kendi pencereleri (panel, çerçeve) görüntüye girmez.
final class ScreenCapturer {
    /// Modele gönderilen görüntünün uzun kenarı en fazla bu kadar piksel olur (token tasarrufu).
    static let maxLongEdge: CGFloat = 1568

    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    @discardableResult
    static func requestPermission() -> Bool { CGRequestScreenCaptureAccess() }

    func capture(_ region: WatchRegion) async throws -> CGImage {
        guard ScreenCapturer.hasPermission else { throw CaptureError.noPermission }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == region.displayID }) else {
            throw CaptureError.displayNotFound
        }
        let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])

        let local = region.displayLocalRect
        let scale = region.screen.backingScaleFactor
        var pixelW = local.width * scale
        var pixelH = local.height * scale
        let longEdge = max(pixelW, pixelH)
        if longEdge > ScreenCapturer.maxLongEdge {
            let k = ScreenCapturer.maxLongEdge / longEdge
            pixelW *= k
            pixelH *= k
        }

        let config = SCStreamConfiguration()
        config.sourceRect = local
        config.width = Int(pixelW.rounded())
        config.height = Int(pixelH.rounded())
        config.showsCursor = false
        config.scalesToFit = true

        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}

/// Ekranın değişip değişmediğini ucuza anlamak için görüntünün küçük gri parmak izi.
struct FrameSignature {
    private static let side = 32
    let pixels: [UInt8]

    init(_ image: CGImage) {
        let side = FrameSignature.side
        var buffer = [UInt8](repeating: 0, count: side * side)
        buffer.withUnsafeMutableBytes { raw in
            if let ctx = CGContext(data: raw.baseAddress, width: side, height: side,
                                   bitsPerComponent: 8, bytesPerRow: side,
                                   space: CGColorSpaceCreateDeviceGray(),
                                   bitmapInfo: CGImageAlphaInfo.none.rawValue) {
                ctx.interpolationQuality = .medium
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            }
        }
        pixels = buffer
    }

    /// 0-255 arası ortalama mutlak fark.
    func distance(to other: FrameSignature) -> Double {
        var total = 0
        for i in 0..<pixels.count {
            total += abs(Int(pixels[i]) - Int(other.pixels[i]))
        }
        return Double(total) / Double(pixels.count)
    }
}

extension CGImage {
    /// Uzun kenarı en fazla `maxLongEdge` piksel olacak şekilde küçült.
    func limited(to maxLongEdge: CGFloat = ScreenCapturer.maxLongEdge) -> CGImage {
        let longEdge = CGFloat(max(width, height))
        guard longEdge > maxLongEdge else { return self }
        let k = maxLongEdge / longEdge
        let w = Int(CGFloat(width) * k), h = Int(CGFloat(height) * k)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return self }
        ctx.interpolationQuality = .high
        ctx.draw(self, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? self
    }

    /// Modele gönderilmek üzere JPEG, base64.
    func jpegBase64(quality: Double = 0.8) -> String? {
        let rep = NSBitmapImageRep(cgImage: self)
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]) else {
            return nil
        }
        return data.base64EncodedString()
    }
}
