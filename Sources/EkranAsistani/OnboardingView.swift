import AppKit
import Foundation

/// İlk kurulum durumunu belirleyen saf kurallar (birim testleriyle kapsanır).
enum SetupPolicy {
    enum PrimaryStep: Equatable {
        case permission
        case brain
        case ready
    }

    static func shouldShowOnboarding(hasPermission: Bool, hasBrain: Bool) -> Bool {
        !hasPermission || !hasBrain
    }

    static func primaryStep(hasPermission: Bool, hasBrain: Bool) -> PrimaryStep {
        if !hasPermission { return .permission }
        if !hasBrain { return .brain }
        return .ready
    }
}

/// İzin değişikliğinden sonra gerekirse uygulamayı temizce yeniden başlatır.
@MainActor
enum AppRelauncher {
    static func relaunch() {
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app" else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 0.4; open -n \"$1\"", "--", bundleURL.path]
        try? process.run()
        NSApp.terminate(nil)
    }
}
