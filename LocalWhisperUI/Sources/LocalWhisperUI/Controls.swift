// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import SwiftUI

// MARK: - Controls
//
// The buttons, switches, sliders, fields and progress marks every surface
// shares. Each one keeps the system control's behavior for the keyboard and
// VoiceOver and only changes how it is drawn and how it moves.

extension View {
    /// Animates `value` changes. With Reduce Motion on, springs and long
    /// moves become the short plain `calm` ease; nil changes at once.
    func motion<V: Equatable>(_ animation: Animation, value: V, calm: Animation? = Theme.Motion.calm) -> some View {
        modifier(MotionModifier(animation: animation, calm: calm, value: value))
    }
}

private struct MotionModifier<V: Equatable>: ViewModifier {
    let animation: Animation
    let calm: Animation?
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? calm : animation, value: value)
    }
}

// MARK: - Buttons

struct InkButtonStyle: ButtonStyle {
    enum Kind {
        /// The one thing to do here: accent fill.
        case primary
        /// Everything else with a border.
        case standard
        /// No fill until the pointer is over it.
        case quiet
        /// Text with an underline that draws itself in on hover.
        case link
    }

    var kind: Kind = .standard

    func makeBody(configuration: Configuration) -> some View {
        InkButtonBody(kind: kind, configuration: configuration)
    }
}

extension ButtonStyle where Self == InkButtonStyle {
    static var ink: InkButtonStyle { InkButtonStyle() }
    static var inkPrimary: InkButtonStyle { InkButtonStyle(kind: .primary) }
    static var inkQuiet: InkButtonStyle { InkButtonStyle(kind: .quiet) }
    static var inkLink: InkButtonStyle { InkButtonStyle(kind: .link) }
}

private struct InkButtonBody: View {
    let kind: InkButtonStyle.Kind
    let configuration: ButtonStyle.Configuration

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        if kind == .link { link } else { capsule }
    }

    private var isDestructive: Bool { configuration.role == .destructive }

    private var capsule: some View {
        let shape = Capsule(style: .circular)
        return configuration.label
            .font(isCompact ? Theme.Typography.captionEmphasized : Theme.Typography.bodyEmphasized)
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, horizontalPadding)
            .frame(minHeight: height)
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(border, lineWidth: 1))
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { hovering = $0 && isEnabled }
            .animation(Theme.Motion.hover, value: hovering)
            .motion(Theme.Motion.press, value: configuration.isPressed)
    }

    private var link: some View {
        configuration.label
            .font(isCompact ? Theme.Typography.captionEmphasized : Theme.Typography.bodyEmphasized)
            .foregroundStyle(isDestructive ? Theme.Tone.danger.color : Theme.TextColor.primary)
            .overlay(alignment: .bottom) {
                Capsule(style: .circular)
                    .fill(isDestructive ? Theme.Tone.danger.color : Theme.Brand.accent)
                    .frame(height: 1.5)
                    .scaleEffect(x: hovering ? 1 : 0.35, anchor: .leading)
                    .offset(y: 2)
            }
            .contentShape(Rectangle())
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.45)
            .onHover { hovering = $0 && isEnabled }
            .motion(Theme.Motion.spring, value: hovering)
    }

    private var isCompact: Bool { controlSize == .small || controlSize == .mini }

    private var height: CGFloat {
        switch controlSize {
        case .mini: return 20
        case .small: return 24
        case .large, .extraLarge: return 34
        default: return 28
        }
    }

    private var horizontalPadding: CGFloat {
        if kind == .quiet { return isCompact ? 7 : 9 }
        switch controlSize {
        case .mini: return 8
        case .small: return 11
        case .large, .extraLarge: return 20
        default: return 14
        }
    }

    private var foreground: Color {
        switch kind {
        case .primary: return Theme.Brand.onAccent
        case .quiet where !hovering && !isDestructive: return Theme.TextColor.secondary
        default: return isDestructive ? Theme.Tone.danger.color : Theme.TextColor.primary
        }
    }

    private var fill: Color {
        switch kind {
        case .primary:
            return isDestructive ? Theme.Tone.danger.color : Theme.Brand.accent
        case .standard:
            if isDestructive { return Theme.Tone.danger.color.opacity(hovering ? 0.18 : 0.08) }
            return hovering ? Theme.Surface.on : Theme.Surface.well
        case .quiet, .link:
            return hovering ? Theme.Surface.hover : .clear
        }
    }

    private var border: Color {
        switch kind {
        case .primary: return .white.opacity(hovering ? 0.32 : 0.12)
        case .standard:
            if isDestructive { return Theme.Tone.danger.color.opacity(0.4) }
            return hovering ? Theme.Brand.accent.opacity(0.8) : Theme.Surface.controlStroke
        case .quiet, .link: return .clear
        }
    }
}

