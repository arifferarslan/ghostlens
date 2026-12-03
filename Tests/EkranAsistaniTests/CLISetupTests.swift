import XCTest
@testable import EkranAsistani

final class CLISetupTests: XCTestCase {
    private let script = Data("#!/bin/sh\nset -eu\necho ok\n".utf8)

    // MARK: Betik doğrulama

    func testValidScriptFromOfficialHostPasses() {
        for provider in CLIProvider.allCases {
            XCTAssertNil(CLISetupSupport.validateScript(
                data: script, finalURL: provider.installScriptURL, statusCode: 200,
                trustedHosts: provider.trustedScriptHosts), provider.rawValue)
        }
    }

    func testCodexRedirectToOfficialReleaseHostPasses() {
        XCTAssertNil(CLISetupSupport.validateScript(
            data: script, finalURL: URL(string: "https://releases.openai.com/codex/install.sh"), statusCode: 200,
            trustedHosts: CLIProvider.codex.trustedScriptHosts))
    }

    func testRedirectToUnknownHostIsRejected() {
        let problem = CLISetupSupport.validateScript(
            data: script, finalURL: URL(string: "https://evil.example.com/install.sh"), statusCode: 200,
            trustedHosts: CLIProvider.claude.trustedScriptHosts)
        XCTAssertEqual(problem, .untrustedHost("evil.example.com"))
    }

    func testPlainHTTPIsRejected() {
        let problem = CLISetupSupport.validateScript(
            data: script, finalURL: URL(string: "http://claude.ai/install.sh"), statusCode: 200,
            trustedHosts: CLIProvider.claude.trustedScriptHosts)
        XCTAssertEqual(problem, .untrustedHost("claude.ai"))
    }

    func testHTMLErrorPageIsNotRun() {
        let html = Data("<!doctype html><title>Blocked</title>".utf8)
        XCTAssertEqual(CLISetupSupport.validateScript(
            data: html, finalURL: CLIProvider.codex.installScriptURL, statusCode: 200,
            trustedHosts: CLIProvider.codex.trustedScriptHosts), .notAScript)
    }

    func testNonOKStatusIsRejected() {
        XCTAssertEqual(CLISetupSupport.validateScript(
            data: script, finalURL: CLIProvider.codex.installScriptURL, statusCode: 403,
            trustedHosts: CLIProvider.codex.trustedScriptHosts), .badStatus(403))
    }

    func testOversizedScriptIsRejected() {
        var big = Data("#!/bin/sh\n".utf8)
        big.append(Data(repeating: 0x61, count: CLISetupSupport.maxScriptBytes))
        XCTAssertEqual(CLISetupSupport.validateScript(
            data: big, finalURL: CLIProvider.claude.installScriptURL, statusCode: 200,
            trustedHosts: CLIProvider.claude.trustedScriptHosts), .tooLarge)
    }

    func testOfficialScriptURLsAreHTTPSOnTrustedHosts() {
        for provider in CLIProvider.allCases {
            let url = provider.installScriptURL
            XCTAssertEqual(url.scheme, "https")
            XCTAssertTrue(provider.trustedScriptHosts.contains(url.host ?? ""))
        }
    }

    // MARK: Çıktı ayrıştırma

    func testStripsANSIAndSplitsCarriageReturns() {
        let lines = CLISetupSupport.lines(from: "\u{1B}[32m==> Installing\u{1B}[0m\r50%\r100%\n\n  done  \n")
        XCTAssertEqual(lines, ["==> Installing", "50%", "100%", "done"])
    }

    func testFindsClaudeLoginURL() {
        let line = "https://claude.ai/oauth/authorize?code=true&client_id=abc&state=xyz"
        XCTAssertEqual(CLISetupSupport.loginURL(in: line)?.host, "claude.ai")
    }

    func testFindsCodexLoginURL() {
        let line = "https://auth.openai.com/oauth/authorize?response_type=code&client_id=app"
        XCTAssertEqual(CLISetupSupport.loginURL(in: line)?.host, "auth.openai.com")
    }

    func testIgnoresUnrelatedURLs() {
        XCTAssertNil(CLISetupSupport.loginURL(in: "Docs: https://code.claude.com/docs"))
        XCTAssertNil(CLISetupSupport.loginURL(in: "https://evil.example.com/oauth/authorize?x=1"))
        XCTAssertNil(CLISetupSupport.loginURL(in: "Starting local login server on http://localhost:1455."))
    }

    func testSummaryPrefersMeaningfulTail() {
        let summary = CLISetupSupport.summary(of: ["==> Downloading", "a", "b", "Checksum verification failed", "==> Cleanup"])
        XCTAssertEqual(summary, "a\nb\nChecksum verification failed")
    }

    func testCodexAPIKeyLoginIsNotTreatedAsSubscription() {
        XCTAssertTrue(CLISetupSupport.codexUsesAPIKey("API key configured - sk-…abcd"))
        XCTAssertFalse(CLISetupSupport.codexUsesAPIKey("Logged in using ChatGPT"))
    }

    // MARK: Sağlayıcı ayarları

    func testLoginArgumentsUseSubscriptionFlows() {
        XCTAssertEqual(CLIProvider.claude.loginArguments, ["auth", "login", "--claudeai"])
        XCTAssertEqual(CLIProvider.codex.loginArguments, ["login"])
    }

    func testInstallEnvironmentDropsAPIKeysAndIsNonInteractive() {
        let codexEnv = CLIProvider.codex.installEnvironment()
        XCTAssertNil(codexEnv["OPENAI_API_KEY"])
        XCTAssertNil(codexEnv["ANTHROPIC_API_KEY"])
        XCTAssertEqual(codexEnv["CODEX_NON_INTERACTIVE"], "1")
        XCTAssertTrue(codexEnv["PATH"]?.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path + "/.local/bin") ?? false)
        XCTAssertNil(CLIProvider.claude.installEnvironment()["CODEX_NON_INTERACTIVE"])
    }

    // MARK: Süreç

    func testStreamingProcessEmitsLinesAndExitCode() async throws {
        let process = StreamingProcess(executable: URL(fileURLWithPath: "/bin/sh"),
                                       arguments: ["-c", "printf 'one\\ntwo\\n'; printf 'err\\n' >&2; exit 3"],
                                       environment: ["PATH": "/usr/bin:/bin"])
        let collector = await LineCollector()
        let code = try await process.run { line in collector.lines.append(line) }
        // Satırlar ana iş parçacığına ayrı görevlerle gelir; işlenmeleri için kısa bekle.
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(code, 3)
        let lines = await MainActor.run { collector.lines }
        XCTAssertEqual(Set(lines), ["one", "two", "err"])
    }

    func testStreamingProcessForwardsStdin() async throws {
        let process = StreamingProcess(executable: URL(fileURLWithPath: "/bin/sh"),
                                       arguments: ["-c", "printf 'Paste code here if prompted > '; read code; echo got:$code"],
                                       environment: ["PATH": "/usr/bin:/bin"])
        let collector = await LineCollector()
        Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            process.write("abc123")
        }
        let code = try await process.run { line in collector.lines.append(line) }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(code, 0)
        let lines = await MainActor.run { collector.lines }
        XCTAssertTrue(lines.contains("got:abc123"), "\(lines)")
        XCTAssertTrue(lines.contains { $0.hasPrefix("Paste code here") }, "\(lines)")
    }
}

@MainActor
private final class LineCollector {
    var lines: [String] = []
}
