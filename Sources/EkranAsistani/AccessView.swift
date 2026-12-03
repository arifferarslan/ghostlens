import AppKit
import SwiftUI

/// İlk açılış token ekranı. Geçerli erişim yokken kritik işlevler bu pencere kapanana kadar kapalıdır.
struct AccessView: View {
    @ObservedObject var access: PilotAccessService
    @State private var token = ""

    private var busy: Bool { access.state == .checking }

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
            Text("Pilot erişimi").font(.system(size: 18, weight: .semibold))
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)

            if access.state != .unconfigured {
                SecureField("Token", text: $token)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 320)
                    .onSubmit(submit)
                    .disabled(busy)
                Button(action: submit) {
                    if busy { ProgressView().controlSize(.small) } else { Text("Doğrula") }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(busy || token.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if case .denied(let message) = access.state {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
        }
        .padding(28)
        .frame(width: 400)
        .tint(Theme.violet)
    }

    private var subtitle: String {
        if access.state == .unconfigured {
            return "Bu derleme pilot sunucusuna bağlanacak şekilde yapılandırılmamış. Yöneticiden güncel paketi iste."
        }
        return "Sana verilen token'ı gir. Token yalnızca bu Mac'e bağlanır; AI isteklerin Ghostlens sunucusundan geçmez."
    }

    private func submit() {
        let value = token
        token = ""
        Task { await access.activate(token: value) }
    }
}

@MainActor
final class AccessWindowController {
    private var window: NSWindow?
    private let access: PilotAccessService

    init(access: PilotAccessService) { self.access = access }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: AccessView(access: access))
            let w = NSWindow(contentViewController: host)
            w.title = "Ghostlens"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.applySharingPreference()
            window = w
        }
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Pencere açıksa kapatır ve true döner (kullanıcı token'ı az önce girdi demektir).
    @discardableResult
    func hide() -> Bool {
        let wasVisible = window?.isVisible ?? false
        window?.orderOut(nil)
        return wasVisible
    }
}