/// Press feedback for cards and rows that draw their own surface.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.98
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .motion(Theme.Motion.press, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

// MARK: - Switch

/// The knob stretches toward where it is going while pressed, then lands.
struct InkSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            configuration.label
        }
        .buttonStyle(InkSwitchButton(isOn: configuration.isOn))
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

extension ToggleStyle where Self == InkSwitchStyle {
    static var inkSwitch: InkSwitchStyle { InkSwitchStyle() }
}

private struct InkSwitchButton: ButtonStyle {
    let isOn: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var marksState

    func makeBody(configuration: Configuration) -> some View {
        let stretched = configuration.isPressed && isEnabled && !reduceMotion
        Capsule(style: .circular)
            .fill(isOn ? Theme.Brand.accent : Theme.Surface.track)
            .frame(width: 38, height: 22)
            .overlay {
                if marksState {
                    HStack {
                        Capsule(style: .circular).frame(width: 1.5, height: 8).opacity(isOn ? 1 : 0)
                        Spacer()
                        Circle().strokeBorder(lineWidth: 1.5).frame(width: 7, height: 7).opacity(isOn ? 0 : 1)
                    }
                    .padding(.horizontal, 7)
                    .foregroundStyle(isOn ? Theme.Brand.onAccent : Theme.TextColor.primary)
                }
            }
            .overlay(alignment: isOn ? .trailing : .leading) {
                Capsule(style: .circular)
                    .fill(Color(nsColor: isOn ? .white : Palette.paper))
                    .frame(width: stretched ? 22 : 17, height: 17)
                    .shadow(color: .black.opacity(0.22), radius: 1.5, y: 1)
                    .padding(2.5)
            }
            .contentShape(Capsule(style: .circular))
            .opacity(isEnabled ? 1 : 0.45)
            .motion(Theme.Motion.spring, value: isOn)
            .motion(Theme.Motion.press, value: stretched)
    }
}

// MARK: - Slider

/// A thin track with an upright thumb, the same stroke as the voice cursor.
struct InkSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let title: String
    let onEditingChanged: (Bool) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var focused: Bool
    @State private var hovering = false
    @State private var dragging = false

    private static let thumb = CGSize(width: 6, height: 20)

    var body: some View {
        GeometryReader { geo in
            let travel = max(1, geo.size.width - Self.thumb.width)
            let x = travel * fraction
            ZStack(alignment: .leading) {
                Capsule(style: .circular).fill(Theme.Surface.track).frame(height: 4)
                Capsule(style: .circular).fill(Theme.Brand.accent).frame(width: x + Self.thumb.width / 2, height: 4)
                Capsule(style: .circular)
                    .fill(Theme.TextColor.primary)
                    .frame(width: Self.thumb.width, height: Self.thumb.height)
                    .scaleEffect(x: dragging ? 1.35 : 1, y: dragging ? 1.12 : (hovering ? 1.06 : 1))
                    .background {
                        Capsule(style: .circular)
                            .fill(Theme.Brand.accent.opacity(dragging || focused ? 0.45 : (hovering ? 0.25 : 0)))
                            .frame(width: Self.thumb.width + 10, height: Self.thumb.height + 8)
                    }
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !dragging {
                            dragging = true
                            onEditingChanged(true)
                        }
                        let position = min(max((drag.location.x - Self.thumb.width / 2) / travel, 0), 1)
                        value = range.lowerBound + position * (range.upperBound - range.lowerBound)
                    }
                    .onEnded { _ in
                        dragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: 24)
        .opacity(isEnabled ? 1 : 0.45)
        .focusable(interactions: .activate)
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { nudge(-1) }
        .onKeyPress(.rightArrow) { nudge(1) }
        .onHover { hovering = $0 }
        .motion(Theme.Motion.press, value: dragging)
        .animation(Theme.Motion.hover, value: hovering)
        .accessibilityRepresentation {
            Slider(value: $value, in: range, step: step) { Text(title) }
        }
    }

    private var fraction: CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return CGFloat(min(max((value - range.lowerBound) / span, 0), 1))
    }

    private func nudge(_ direction: Double) -> KeyPress.Result {
        guard isEnabled else { return .ignored }
        value = min(max(value + direction * step, range.lowerBound), range.upperBound)
        return .handled
    }
}

