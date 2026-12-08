# Ghostlens

[![License: MIT](https://img.shields.io/badge/License-MIT-62d6ff.svg)](LICENSE)
[![Platform: macOS 14+](https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-8f6dff.svg)](#installation)
[![SwiftUI](https://img.shields.io/badge/Native-SwiftUI-f05138.svg)](#architecture)
[![Release](https://img.shields.io/github/v/release/arifferarslan/ghostlens?color=38d996)](https://github.com/arifferarslan/ghostlens/releases)

<p align="center"><strong>English</strong> · <a href="README.tr.md">Türkçe</a></p>

<p align="center"><img src="assets/hero.jpg" alt="Ghostlens" width="100%"></p>

**Open-source native macOS AI screen assistant that stays invisible during screen shares — without requesting Screen Recording permission.**

Ghostlens reads screen text via the macOS Accessibility API, keeps its floating glass panel and selection frame completely out of Zoom, Google Meet, and Microsoft Teams screen shares, supports persistent standing instructions with auto-watch, and connects directly to your own **Claude**, **ChatGPT**, **OpenAI**, or **DeepSeek** account with zero intermediary servers.

## Why Ghostlens?

- **No recording indicator by default (no Screen Recording permission):** The default **Text + Clipboard** mode reads text through the macOS Accessibility API, never takes screenshots, and never asks for Screen Recording permission, so the menu bar recording indicator does not appear.
- **Invisible in screen shares:** All Ghostlens windows, panels, and selection overlays are excluded from screen capture in Zoom, Google Meet, Teams, and similar tools.
- **Standing Instructions + Auto-Watch:** Give Ghostlens a persistent instruction ahead of a meeting or document review (e.g., *"Reply in 2 concise bullet points when asked"*, *"Flag risky clauses"*). With **Auto-watch** enabled, it quietly monitors the selected area as content changes and only speaks up when there is something useful to say.
- **100% open source · bring your own AI:** No extra subscription, no invite tokens, and no proxy server. Use your existing Claude or ChatGPT subscription (via official CLIs) or your own API key (Claude, OpenAI, DeepSeek). Requests go straight from your Mac to your chosen provider.
- **Shape Ghostlens — you decide what's next:** Send a feature idea or bug report from inside the app, no code and no GitHub account needed. It is posted as a public issue in this repository (only what you type and, if you allow, app/macOS version; never screen content or keys), labeled for triage, and shipped suggestions are referenced in the release notes.

## Key Features

- **Select any region or window (`⌘⇧2`):** Drag to select an area just like macOS screenshots, or click / press `Enter` to follow the active window (`Esc` cancels).
- **Floating frosted-glass panel (`⌘⇧1`):** Toggle the always-on-top panel beside your selected area. Ask custom questions or use quick actions (*Translate*, *Explain*, *What should I do?*, *Clipboard*).
- **Standing Instructions:** Pin a persistent instruction that applies to every reply until you clear it (preserved across restarts).
- **Auto-Watch:** Automatically analyzes the watched region once screen changes settle, staying silent unless your instruction calls for a response.
- **Instant Clipboard Analysis (`⌃⌘⇧4`):** Copy any screenshot region to the clipboard and Ghostlens comments on it immediately — no Screen Recording permission needed. Password managers are automatically skipped.
- **Streaming replies & Dictation:** Hover over any reply to copy, stop streaming mid-response, or use native macOS Dictation (`Fn Fn`) inside the panel.
- **Bilingual UI:** Built-in English and Turkish interface switchable in Settings.

## Vision Modes

| Mode | How it sees | macOS Permission |
|---|---|---|
| **Text + Clipboard** *(default)* | Reads on-screen text directly via the macOS Accessibility API. Use clipboard (`⌃⌘⇧4`) for images and diagrams. | Accessibility |
| **Screenshot** *(optional)* | Captures the selected region as an image via ScreenCaptureKit to read visuals, charts, and diagrams. | Screen & System Audio Recording |

Switch modes anytime under **Settings › Vision**. Screen Recording permission is never requested unless you explicitly enable **Screenshot** mode.

Text reading works across browsers (web accessibility is enabled automatically for Chrome and Electron apps), Terminal (visible viewport), Xcode, PDF viewers, and native macOS apps.

## Supported AI Brains

Choose your preferred provider under **Settings › AI**:

- **Claude API:** Uses your own Anthropic API key (stored encrypted on your Mac). Supports Claude Opus, Sonnet, and Haiku models with streaming SSE responses and usage tracking.
- **OpenAI API:** Uses your own OpenAI API key with any configurable model ID (default `gpt-6-astra`) via the Chat Completions streaming API.
- **DeepSeek API:** Uses your own DeepSeek API key via the OpenAI-compatible client; fetches available models from `/models` (default `deepseek-chat`) and tracks cache hits & estimated cost. Text-only (no images sent).
- **Claude Subscription (Claude Code CLI):** Uses your signed-in official `claude` CLI directly against your Claude subscription — Ghostlens never reads, stores, or copies your auth session. Runs in lightweight mode (`--tools ""`, MCP/history disabled) and keeps a warm persistent session per watch window so follow-up answers stream faster. Can be installed and connected right from Settings.
- **ChatGPT Subscription (OpenAI Codex CLI):** Uses your signed-in official `codex` CLI (or the CLI bundled with the ChatGPT desktop app) directly against your ChatGPT subscription, including image support. Can be installed and connected right from Settings.

## Installation

### Quick Install (macOS 14+ · Apple Silicon)

Run the one-line installer in Terminal (installs to `/Applications/Ghostlens.app` without browser quarantine warnings):

```bash
curl -fsSL https://ghostlens.fulcrax.com/install.sh | bash
```

Or download `Ghostlens.dmg` directly from the [GitHub Releases](https://github.com/arifferarslan/ghostlens/releases) page.

### Build from Source

**Requirements:** macOS 14+ (Apple Silicon), Xcode 16+ / Swift 6+.

```bash
git clone https://github.com/arifferarslan/ghostlens.git
cd ghostlens
./scripts/build-app.sh
open "build/Ghostlens.app"
```

1. Follow the in-panel setup card (or open **Settings › Vision**) to grant **Accessibility** permission to Ghostlens.
2. Connect your **Claude** or **ChatGPT** subscription in Settings, or enter an **Anthropic / OpenAI / DeepSeek** API key and click **Save & Test**.
3. If macOS Accessibility stops responding after rebuilding locally with an ad-hoc signature, reset and re-grant the permission:

```bash
tccutil reset Accessibility com.arifferarslan.ekranasistani
```

## Architecture

Ghostlens is a lightweight, zero-Electron, pure Swift + SwiftUI macOS app.

| File | Responsibility |
|---|---|
| `main.swift` | Menu bar status item, global hotkeys, onboarding & permission flow, Edit menu |
| `RegionSelector.swift` | Screen region picker and dashed overlay frame |
| `ScreenReader.swift` | Accessibility API text extraction (native apps, browsers, Electron, Terminal, PDFs) |
| `ClipboardWatcher.swift` | Monitors clipboard images/text while skipping concealed password-manager entries |
| `ScreenCapturer.swift` | Optional ScreenCaptureKit screenshot capture |
| `Assistant.swift` | Watch session, chat history, standing instructions, auto-watch debounce loop |
| `ClaudeClient.swift` | Direct Anthropic Messages API client (raw HTTP + SSE streaming) |
| `ClaudeCodeSession.swift` | Persistent warm Claude Code CLI session manager |
| `ClaudeCodeClient.swift` | One-shot Claude Code CLI fallback and shared CLI helpers |
| `CodexClient.swift` | Headless OpenAI Codex CLI client with image attachment support |
| `CLISetup.swift` | In-app installation, OAuth login launch, and health checks for Claude & Codex CLIs |
| `OpenAIClient.swift` | OpenAI-compatible Chat Completions streaming client (shared by OpenAI & DeepSeek) |
| `PanelController.swift`, `ChatView.swift` | Always-on-top frosted-glass panel excluded from screen sharing |
| `SettingsView.swift`, `Settings.swift`, `DeviceBoundStore.swift` | Tabbed settings UI and device-bound local encrypted key storage |
| `UpdateService.swift`, `UpdatePolicy.swift` | Sparkle 2 EdDSA-verified in-app update integration |

**Cost & Latency Controls:**
- Auto-watch only triggers after on-screen content changes and settles, with a configurable cooldown (default 6s).
- Only the last 2 full screen snapshots are retained in conversation history; extracted text is capped at 12,000 characters and images at 1,568 px on the long edge.
- First-token latency (cold vs. warm) is measured locally in memory with zero extra network calls.

## Privacy & Security

- **Zero proxy servers:** Extracted screen text and images are sent directly from your Mac to the AI provider you select.
- **Local device-bound encryption:** API keys are stored in `~/Library/Application Support/com.arifferarslan.ekranasistani/` in an AES-GCM encrypted file (`0600`, excluded from backups) keyed via HKDF from your Mac's `IOPlatformUUID` — avoiding repetitive macOS Keychain prompts on unsigned/ad-hoc builds while preventing cross-machine copying.
- **Password manager protection:** `ClipboardWatcher` automatically ignores concealed/transient clipboard items (`org.nspasteboard.ConcealedType`, etc.).
- **Clean release builds:** Diagnostic logging (`Log`) and test hooks are compiled out of release builds (`#if DEBUG` only).

To report a security vulnerability privately, please see [SECURITY.md](SECURITY.md).

## Contributing

Bug reports, feature ideas, translations, and pull requests are welcome! See [CONTRIBUTING.md](CONTRIBUTING.md) for development setup and PR guidelines.

## Roadmap

- Voice input inside the panel (macOS Speech framework)
- Exportable session history & notes
- Local model support (Ollama)

## License

Licensed under the [MIT License](LICENSE). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for third-party open-source attribution.
