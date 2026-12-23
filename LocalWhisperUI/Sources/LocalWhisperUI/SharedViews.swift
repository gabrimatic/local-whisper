// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import SwiftUI

// MARK: - Shared UI components

// Deferred text field: binds locally, sends config update only on Return, focus
// loss, or when the field goes away (panel switch, window close). When
// `initialValue` changes from the outside (e.g. a config_snapshot arrives) and
// the field isn't focused, the local buffer syncs so it never shows stale data.
struct DeferredTextField: View {
    /// Accessible name. Falls back to the enclosing SettingRow title.
    let label: String
    /// Grey hint inside the empty field. Defaults to the label.
    let placeholder: String
    let initialValue: String
    /// Returns false to refuse a value; the field then shows the saved one again.
    let shouldAccept: ((String) -> Bool)?
    let onCommit: (String) -> Void

    @Environment(\.settingRowTitle) private var rowTitle
    @State private var localValue: String
    @FocusState private var isFocused: Bool

    init(
        label: String,
        placeholder: String = "",
        initialValue: String,
        shouldAccept: ((String) -> Bool)? = nil,
        onCommit: @escaping (String) -> Void
    ) {
        self.label = label
        self.placeholder = placeholder
        self.initialValue = initialValue
        self.shouldAccept = shouldAccept
        self.onCommit = onCommit
        _localValue = State(initialValue: initialValue)
    }

    var body: some View {
        TextField(
            accessibleName,
            text: $localValue,
            prompt: Text(placeholder.isEmpty ? label : placeholder).foregroundStyle(Theme.TextColor.tertiary)
        )
        .labelsHidden()
        .focused($isFocused)
        .onSubmit { commit() }
        .onChange(of: isFocused) { _, focused in
            if !focused { commit() }
        }
        .onChange(of: initialValue) { _, newValue in
            if !isFocused { localValue = newValue }
        }
        .onDisappear { commit() }
        .accessibilityLabel(accessibleName)
    }

    private var accessibleName: String {
        rowTitle ?? label
    }

    // Only real changes commit. Click-in/click-out used to fire a no-op
    // config write, which for engine model fields made the service unload
    // and reload the whole engine. (No lastSent-style de-dup here: the
    // service skips unchanged writes itself, and a de-dup that never reset
    // silently swallowed legitimate re-commits after a server-side revert.)
    private func commit() {
        guard localValue != initialValue else { return }
        if let shouldAccept, !shouldAccept(localValue) {
            localValue = initialValue
            return
        }
        onCommit(localValue)
    }
}

struct DeferredIntTextField: View {
    let label: String
    let placeholder: String
    let initialValue: Int
    /// When set, typed values clamp into this range and the FIELD shows the
    /// clamped value, otherwise the display could keep a number that was
    /// never saved.
    let clamp: ClosedRange<Int>?
    let onCommit: (Int) -> Void

    @Environment(\.settingRowTitle) private var rowTitle
    @State private var localValue: String
    @FocusState private var isFocused: Bool

    init(label: String, placeholder: String = "", initialValue: Int, clamp: ClosedRange<Int>? = nil, onCommit: @escaping (Int) -> Void) {
        self.label = label
        self.placeholder = placeholder
        self.initialValue = initialValue
        self.clamp = clamp
        self.onCommit = onCommit
        _localValue = State(initialValue: initialValue == 0 ? "" : "\(initialValue)")
    }

    var body: some View {
        TextField(
            rowTitle ?? label,
            text: $localValue,
            prompt: Text(placeholder.isEmpty ? label : placeholder).foregroundStyle(Theme.TextColor.tertiary)
        )
        .labelsHidden()
        .focused($isFocused)
        .onSubmit { commit() }
        .onChange(of: isFocused) { _, focused in
            if !focused { commit() }
        }
        .onChange(of: initialValue) { _, newValue in
            if !isFocused { localValue = newValue == 0 ? "" : "\(newValue)" }
        }
        .onDisappear { commit() }
        .accessibilityLabel(rowTitle ?? label)
    }

    private func commit() {
        if let v = Int(localValue) {
            let applied = clamp.map { min(max(v, $0.lowerBound), $0.upperBound) } ?? v
            if applied != v {
                localValue = "\(applied)"
            }
            if applied != initialValue {
                onCommit(applied)
            }
            return
        }
        // Empty or unparseable: snap back. Never overwrite a real value
        // with 0 just because the user deleted text mid-edit.
        localValue = initialValue == 0 ? "" : "\(initialValue)"
    }
}