// MARK: - Stepper

/// Minus and plus in one capsule. Holding a side keeps counting.
struct InkStepper: View {
    let title: String
    let display: String
    let value: Int
    let range: ClosedRange<Int>
    let step: Int
    let onChange: @MainActor @Sendable (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            half("minus", target: value - step)
            Rectangle().fill(Theme.Surface.controlStroke).frame(width: 1, height: 12)
            half("plus", target: value + step)
        }
        .background(Theme.Surface.well, in: Capsule(style: .circular))
        .overlay(Capsule(style: .circular).strokeBorder(Theme.Surface.controlStroke, lineWidth: 1))
        .accessibilityRepresentation {
            Stepper(title, value: Binding(get: { value }, set: { onChange($0) }), in: range, step: step)
                .accessibilityValue(display)
        }
    }

    private func half(_ symbol: String, target: Int) -> some View {
        let clamped = min(max(target, range.lowerBound), range.upperBound)
        return Button {
            onChange(clamped)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 26, height: 22)
        }
        .buttonStyle(StepperHalfStyle())
        .buttonRepeatBehavior(.enabled)
        .disabled(clamped == value)
    }
}

private struct StepperHalfStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Theme.TextColor.primary.opacity(isEnabled ? 1 : 0.35))
            .background(Capsule(style: .circular).fill(configuration.isPressed
                ? Theme.Surface.selection
                : (hovering && isEnabled ? Theme.Surface.on : .clear)).padding(2))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(Theme.Motion.hover, value: hovering)
    }
}

// MARK: - Fields

private struct InkFieldChrome: ViewModifier {
    @FocusState private var focused: Bool
    @State private var hovering = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
        content
            .textFieldStyle(.plain)
            .font(Theme.Typography.body)
            .focused($focused)
            .padding(.horizontal, 9)
            .frame(minHeight: 27)
            .background(Theme.Surface.well, in: shape)
            .overlay(shape.strokeBorder(
                focused ? Theme.Brand.accent : (hovering ? Theme.TextColor.tertiary : Theme.Surface.controlStroke),
                lineWidth: focused ? 1.5 : 1
            ))
            .background(shape.fill(Theme.Brand.accent.opacity(focused ? 0.28 : 0)).padding(-3))
            .onHover { hovering = $0 }
            .animation(Theme.Motion.hover, value: focused)
            .animation(Theme.Motion.hover, value: hovering)
    }
}

extension View {
    /// Text field drawn as a well whose border lights up with focus.
    func inkField() -> some View { modifier(InkFieldChrome()) }

    /// The same well for a multi-line editor.
    func inkEditor() -> some View { modifier(InkEditorChrome()) }

    /// Pop-up menu drawn as a capsule in the app's type.
    func inkMenuPicker() -> some View { modifier(InkMenuPicker()) }
}

extension Text {
    /// The dimmed example inside an empty field.
    static func fieldHint(_ text: String) -> Text {
        Text(text).foregroundStyle(Theme.TextColor.tertiary)
    }
}

private struct InkEditorChrome: ViewModifier {
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
        content
            .scrollContentBackground(.hidden)
            .focused($focused)
            .padding(6)
            .background(Theme.Surface.well, in: shape)
            .overlay(shape.strokeBorder(focused ? Theme.Brand.accent : Theme.Surface.controlStroke, lineWidth: focused ? 1.5 : 1))
            .animation(Theme.Motion.hover, value: focused)
    }
}

private struct InkMenuPicker: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .pickerStyle(.menu)
            .buttonStyle(.borderless)
            .font(Theme.Typography.body)
            .tint(Theme.TextColor.primary)
            .padding(.leading, 6)
            .padding(.trailing, 2)
            .frame(minHeight: 26)
            .background(hovering && isEnabled ? Theme.Surface.on : Theme.Surface.well, in: Capsule(style: .circular))
            .overlay(Capsule(style: .circular).strokeBorder(
                hovering && isEnabled ? Theme.Brand.accent.opacity(0.8) : Theme.Surface.controlStroke,
                lineWidth: 1
            ))
            .onHover { hovering = $0 }
            .animation(Theme.Motion.hover, value: hovering)
    }
}

// MARK: - Disclosure

struct InkDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        InkDisclosureBody(configuration: configuration)
    }
}

