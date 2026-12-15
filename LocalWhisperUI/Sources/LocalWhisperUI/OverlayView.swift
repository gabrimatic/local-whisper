import SwiftUI

// MARK: - Overlay pill view

struct OverlayView: View {
    var appState: AppState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    @State private var rmsHistory: [Double] = Array(repeating: 0, count: WaveformConfig.barCount)
    @State private var lastRMSSampleAt: CFTimeInterval = 0

    private static let pillWidth: CGFloat = 290
    private static let pillHeight: CGFloat = 46
    private static let rmsMinInterval: CFTimeInterval = 1.0 / 30.0

    var body: some View {
        ZStack {
            content
                .transition(.opacity)
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.xs)
        // Grows to three lines for long errors instead of cutting them off.
        .frame(width: Self.pillWidth)
        .frame(minHeight: Self.pillHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            OverlayShadow(colorScheme: colorScheme, reduceTransparency: reduceTransparency)
        )
        .modifier(OverlayBackground(reduceTransparency: reduceTransparency))
        .overlay(
            OverlayShape().strokeBorder(strokeColor, lineWidth: 0.8)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(pillAccessibilityLabel)
        .accessibilityValue(pillAccessibilityValue)
        .animation(reduceMotion ? .none : .easeInOut(duration: 0.16), value: appState.phase)
        .onChange(of: appState.rmsLevel) { _, newValue in
            handleRMSSample(newValue)
        }
        .onChange(of: appState.phase) { _, newPhase in
            switch newPhase {
            case .recording, .idle, .done:
                rmsHistory = Array(repeating: 0, count: WaveformConfig.barCount)
            default:
                break
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch appState.phase {
        case .idle:
            EmptyView()
        case .recording:
            recordingView
        case .processing:
            processingView
        case .done:
            doneView
        case .error:
            errorView
        case .speaking:
            speakingView
        }
    }

    private var strokeColor: Color {
        if reduceTransparency { return Color.primary.opacity(0.18) }
        return colorScheme == .dark
            ? Color.white.opacity(0.18)
            : Color.black.opacity(0.10)
    }

    // MARK: - Recording

    private var recordingView: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            Image(systemName: "record.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.red)
                .symbolRenderingMode(.hierarchical)
                .modifier(VariableColorIfMotionAllowed(reduceMotion: reduceMotion))
                .accessibilityHidden(true)

            Text(formattedDuration)
                .font(Theme.Typography.monoLarge)
                .foregroundStyle(.primary)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .numericTransition(reduceMotion)
                .accessibilityLabel("Recording duration")

            WaveformView(samples: rmsHistory, isReducedMotion: reduceMotion)
                .frame(width: offDeviceHost == nil ? WaveformConfig.totalWidth : WaveformConfig.totalWidth - 20, height: 22)
                .accessibilityHidden(true)

            remoteMarker
        }
    }

    // MARK: - Off-device marker

    /// The active engine sends audio to another machine: a quiet glyph says
    /// so whenever audio is being captured or sent.
    private var offDeviceHost: String? { appState.offDeviceHost }

    @ViewBuilder
    private var remoteMarker: some View {
        if offDeviceHost != nil {
            Image(systemName: "arrow.up.forward.circle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.Tone.warning.color)
                .accessibilityHidden(true)
        }
    }

    // MARK: - Processing

    private var processingView: some View {
        HStack(spacing: Theme.Spacing.s) {
            ProgressView()
                .controlSize(.small)
            Text(processingLabel)
                .font(Theme.Typography.bodyEmphasized)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            remoteMarker
        }
    }

    private var processingLabel: String {
        let s = appState.statusText.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "Transcribing…" : s
    }

    // MARK: - Done

    private var doneView: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.s) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.green)
                .symbolRenderingMode(.hierarchical)
                .modifier(BounceIfMotionAllowed(value: appState.phase, reduceMotion: reduceMotion))
                .accessibilityHidden(true)

            Text(doneLabel)
                .font(Theme.Typography.bodyEmphasized)
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }

    private var doneLabel: String {
        let s = appState.doneStatusText.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "Copied!" : s
    }

    // MARK: - Error

