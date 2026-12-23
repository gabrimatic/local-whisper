// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import SwiftUI

// MARK: - Pill presence
//
// The window controller opens and closes the pill; the view plays it. The
// panel stays on screen until the closing animation has finished.

@MainActor
@Observable
final class PillPresence {
    /// The pill's content exists. Off while the panel is hidden, so a hidden
    /// pill costs nothing.
    var isMounted = false
    var isOpen = false
}

// MARK: - Overlay pill view

struct OverlayView: View {
    var appState: AppState
    var presence: PillPresence

    var body: some View {
        ZStack {
            if presence.isMounted {
                Pill(appState: appState, presence: presence)
            }
        }
        .themedRoot()
        // The pill floats over other apps, so it is always the ink one.
        .environment(\.colorScheme, .dark)
    }
}

/// Opens out of the voice cursor, is as wide as what it says, and folds back
/// into the cursor when the work is done.
private struct Pill: View {
    var appState: AppState
    var presence: PillPresence

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// What the pill draws. Follows the app's phase one step behind on
    /// opening, so the first frame is the lone cursor.
    @State private var shown: VoicePhase = .idle
    @State private var nudges = 0

    private static let height: CGFloat = 48
    private static let inset: CGFloat = 16
    private static let maxLabelWidth: CGFloat = 264

    var body: some View {
        HStack(spacing: 12) {
            VoiceView(phase: shown, rms: appState.rmsLevel, opensFromCursor: true)
                .frame(width: VoiceMetrics.pill.extent(in: shown), alignment: .leading)
            if shown != .idle {
                label
                    .transition(.asymmetric(
                        insertion: .opacity.animation(.easeOut(duration: 0.22).delay(reduceMotion ? 0 : 0.1)),
                        removal: .opacity.animation(.easeOut(duration: 0.12))
                    ))
            }
        }
        .padding(.leading, Self.inset)
        .padding(.trailing, shown == .idle ? Self.inset : 18)
        // Grows to three lines for long errors instead of cutting them off.
        .padding(.vertical, 6)
        .frame(minHeight: Self.height)
        .fixedSize()
        .background(PillGround(reduceTransparency: reduceTransparency))
        .overlay(
            PillShape().strokeBorder(Color(nsColor: Palette.ice).opacity(edge), lineWidth: 1)
        )
        .clipShape(PillShape())
        .background(
            PillShape().fill(.black.opacity(0.42)).blur(radius: 15).offset(y: 8).padding(2)
        )
        .modifier(ErrorNudge(count: nudges, isOn: !reduceMotion))
        .scaleEffect(presence.isOpen || reduceMotion ? 1 : 0.55)
        .opacity(presence.isOpen ? 1 : 0)
        .animation(presenceAnimation, value: presence.isOpen)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(pillAccessibilityLabel)
        .accessibilityValue(pillAccessibilityValue)
        .onAppear { follow(appState.phase) }
        .onChange(of: appState.phase) { _, phase in follow(phase) }
    }

    private var presenceAnimation: Animation {
        if reduceMotion { return .easeOut(duration: 0.18) }
        return presence.isOpen
            ? .interpolatingSpring(stiffness: 300, damping: 27)
            // Folds back to the cursor first, then leaves.
            : .easeIn(duration: 0.18).delay(OverlayTiming.foldTime)
    }

    private func follow(_ phase: AppPhase) {
        let next = VoicePhase(phase)
        if next == .failed, shown != .failed { nudges += 1 }
        withAnimation(reduceMotion ? Theme.Motion.calm : .interpolatingSpring(stiffness: 260, damping: 25)) {
            shown = next
        }
    }

    /// The edge brightens with the voice.
    private var edge: Double {
        shown == .recording ? 0.22 + LevelTrail.normalize(appState.rmsLevel) * 0.5 : 0.25
    }

    // MARK: - Label