// TextEditor variant for multi-line deferred input (e.g. WhisperKit custom prompt).
struct DeferredTextEditor: View {
    let label: String
    let initialValue: String
    let onCommit: (String) -> Void

    @State private var localValue: String
    @FocusState private var isFocused: Bool

    init(label: String, initialValue: String, onCommit: @escaping (String) -> Void) {
        self.label = label
        self.initialValue = initialValue
        self.onCommit = onCommit
        _localValue = State(initialValue: initialValue)
    }

    var body: some View {
        TextEditor(text: $localValue)
            .focused($isFocused)
            .onChange(of: isFocused) { _, focused in
                if !focused { commit() }
            }
            .onChange(of: initialValue) { _, newValue in
                if !isFocused { localValue = newValue }
            }
            .onDisappear { commit() }
            .accessibilityLabel(label)
    }

    private func commit() {
        if localValue != initialValue { onCommit(localValue) }
    }
}

// MARK: - Commit-on-release slider
//
// A plain Slider bound straight to a config Binding fires an IPC write and
// a full config.toml rewrite on EVERY drag tick (dozens per second). This
// wrapper keeps drags local and commits once, on release. Keyboard and
// VoiceOver adjustments never start a drag, so they commit after a short
// pause instead.
struct CommitSlider<Label: View>: View {
    let range: ClosedRange<Double>
    let step: Double
    let value: Double
    let onCommit: (Double) -> Void
    /// The value under the thumb, and whether it is being dragged.
    let onPreview: (Double, Bool) -> Void
    @ViewBuilder let label: (Double) -> Label

    @Environment(\.settingRowTitle) private var rowTitle
    @State private var localValue: Double
    @State private var dragging = false
    @State private var pendingCommit: Task<Void, Never>?

    init(
        value: Double,
        in range: ClosedRange<Double>,
        step: Double,
        onCommit: @escaping (Double) -> Void,
        onPreview: @escaping (Double, Bool) -> Void = { _, _ in },
        @ViewBuilder label: @escaping (Double) -> Label
    ) {
        self.onPreview = onPreview
        self.range = range
        self.step = step
        self.value = value
        self.onCommit = onCommit
        self.label = label
        _localValue = State(initialValue: value)
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            // The thumb follows the pointer; values snap to the step on
            // display and on commit.
            InkSlider(value: $localValue, range: range, step: step, title: rowTitle ?? "Value") { editing in
                dragging = editing
                onPreview(snapped(localValue), editing)
                if !editing {
                    pendingCommit?.cancel()
                    commit()
                }
            }
            // Fixed track width: sliders next to short labels otherwise
            // stretch across the whole card and every row looks different.
            .frame(width: 210)
            label(snapped(localValue))
                .accessibilityHidden(true)
        }
        .onChange(of: value) { _, newValue in
            if !dragging { localValue = newValue }
        }
        .onChange(of: localValue) { _, _ in
            onPreview(snapped(localValue), dragging)
            guard !dragging else { return }
            pendingCommit?.cancel()
            pendingCommit = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled, !dragging else { return }
                commit()
            }
        }
        .onDisappear {
            pendingCommit?.cancel()
            commit()
        }
    }

    private func snapped(_ raw: Double) -> Double {
        guard step > 0 else { return raw }
        let steps = ((raw - range.lowerBound) / step).rounded()
        // Round away binary noise so 0.1 + 0.2 shows as 0.3.
        let value = ((range.lowerBound + steps * step) * 1_000_000).rounded() / 1_000_000
        return min(max(value, range.lowerBound), range.upperBound)
    }

    private func commit() {
        let final = snapped(localValue)
        localValue = final
        guard final != value else { return }
        onCommit(final)
    }
}

// MARK: - Stepper with a monospaced value readout

struct StepperRowControl: View {
    let value: Int
    let range: ClosedRange<Int>
    let step: Int
    let display: String
    var displayWidth: CGFloat = 70
    let onChange: @MainActor @Sendable (Int) -> Void