    private var errorView: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.s) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.orange)
                .symbolRenderingMode(.hierarchical)
                .modifier(BounceIfMotionAllowed(value: appState.phase, reduceMotion: reduceMotion))
                .accessibilityHidden(true)

            Text(errorLabel)
                .font(Theme.Typography.bodyEmphasized)
                .foregroundStyle(.primary)
                // Three lines: the microphone errors end with the fix
                // ("Check System Settings > Sound > Input..."), which two
                // lines cut off.
                .lineLimit(3)
                .minimumScaleFactor(0.85)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var errorLabel: String {
        let s = appState.statusText.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "Something went wrong." : s
    }

    // MARK: - Speaking

    private var speakingView: some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
                .symbolRenderingMode(.hierarchical)
                .modifier(VariableColorIfMotionAllowed(reduceMotion: reduceMotion))
                .accessibilityHidden(true)
            Text(speakingLabel)
                .font(Theme.Typography.bodyEmphasized)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private var speakingLabel: String {
        let s = appState.statusText.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "Speaking…" : s
    }

    // MARK: - RMS history handling

    private func handleRMSSample(_ rms: Double) {
        guard appState.phase == .recording else { return }
        let now = CACurrentMediaTime()
        if now - lastRMSSampleAt < Self.rmsMinInterval { return }
        lastRMSSampleAt = now
        let normalized = normalize(rms)
        var next = rmsHistory
        next.append(normalized)
        if next.count > WaveformConfig.barCount {
            next.removeFirst(next.count - WaveformConfig.barCount)
        }
        if reduceMotion {
            rmsHistory = next
        } else {
            withAnimation(.smooth(duration: 0.18)) {
                rmsHistory = next
            }
        }
    }

    private func normalize(_ rms: Double) -> Double {
        guard rms > 0.001 else { return 0 }
        return max(0, min(1, log10(rms / 0.001) / 2.5))
    }

    // MARK: - Helpers

    private var formattedDuration: String {
        let total = Int(appState.durationSeconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    // MARK: - Accessibility

    private var pillAccessibilityLabel: String {
        switch appState.phase {
        case .idle:       return "Local Whisper idle"
        case .recording:
            return offDeviceHost.map { "Recording. Audio will be sent to \($0)" } ?? "Recording"
        case .processing:
            return offDeviceHost.map { "\(processingLabel) Sending audio to \($0)" } ?? processingLabel
        case .done:
            // Shortcut transforms and paste-mode dictation are not "copied
            // to clipboard" — read out what actually happened.
            let done = appState.doneStatusText
            return done.isEmpty ? "Transcription complete, copied to clipboard" : done
        case .error:      return errorLabel
        case .speaking:   return speakingLabel
        }
    }

    private var pillAccessibilityValue: String {
        switch appState.phase {
        case .recording:
            return "\(Int(appState.durationSeconds)) seconds, level \(Int(normalize(appState.rmsLevel) * 100)) percent"
        default:
            return ""
        }
    }
}

// MARK: - Waveform view

private enum WaveformConfig {
    static let barCount: Int = 28
    static let barWidth: CGFloat = 3
    static let barSpacing: CGFloat = 2
    static var totalWidth: CGFloat {
        CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * barSpacing
    }
}

private struct WaveformView: View {
    let samples: [Double]
    let isReducedMotion: Bool

    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .center, spacing: WaveformConfig.barSpacing) {
                ForEach(Array(samples.enumerated()), id: \.offset) { index, value in
                    Capsule()
                        .fill(barColor(for: value, position: index))
                        .frame(
                            width: WaveformConfig.barWidth,
                            height: max(2, geo.size.height * CGFloat(value))
                        )
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
        }
        .accessibilityHidden(true)
    }

    private func barColor(for value: Double, position: Int) -> Color {
        // Brand mint, brightening toward the newest bars; warning tint only
        // when the level approaches clipping.
        let recencyBoost = Double(position) / Double(max(1, samples.count - 1))
        let baseOpacity = 0.45 + recencyBoost * 0.55
        if value < 0.2 { return .secondary.opacity(baseOpacity * 0.7) }
        if value < 0.8 { return Theme.Brand.accent.opacity(baseOpacity) }
        return Theme.Tone.warning.color.opacity(baseOpacity)
    }
}

// MARK: - Accessibility-aware effect modifiers

private struct VariableColorIfMotionAllowed: ViewModifier {
    let reduceMotion: Bool
    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.symbolEffect(.variableColor.iterative.reversing)
        }
    }
}

private struct BounceIfMotionAllowed<V: Equatable>: ViewModifier {
    let value: V
    let reduceMotion: Bool
    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.symbolEffect(.bounce, value: value)
        }
    }
}

/// A capsule at one line, a rounded rectangle when an error needs two.
private struct OverlayShape: InsettableShape {
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        return RoundedRectangle(cornerRadius: min(23, r.height / 2), style: .continuous).path(in: r)
    }

    func inset(by amount: CGFloat) -> OverlayShape {
        OverlayShape(inset: inset + amount)
    }
}

private struct OverlayBackground: ViewModifier {
    let reduceTransparency: Bool
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(.ultraThickMaterial, in: OverlayShape())
        } else {
            content.glassEffect(.regular.interactive(false), in: OverlayShape())
        }
    }
}

private struct OverlayShadow: View {
    let colorScheme: ColorScheme
    let reduceTransparency: Bool

    var body: some View {
        if reduceTransparency {
            Color.clear
        } else {
            OverlayShape()
                .fill(Color.black.opacity(colorScheme == .dark ? 0.28 : 0.08))
                .blur(radius: colorScheme == .dark ? 14 : 10)
                .offset(y: colorScheme == .dark ? 4 : 3)
                .allowsHitTesting(false)
        }
    }
}
