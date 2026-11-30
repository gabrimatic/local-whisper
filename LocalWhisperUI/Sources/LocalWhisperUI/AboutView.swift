import SwiftUI
import AppKit

// MARK: - About panel

struct AboutView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                hero
                actionRow
                creditsCard
                authorCard
                tutorialCard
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
                    ZStack {
                        Circle()
                            .fill(LinearGradient(
                                colors: [Theme.Brand.accent.opacity(0.28), Theme.Brand.accent.opacity(0.04)],
                                startPoint: .top,
                                endPoint: .bottom
                            ))
                            .frame(width: 116, height: 116)
                        Image(systemName: "waveform.badge.mic")
                            .font(.system(size: 52, weight: .regular))
                            .foregroundStyle(.primary)
                            .symbolRenderingMode(.hierarchical)
                            .modifier(BreatheIfMotionAllowed(reduceMotion: reduceMotion))
                    }
                }
            }
            .accessibilityHidden(true)

            VStack(spacing: Theme.Spacing.xs) {
                Text("Local Whisper")
                    .font(Theme.Typography.title)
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
            .buttonStyle(.bordered)
            .controlSize(.large)

            Button {
                openExternal("https://github.com/gabrimatic/local-whisper/releases")
            } label: {
                Label("Releases", systemImage: "tag")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)

            Button {
                openExternal("https://gabrimatic.info")
            } label: {
                Label("Website", systemImage: "globe")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
    }

    // MARK: - Credits

    private var creditsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel("Built on", icon: "shippingbox.fill")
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
                Divider().padding(.vertical, 2)
                creditCategory(title: "Grammar", entries: [
                    ("Apple Foundation Models", "developer.apple.com", "https://developer.apple.com/documentation/foundationmodels"),
                    ("Ollama",    "ollama.com",   "https://ollama.com"),
                    ("LM Studio", "lmstudio.ai",  "https://lmstudio.ai"),
                ])
            }
        }
        .padding(Theme.Spacing.l + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private func sectionLabel(_ text: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .foregroundStyle(Theme.TextColor.secondary)
                .symbolRenderingMode(.hierarchical)
            Text(text)
                .font(Theme.Typography.captionEmphasized)
                .foregroundStyle(Theme.TextColor.secondary)
                .textCase(.uppercase)
        }
        .padding(.bottom, Theme.Spacing.m)
    }

    private func creditCategory(title: String, entries: [(String, String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(Theme.Typography.captionEmphasized)
                .foregroundStyle(.primary)
            ForEach(entries, id: \.0) { (name, attribution, url) in
                HStack(spacing: Theme.Spacing.s) {
                    Text(name)
                        .font(Theme.Typography.body)
                    Text("·").foregroundStyle(Theme.TextColor.tertiary)
                    Text(attribution)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.TextColor.secondary)
                    Spacer()
                    Button {
                        openExternal(url)
                    } label: {
                        Image(systemName: "arrow.up.forward.app")
                            .foregroundStyle(Theme.TextColor.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(url)
                    .accessibilityLabel("Open \(name) website")
                }
            }
        }
    }

    // MARK: - Author

    private var authorCard: some View {
        HStack(spacing: Theme.Spacing.l - 2) {
            Image(systemName: "person.crop.circle")
                .font(.system(size: 36))
                .foregroundStyle(Theme.TextColor.secondary)
                .symbolRenderingMode(.hierarchical)
            VStack(alignment: .leading, spacing: 2) {
                Text("Made by Soroush Yousefpour")
                    .font(Theme.Typography.bodyEmphasized)
                Text("PolyForm Noncommercial 1.0.0. Sole author. No telemetry.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
            }
            Spacer()
            Button("gabrimatic.info") {
                openExternal("https://gabrimatic.info")
            }
            .buttonStyle(.link)
        }
        .padding(Theme.Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    // MARK: - Tutorial

    private var tutorialCard: some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: "play.circle.fill")
                .font(.title2)
                .foregroundStyle(Theme.Brand.accent)
                .symbolRenderingMode(.hierarchical)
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
            .buttonStyle(.bordered)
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

private struct BreatheIfMotionAllowed: ViewModifier {
    let reduceMotion: Bool
    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.symbolEffect(.breathe)
        }
    }
}
