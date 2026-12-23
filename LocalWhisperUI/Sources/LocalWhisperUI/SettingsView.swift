// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import SwiftUI
import AppKit

// MARK: - Settings window shell
//
// Custom Window scene (not the SwiftUI Settings scene) so the app fully owns
// chrome, sizing, and activation. Layout: a sidebar and a content area on one
// ground, in the system's appearance. The hosting NSWindow is resolved through
// WindowAccessor, never NSApp.keyWindow guessing.

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: SettingsSection = .recording
    @SceneStorage("settings.selection") private var storedSelection: String = SettingsSection.recording.rawValue
    @State private var hostWindow: NSWindow?

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(selection: $selection)

            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.Surface.window)
        }
        .ignoresSafeArea()
        .frame(
            minWidth: 880, idealWidth: 960, maxWidth: .infinity,
            minHeight: 620, idealHeight: 680, maxHeight: .infinity
        )
        .background(
            WindowAccessor { window in
                guard hostWindow !== window else { return }
                hostWindow = window
                SettingsWindowChrome.configure(window)
                SettingsWindowChrome.bringForward(window)
            }
        )
        .onAppear {
            if let restored = SettingsSection(rawValue: storedSelection) {
                selection = restored
            }
            if let forced = LaunchFlags.initialPanel {
                selection = forced
            }
            applySettingsRequest()
            ActivationPolicy.shared.acquire()
            // Clear focus so DeferredTextFields don't swallow the Right Option
            // hotkey while the Settings window is key. Without this, double-tap
            // registers start + stop because the focused field consumes one edge.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                hostWindow?.makeFirstResponder(nil)
            }
        }
        .onDisappear {
            ActivationPolicy.shared.release()
        }
        .onChange(of: selection) { _, newValue in
            storedSelection = newValue.rawValue
            // Drop focus when navigating between panels so a focused field
            // in one panel can't continue intercepting hotkeys.
            hostWindow?.makeFirstResponder(nil)
        }
        .onChange(of: appState.settingsRequest) { _, _ in
            applySettingsRequest()
        }
    }

    /// Another surface (menu, onboarding) asked for a specific panel.
    private func applySettingsRequest() {
        guard let requested = appState.settingsRequest else { return }
        selection = requested
        appState.settingsRequest = nil
    }

    // MARK: - Detail panels

    private var detail: some View {
        // The old panel leaves at once and the new one's rows arrive on their
        // own (PanelScaffold), so two panels are never read through each other.
        panelContent
            .id(selection)
            .transition(.identity)
    }

    @ViewBuilder
    private var panelContent: some View {
        switch selection {
        case .recording:    RecordingPanel().environment(appState)
        case .transcription: TranscriptionPanel().environment(appState)
        case .grammar:      GrammarPanel().environment(appState)
        case .voice:        VoicePanel().environment(appState)
        case .vocabulary:   VocabularyPanel().environment(appState)
        case .output:       OutputPanel().environment(appState)
        case .shortcuts:    ShortcutsPanel().environment(appState)
        case .activity:     ActivityPanel().environment(appState)
        case .advanced:     AdvancedPanel().environment(appState)
        case .about:        AboutView().environment(appState)
        }
    }
}

// MARK: - Sidebar