    @Environment(\.settingRowTitle) private var rowTitle

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Text(display)
                .monoStat(width: displayWidth)
                .accessibilityHidden(true)
            InkStepper(
                title: rowTitle ?? "Value",
                display: display,
                value: value,
                range: range,
                step: step,
                onChange: onChange
            )
        }
    }
}

// MARK: - Inline notice rows (used by panels for warnings / info)

struct InlineNotice: View {
    enum Kind { case info, warning, error, success }
    let kind: Kind
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.s) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint)
                .padding(.top, 1)
                .accessibilityHidden(true)
            Text(text)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.TextColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, Theme.Spacing.s)
        .padding(.leading, Theme.Spacing.m + 2)
        .padding(.trailing, Theme.Spacing.m)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
        // The voice cursor, standing beside something worth reading.
        .overlay(alignment: .leading) {
            Capsule(style: .circular).fill(tint).frame(width: 3).padding(.vertical, 7).padding(.leading, 4)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityPrefix + text)
    }

    private var accessibilityPrefix: String {
        switch kind {
        case .info:    return ""
        case .warning: return "Warning: "
        case .error:   return "Error: "
        case .success: return ""
        }
    }

    private var icon: String {
        switch kind {
        case .info:    return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error:   return "xmark.octagon.fill"
        case .success: return "checkmark.seal.fill"
        }
    }

    private var tint: Color {
        switch kind {
        case .info:    return Theme.Tone.info.color
        case .warning: return Theme.Tone.warning.color
        case .error:   return Theme.Tone.danger.color
        case .success: return Theme.Tone.success.color
        }
    }
}

// MARK: - Status pill (used in panel headers / activity / connection state)

struct StatusPill: View {
    let text: String
    let tone: Theme.Tone

    var body: some View {
        HStack(spacing: 5) {
            Capsule(style: .circular)
                .fill(tone.color)
                .frame(width: 2.5, height: 9)
                .accessibilityHidden(true)
            Text(text)
                .font(Theme.Typography.captionEmphasized)
                .lineLimit(1)
        }
        .padding(.horizontal, Theme.Spacing.s)
        .padding(.vertical, 3)
        .background(background, in: Capsule(style: .circular))
        .foregroundStyle(tone.text)
        .accessibilityElement(children: .combine)
    }

    private var background: Color {
        switch tone {
        case .neutral, .warning: return Theme.Surface.well
        case .danger: return tone.color.opacity(0.14)
        case .success, .info, .accent: return Theme.Surface.on
        }
    }
}

// MARK: - Trailing monospaced stat formatting

extension Text {
    /// Right-aligned monospaced numeric value, fixed width so sliders / steppers don't reflow.
    func monoStat(width: CGFloat) -> some View {
        self
            .font(Theme.Typography.mono)
            .foregroundStyle(Theme.TextColor.secondary)
            .frame(minWidth: width, alignment: .trailing)
            .monospacedDigit()
    }
}

// MARK: - Download progress bar (inline, shown under sections that download)