    private var label: some View {
        HStack(spacing: 10) {
            LimitedWidth(maxWidth: Self.maxLabelWidth) {
                Text(text)
                    .font(Theme.Typography.headline)
                    .monospacedDigit()
                    // Three lines for errors: the microphone ones end with
                    // the fix ("Check System Settings > Sound > Input...").
                    .lineLimit(shown == .failed ? 3 : 1)
                    .truncationMode(.tail)
                    .numericTransition(reduceMotion || shown != .recording)
                    .animation(shown == .recording ? .easeOut(duration: 0.2) : nil, value: text)
            }
            // A new state brings its own words; the timer keeps counting.
            .id(shown == .recording ? "timer" : text)
            if appState.offDeviceHost != nil, shown == .recording || shown == .transcribing {
                // The active engine sends audio to another machine: a quiet
                // glyph says so whenever audio is captured or sent.
                Image(systemName: "arrow.up.forward.circle")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.TextColor.secondary)
                    .accessibilityHidden(true)
            }
        }
    }

    private var text: String {
        switch appState.phase {
        case .idle:       return ""
        case .recording:  return formattedDuration
        case .processing: return processingLabel
        case .done:       return doneLabel
        case .error:      return errorLabel
        case .speaking:   return speakingLabel
        }
    }

    private var offDeviceHost: String? { appState.offDeviceHost }

    private var processingLabel: String { status(or: "Transcribing…") }
    private var errorLabel: String { status(or: "Something went wrong.") }
    private var speakingLabel: String { status(or: "Speaking…") }

    private var doneLabel: String {
        let s = appState.doneStatusText.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "Copied!" : s
    }

    private func status(or fallback: String) -> String {
        let s = appState.statusText.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? fallback : s
    }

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
            return "\(Int(appState.durationSeconds)) seconds, level \(Int(LevelTrail.normalize(appState.rmsLevel) * 100)) percent"
        default:
            return ""
        }
    }
}

extension VoicePhase {
    init(_ phase: AppPhase) {
        switch phase {
        case .idle:       self = .idle
        case .recording:  self = .recording
        case .processing: self = .transcribing
        case .done:       self = .done
        case .error:      self = .failed
        case .speaking:   self = .speaking
        }
    }
}

enum OverlayTiming {
    /// How long the pill folds before it leaves.
    static let foldTime = 0.2
    /// From the close request until the panel can go.
    static let closeTime = 0.42
}

// MARK: - Pieces

/// One sideways shake that dies out quickly.
private struct ErrorNudge: ViewModifier {
    let count: Int
    let isOn: Bool

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat.zero, trigger: isOn ? count : 0) { view, x in
            view.offset(x: x)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(6, duration: 0.05)
                CubicKeyframe(-4, duration: 0.09)
                CubicKeyframe(2, duration: 0.09)
                CubicKeyframe(0, duration: 0.10)
            }
        }
    }
}

/// Its content's own width up to a limit, then wraps.
private struct LimitedWidth: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let ideal = content.sizeThatFits(.unspecified)
        return ideal.width <= maxWidth ? ideal : content.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// A capsule at one line, a rounded rectangle when an error needs more.
private struct PillShape: InsettableShape {
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        // Continuous corners this round leave a kink where the ends meet.
        return RoundedRectangle(cornerRadius: min(24, r.height / 2), style: .circular).path(in: r)
    }

    func inset(by amount: CGFloat) -> PillShape {
        PillShape(inset: inset + amount)
    }
}

/// The pill as the opacity setting leaves it, over lines of text. The voice
/// moves while the slider does.
struct PillPreview: View {
    let opacity: Double
    let isLive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private static let lines: [[CGFloat]] = [[64, 118, 42, 96, 70, 130], [104, 52, 138, 60, 88, 78], [46, 126, 80, 110, 58, 100]]

    var body: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 15) {
                ForEach(Array(Self.lines.enumerated()), id: \.offset) { _, words in
                    HStack(spacing: 8) {
                        ForEach(Array(words.enumerated()), id: \.offset) { _, width in
                            Capsule(style: .circular).fill(Theme.TextColor.secondary.opacity(0.42)).frame(width: width, height: 7)
                        }
                    }
                }
            }
            .fixedSize()
            HStack(spacing: 12) {
                VoiceView(phase: .recording, samples: true)
                    .environment(\.arrivesInstantly, !isLive)
                    .frame(width: VoiceMetrics.pill.extent(in: .recording), alignment: .leading)
                Text("0:04")
                    .font(Theme.Typography.headline)
                    .monospacedDigit()
            }
            .padding(.leading, 16)
            .padding(.trailing, 18)
            .frame(height: 48)
            // The pill is dark in both appearances, here as on the desktop.
            .environment(\.colorScheme, .dark)
            .foregroundStyle(Color(nsColor: Palette.ice))
            .background(PillGround(reduceTransparency: reduceTransparency))
            .overlay(PillShape().strokeBorder(Color(nsColor: Palette.ice).opacity(0.25), lineWidth: 1))
            .opacity(opacity)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 104)
        .clipped()
        .accessibilityHidden(true)
    }
}

private struct PillGround: View {
    let reduceTransparency: Bool

    var body: some View {
        if reduceTransparency {
            PillShape().fill(Color(nsColor: Palette.ink))
        } else {
            PillShape()
                .fill(Color(nsColor: Palette.ink).opacity(0.80))
                .glassEffect(.regular, in: PillShape())
        }
    }
}
