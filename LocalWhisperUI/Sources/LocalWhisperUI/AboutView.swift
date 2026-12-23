// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import SwiftUI
import AppKit

// MARK: - About panel

struct AboutView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openWindow) private var openWindow

    static let bundledIcon: NSImage? = {
        guard let path = Bundle.main.path(forResource: "AppIcon", ofType: "icns") else { return nil }
        return NSImage(contentsOfFile: path)
    }()

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    private var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.xl) {
                hero.arrives(0, every: 0.06)
                actionRow.arrives(1, every: 0.06)
                creditsCard.arrives(2, every: 0.06)
                authorCard.arrives(3, every: 0.06)
                tutorialCard.arrives(4, every: 0.06)
            }
            .padding(.horizontal, Theme.Spacing.xxxl)
            .padding(.vertical, Theme.Spacing.xxxl)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Hero

    private var hero: some View {
        VStack(spacing: Theme.Spacing.m) {
            Group {
                // The real app icon, loaded straight from the bundle (immune
                // to LaunchServices cache misses); brand glyph as fallback
                // for bare-binary dev runs.
                if let icon = Self.bundledIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 108, height: 108)
                        .shadow(color: .black.opacity(0.30), radius: 16, y: 7)
                } else {
                    VoiceMark(height: 64)
                        .frame(width: 108, height: 108)
                }
            }
            .accessibilityHidden(true)

            VStack(spacing: Theme.Spacing.xs) {
                Text("Local Whisper")
                    .font(Theme.Typography.plex(26, .light, .largeTitle))
                Text(versionLine)
                    .font(Theme.Typography.mono)
                    .foregroundStyle(Theme.TextColor.secondary)
                    .textSelection(.enabled)
            }

            Text("Voice transcription for macOS that runs on this Mac by default.\nA remote server is used only if you set one up and choose it. No telemetry.")
                .font(Theme.Typography.body)
                .foregroundStyle(Theme.TextColor.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .padding(.horizontal, Theme.Spacing.l)
        }
    }

    private var versionLine: String {
        // A bare development binary has no Info.plist and no version.
        if version.isEmpty { return "Development build" }
        if build.isEmpty || build == version {
            return "Version \(version)"
        }
        return "Version \(version) (\(build))"
    }

    // MARK: - Action row

    private var actionRow: some View {
        HStack(spacing: Theme.Spacing.m) {
            Button {
                openExternal("https://github.com/gabrimatic/local-whisper")
            } label: {
                Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
            }
            .buttonStyle(.ink)
            .controlSize(.large)

            Button {
                openExternal("https://github.com/gabrimatic/local-whisper/releases")
            } label: {
                Label("Releases", systemImage: "tag")
            }
            .buttonStyle(.ink)
            .controlSize(.large)

            Button {
                openExternal("https://gabrimatic.info")
            } label: {
                Label("Website", systemImage: "globe")
            }
            .buttonStyle(.ink)
            .controlSize(.large)
        }
    }

    // MARK: - Credits

    private var creditsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Built on")
                .font(Theme.Typography.headline)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, Theme.Spacing.m)
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                creditCategory(title: "Speech", entries: [
                    ("Parakeet-TDT",     "NVIDIA NeMo",  "https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3"),
                    ("parakeet-mlx",     "senstella",    "https://github.com/senstella/parakeet-mlx"),
                    ("mlx-audio",        "Blaizzy",      "https://github.com/Blaizzy/mlx-audio"),
                    ("Fluid Speech Pro", "FluidVoice",   "https://huggingface.co/FluidVoice-Labs/fluid-speech-pro-mlx"),
                    ("Whisper",          "OpenAI",       "https://github.com/openai/whisper"),
                    ("Nemotron",         "NVIDIA",       "https://huggingface.co/nvidia"),
                    ("Qwen3-ASR",        "Alibaba Qwen", "https://github.com/QwenLM/Qwen3-ASR"),
                    ("WhisperKit",       "argmaxinc",    "https://github.com/argmaxinc/WhisperKit"),
                    ("Kokoro-82M",       "hexgrad",      "https://huggingface.co/hexgrad/Kokoro-82M"),
                ])
                // Required by the Fluid Speech Pro licence (CC BY 4.0).
                Text("Fluid Speech Pro by FluidVoice. Built on NVIDIA Parakeet TDT 0.6B v3 and Moondream Parakeet Ultra.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                creditDivider
                creditCategory(title: "Grammar", entries: [
                    ("Apple Foundation Models", "developer.apple.com", "https://developer.apple.com/documentation/foundationmodels"),
                    ("Ollama",    "ollama.com",   "https://ollama.com"),
                    ("LM Studio", "lmstudio.ai",  "https://lmstudio.ai"),
                ])
                creditDivider
                creditCategory(title: "Type", entries: [
                    ("IBM Plex Sans", "IBM, SIL Open Font License", "https://github.com/IBM/plex"),
                ])
            }
        }
        .padding(Theme.Spacing.l + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private var creditDivider: some View {
        Rectangle().fill(Theme.Surface.divider).frame(height: 1).padding(.vertical, 2)
    }

    private func creditCategory(title: String, entries: [(String, String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Theme.Typography.captionEmphasized)
                .foregroundStyle(Theme.TextColor.secondary)
            ForEach(entries, id: \.0) { (name, attribution, url) in
                CreditRow(name: name, attribution: attribution) { openExternal(url) }
                    .help(url)
            }
        }
    }

    // MARK: - Author

    private var authorCard: some View {
        HStack(spacing: Theme.Spacing.l - 2) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Made by Soroush Yousefpour")
                    .font(Theme.Typography.bodyEmphasized)
                Text("© 2025-2026, all rights reserved. PolyForm Strict 1.0.0.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
            }
            Spacer()
            Button("gabrimatic.info") {
                openExternal("https://gabrimatic.info")
            }
            .buttonStyle(.inkLink)
        }
        .padding(Theme.Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    // MARK: - Tutorial

    private var tutorialCard: some View {
        HStack(spacing: Theme.Spacing.m) {
            SectionIcon(symbol: "play.fill", isActive: true, diameter: 32, fontSize: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text("Replay tutorial")
                    .font(Theme.Typography.bodyEmphasized)
                Text("Walk through onboarding again at any time.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
            }
            Spacer()
            Button("Replay") {
                openWindow(id: AppWindowID.onboarding)
            }
            .buttonStyle(.ink)
        }
        .padding(Theme.Spacing.l - 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tintedCard(Theme.Brand.accent)
    }

    private func openExternal(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }
}

/// The whole row opens the project; its arrow leans out on hover.
private struct CreditRow: View {
    let name: String
    let attribution: String
    let open: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: Theme.Spacing.s) {
                Text(name)
                    .font(Theme.Typography.body)
                Text(attribution)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(hovering ? Theme.TextColor.primary : Theme.TextColor.tertiary)
                    .offset(x: hovering && !reduceMotion ? 2 : 0, y: hovering && !reduceMotion ? -2 : 0)
            }
            .padding(.horizontal, Theme.Spacing.s)
            .frame(height: 26)
            .background(hovering ? Theme.Surface.hover : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.pressable)
        .padding(.horizontal, -Theme.Spacing.s)
        .onHover { hovering = $0 }
        .animation(Theme.Motion.hover, value: hovering)
        .accessibilityLabel("Open \(name) website")
    }
}