struct DownloadProgressBar: View {
    let progress: DownloadProgress
    /// Shown in the accessibility label, e.g. "Qwen3-ASR".
    var subject: String = "Model"
    /// Apple SpeechTranscriber reports a 0 to 1000 scale, not bytes.
    var showsBytes: Bool = true
    /// Off where the surface draws the line itself.
    var showsLine: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: Theme.Spacing.s) {
                Text(phaseLabel)
                    .font(Theme.Typography.captionEmphasized)
                    .foregroundStyle(tone.text)
                Spacer(minLength: Theme.Spacing.s)
                // In the narrow menu panel "1.61 GB of 4.08 GB · 39%" does
                // not fit beside the phase; shrink it a little instead of
                // cutting off the percent.
                Text(byteLabel)
                    .font(Theme.Typography.mono)
                    .foregroundStyle(Theme.TextColor.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .layoutPriority(1)
            }

            if progress.isActive, showsLine {
                Group {
                    if isIndeterminate {
                        ProgressView()
                    } else {
                        ProgressView(value: clampedValue, total: 1.0)
                    }
                }
                .progressViewStyle(.inkLine)
                .accessibilityLabel("\(subject) \(phaseLabel.lowercased())")
                .accessibilityValue(isIndeterminate ? "" : "\(Int(clampedValue * 100)) percent")
            }

            if let timing = timingLabel {
                Text(timing)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
                    .monospacedDigit()
            }

            if let error = progress.error, !error.isEmpty, progress.isFailed {
                Text(error)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.Tone.danger.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(.top, 2)
    }

    private var clampedValue: Double {
        min(max(progress.percent, 0.0), 1.0)
    }

    private var isIndeterminate: Bool { progress.knownFraction == nil }

    private var tone: Theme.Tone {
        switch progress.phase {
        case "error":    return .danger
        case "ready":    return .success
        case "canceled": return .warning
        default:         return .info
        }
    }

    private var phaseLabel: String {
        switch progress.phase {
        case "preparing":   return "Preparing download…"
        case "downloading": return "Downloading…"
        case "verifying":   return "Checking the files…"
        case "warming":     return "Loading the model…"
        case "ready":       return "Ready"
        case "canceled":    return "Download canceled"
        case "error":       return progress.failedWhileLoading ? "Could not load the model" : "Download failed"
        default:            return progress.phase.capitalized
        }
    }

    private var byteLabel: String {
        guard progress.phase == "downloading" || progress.phase == "preparing" || progress.phase == "verifying" else {
            return ""
        }
        if !showsBytes {
            return progress.phase == "downloading" ? "\(Int(clampedValue * 100))%" : ""
        }
        if progress.total > 0 {
            let percent = progress.phase == "downloading" ? " · \(Int(clampedValue * 100))%" : ""
            return "\(Format.bytes(progress.bytes)) of \(Format.bytes(progress.total))\(percent)"
        }
        if progress.bytes > 0 {
            return Format.bytes(progress.bytes)
        }
        return ""
    }

    private var timingLabel: String? {
        guard progress.phase == "downloading", showsBytes else { return nil }
        var parts: [String] = []
        if let speed = progress.speedBps, speed > 0 { parts.append(Format.speed(speed)) }
        if let eta = progress.etaSeconds, eta > 0 { parts.append(Format.timeLeft(eta)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

extension DownloadProgress {
    /// How much is done, or nil while that is not known.
    var knownFraction: Double? {
        guard phase == "downloading", total > 0 || percent > 0 else { return nil }
        return min(max(percent, 0), 1)
    }
}

// MARK: - Failure row (reason, retry, dismiss)

struct FailureNotice: View {
    let title: String
    let reason: String
    var retryLabel: String? = "Try again"
    var retryDisabled = false
    var onRetry: (() -> Void)?
    /// Nil for live problems the user cannot dismiss, only fix.
    let onDismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.s) {
            Image(systemName: "xmark.octagon.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.Tone.danger.color)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.Typography.captionEmphasized)
                    .foregroundStyle(Theme.Tone.danger.color)
                Text(reason)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Theme.Spacing.s)
            if let retryLabel, let onRetry {
                Button(retryLabel, action: onRetry)
                    .buttonStyle(.ink)
                    .controlSize(.small)
                    .disabled(retryDisabled)
            }
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                }
                .buttonStyle(.inkQuiet)
                .controlSize(.small)
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
            }
        }
        .padding(.vertical, Theme.Spacing.s + 2)
        .padding(.leading, Theme.Spacing.m + 2)
        .padding(.trailing, Theme.Spacing.s + 2)
        .background(Theme.Tone.danger.color.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
        .overlay(alignment: .leading) {
            Capsule(style: .circular).fill(Theme.Tone.danger.color).frame(width: 3).padding(.vertical, 7).padding(.leading, 4)
        }
    }
}

// MARK: - Reduce Motion helpers

extension View {
    /// Number roll on value change, skipped under Reduce Motion.
    func numericTransition(_ reduceMotion: Bool) -> some View {
        contentTransition(reduceMotion ? .identity : .numericText())
    }
}

// MARK: - Hover highlight (subtle background change on cursor hover)

struct HoverHighlight: ViewModifier {
    @State private var hovering = false
    var cornerRadius: CGFloat = Theme.Radius.medium

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(hovering ? Theme.Surface.hover : Color.clear)
            )
            .onHover { hovering = $0 }
            .animation(Theme.Motion.hover, value: hovering)
    }
}

extension View {
    func hoverHighlight(cornerRadius: CGFloat = Theme.Radius.medium) -> some View {
        modifier(HoverHighlight(cornerRadius: cornerRadius))
    }
}