private struct SettingsSidebar: View {
    @Binding var selection: SettingsSection
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var highlight

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.top, 52)   // clears the traffic lights
                .padding(.horizontal, Theme.Spacing.xxl)
                .padding(.bottom, Theme.Spacing.l)

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                    ForEach(SettingsSection.groups, id: \.title) { group in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.title)
                                .font(Theme.Typography.caption)
                                .foregroundStyle(Theme.TextColor.tertiary)
                                .accessibilityAddTraits(.isHeader)
                                .padding(.horizontal, Theme.Spacing.m)
                                .padding(.bottom, 2)
                            ForEach(group.sections) { section in
                                SidebarRow(
                                    section: section,
                                    isSelected: selection == section,
                                    highlight: highlight
                                ) {
                                    selection = section
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, Theme.Spacing.m)
                .motion(.spring(response: 0.38, dampingFraction: 0.78), value: selection, calm: nil)
            }
            .scrollIndicators(.never)

            Spacer(minLength: Theme.Spacing.s)

            footer
                .padding(.horizontal, Theme.Spacing.xxl)
                .padding(.bottom, Theme.Spacing.xl)
        }
        .frame(width: 200)
        .background(Theme.Surface.window)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Theme.Surface.divider)
                .frame(width: 1)
        }
    }

    private var header: some View {
        HStack(spacing: Theme.Spacing.s + 1) {
            VoiceMark(height: 18)
            Text("Local Whisper")
                .font(Theme.Typography.headline)
                .lineLimit(1)
        }
    }

    private var footer: some View {
        HStack(spacing: Theme.Spacing.s) {
            Capsule(style: .circular)
                .fill(connectionColor)
                .frame(width: 3, height: 12)
                .scaleEffect(y: appState.connectionState == .connected ? 1 : 0.4)
                .motion(Theme.Motion.spring, value: appState.connectionState)
            Text(connectionText)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.TextColor.secondary)
                .lineLimit(1)
                .contentTransition(.opacity)
                .animation(Theme.Motion.state, value: connectionText)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Service \(connectionText)")
    }

    private var connectionColor: Color {
        switch appState.connectionState {
        case .connected:    return Theme.Brand.accent
        case .connecting:   return Theme.TextColor.tertiary
        case .disconnected: return Theme.Tone.danger.color
        }
    }

    private var connectionText: String {
        switch appState.connectionState {
        case .connected:    return "Service connected"
        case .connecting:   return "Connecting…"
        case .disconnected: return "Service not running"
        }
    }
}

private struct SidebarRow: View {
    let section: SettingsSection
    let isSelected: Bool
    let highlight: Namespace.ID
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.s + 1) {
                Image(systemName: section.symbol)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 18)
                Text(section.title)
                    .font(Theme.Typography.body)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected || hovering ? Theme.TextColor.primary : Theme.TextColor.secondary)
            .offset(x: hovering && !isSelected && !reduceMotion ? 2 : 0)
            .padding(.horizontal, Theme.Spacing.m)
            .frame(height: 32)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Theme.Surface.selection)
                        .matchedGeometryEffect(id: "selection", in: highlight)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Theme.Motion.hover, value: hovering)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

// MARK: - Sections

enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case recording
    case transcription
    case grammar
    case vocabulary
    case voice
    case shortcuts
    case output
    case activity
    case advanced
    case about

    var id: String { rawValue }

    struct Group {
        let title: String
        let sections: [SettingsSection]
    }

    static let groups: [Group] = [
        Group(title: "Dictation", sections: [.recording, .transcription, .grammar, .vocabulary]),
        Group(title: "Tools", sections: [.voice, .shortcuts, .output]),
        Group(title: "App", sections: [.activity, .advanced, .about]),
    ]

    var title: String {
        switch self {
        case .recording:    return "Recording"
        case .transcription: return "Transcription"
        case .grammar:      return "Grammar"
        case .voice:        return "Voice"
        case .vocabulary:   return "Vocabulary"
        case .output:       return "Output"
        case .shortcuts:    return "Shortcuts"
        case .activity:     return "Activity"
        case .advanced:     return "Advanced"
        case .about:        return "About"
        }
    }

    var subtitle: String {
        switch self {
        case .recording:    return "Trigger key, microphone handling, and audio cleanup."
        case .transcription: return "Choose where speech becomes text: a model on this Mac, or one on a server you pick."
        case .grammar:      return "An optional cleanup pass over every transcript."
        case .voice:        return "Read text aloud and speak punctuation while dictating."
        case .vocabulary:   return "Teach Local Whisper your names, jargon, and slang."
        case .output:       return "Overlay, sounds, paste behavior, and history."
        case .shortcuts:    return "Global keybindings that transform selected text."
        case .activity:     return "Your dictation usage at a glance."
        case .advanced:     return "Service status, permissions, storage, and diagnostics."
        case .about:        return "Version, credits, and the tutorial."
        }
    }

    var symbol: String {
        switch self {
        case .recording:    return "mic.fill"
        case .transcription: return "waveform"
        case .grammar:      return "text.badge.checkmark"
        case .voice:        return "speaker.wave.2.fill"
        case .vocabulary:   return "character.book.closed.fill"
        case .output:       return "rectangle.on.rectangle"
        case .shortcuts:    return "command"
        case .activity:     return "chart.bar.fill"
        case .advanced:     return "slider.horizontal.3"
        case .about:        return "info.circle.fill"
        }
    }
}