extension DisclosureGroupStyle where Self == InkDisclosureStyle {
    static var ink: InkDisclosureStyle { InkDisclosureStyle() }
}

private struct InkDisclosureBody: View {
    let configuration: DisclosureGroupStyle.Configuration
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? Theme.Motion.calm : Theme.Motion.page) {
                    configuration.isExpanded.toggle()
                }
            } label: {
                HStack(spacing: Theme.Spacing.s) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(hovering ? Theme.TextColor.primary : Theme.TextColor.secondary)
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .offset(x: hovering && !configuration.isExpanded ? 1.5 : 0)
                        .frame(width: 10)
                    configuration.label
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(Theme.Motion.hover, value: hovering)
            .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")

            if configuration.isExpanded {
                configuration.content
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6)))
            }
        }
        .clipped()
    }
}

// MARK: - Progress

/// A line that fills. Without a value, a short stretch of it travels.
struct InkLinearProgressStyle: ProgressViewStyle {
    var height: CGFloat = 3

    func makeBody(configuration: Configuration) -> some View {
        InkLinearProgress(fraction: configuration.fractionCompleted, height: height)
    }
}

extension ProgressViewStyle where Self == InkLinearProgressStyle {
    static var inkLine: InkLinearProgressStyle { InkLinearProgressStyle() }
}

struct InkLinearProgress: View {
    let fraction: Double?
    var height: CGFloat = 3
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule(style: .circular).fill(Theme.Surface.track)
                if let fraction {
                    Capsule(style: .circular)
                        .fill(Theme.Brand.accent)
                        .frame(width: max(height, geo.size.width * min(max(fraction, 0), 1)))
                        .motion(.easeOut(duration: 0.4), value: fraction)
                } else if reduceMotion {
                    // Breathes in place instead of running along the track.
                    TimelineView(.animation(minimumInterval: 1 / 20)) { context in
                        let t = context.date.timeIntervalSinceReferenceDate
                        Capsule(style: .circular).fill(Theme.Brand.accent.opacity(0.6 + 0.35 * sin(t * 2.6)))
                    }
                } else {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                        let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                        let eased = 0.5 - 0.5 * cos(t * .pi)
                        let width = geo.size.width * 0.3
                        Capsule(style: .circular)
                            .fill(Theme.Brand.accent)
                            .frame(width: width)
                            .offset(x: -width + (geo.size.width + width) * eased)
                    }
                }
            }
            .clipShape(Capsule(style: .circular))
        }
        .frame(height: height)
    }
}

/// Waiting: the app's four bars breathing one after another.
struct InkSpinnerStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Theme.Spacing.s) {
            InkSpinner()
            configuration.label
        }
    }
}

extension ProgressViewStyle where Self == InkSpinnerStyle {
    static var inkBars: InkSpinnerStyle { InkSpinnerStyle() }
}

struct InkSpinner: View {
    var color: Color = Theme.Brand.accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { index in
                    let wave = 0.5 + 0.5 * sin(time * 6 - Double(index) * 0.9)
                    Capsule(style: .circular)
                        .fill(color)
                        .frame(width: 2.5, height: reduceMotion ? 10 : 4 + 9 * wave)
                        .opacity(reduceMotion ? 0.35 + 0.65 * wave : 1)
                }
            }
            .frame(width: 18, height: 14)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Arrival

extension EnvironmentValues {
    /// Seconds this part of a panel waits before it slides in.
    @Entry var arrivalDelay: Double = 0
    /// Snapshots draw the finished state at once.
    @Entry var arrivesInstantly = false
}

/// Content that rises into place when its panel opens.
struct Arrival: ViewModifier {
    let index: Int
    var interval = 0.038
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.arrivesInstantly) private var instantly
    @Environment(\.arrivalDelay) private var base
    @State private var arrived = false

    func body(content: Content) -> some View {
        let shown = arrived || instantly
        let delay = min(base + Double(index) * interval, 0.42) * (reduceMotion ? 0.6 : 1)
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 10)
            .environment(\.arrivalDelay, delay)
            .onAppear {
                guard !arrived else { return }
                let entrance = reduceMotion ? Theme.Motion.calm : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.42)
                withAnimation(entrance.delay(delay)) { arrived = true }
            }
    }
}

extension View {
    func arrives(_ index: Int, every interval: Double = 0.038) -> some View {
        modifier(Arrival(index: index, interval: interval))
    }
}
