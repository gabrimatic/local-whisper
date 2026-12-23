// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import SwiftUI
import AppKit

// MARK: - Onboarding view

struct OnboardingView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow

    @State private var step: Step
    @State private var hostWindow: NSWindow?
    /// Keyboard focus starts on the button that moves on, not on Skip setup.
    @FocusState private var forwardFocused: Bool
    /// Which way the pages slide.
    @State private var movingForward = true

    init(startingAt step: Step = .welcome) {
        _step = State(initialValue: step)
    }

    enum Step: Int, CaseIterable {
        case welcome
        case permissions
        case model
        case backend
        case ready

        var title: String {
            switch self {
            case .welcome:     return "Welcome to Local Whisper"
            case .permissions: return "Two macOS permissions"
            case .model:       return "Your speech model"
            case .backend:     return "Choose your grammar pass"
            case .ready:       return "Ready to dictate"
            }
        }

        var subtitle: String {
            switch self {
            case .welcome:     return "What it does, and where your audio goes."
            case .permissions: return "Both are needed for dictation in any app."
            case .model:       return "The model that turns speech into text, and where it runs."
            case .backend:     return "Optional. You can change this any time."
            case .ready:       return "A last check before your first recording."
            }
        }

    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                page
                    .id(step)
                    .transition(pageTransition)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            Rectangle().fill(Theme.Surface.divider).frame(height: 1)
            footer
        }
        .frame(minWidth: 600, idealWidth: 640, minHeight: 600, idealHeight: 660)
        .background(Theme.Surface.window)
        .ignoresSafeArea()
        .background(
            WindowAccessor { window in
                guard hostWindow !== window else { return }
                hostWindow = window
                SettingsWindowChrome.configure(window)
                SettingsWindowChrome.bringForward(window)
            }
        )
        .onAppear {
            ActivationPolicy.shared.acquire()
        }
        .onDisappear {
            // Closing the window at any point counts as "seen it".
            OnboardingFlag.markCompleted()
            ActivationPolicy.shared.release()
            // The Window scene keeps this view's state after it closes, so a
            // replay would open on the page it was closed on. Start over.
            step = .welcome
        }
    }

    // MARK: - Pages

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(heroTitle)
                        .font(Theme.Typography.plex(27, .light, .largeTitle))
                        .accessibilityAddTraits(.isHeader)
                    Text(step.subtitle)
                        .font(Theme.Typography.body)
                        .foregroundStyle(Theme.TextColor.secondary)
                }
                content
            }
            .padding(.horizontal, Theme.Spacing.xxxl + 4)
            .padding(.top, 50)   // clears the traffic lights
            .padding(.bottom, Theme.Spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var pageTransition: AnyTransition {
        if reduceMotion { return .opacity }
        let entering: Edge = movingForward ? .trailing : .leading
        let leaving: Edge = movingForward ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: entering).combined(with: .opacity),
            removal: .move(edge: leaving).combined(with: .opacity)
        )
    }

    private func go(to next: Step) {
        movingForward = next.rawValue > step.rawValue
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .timingCurve(0.3, 0.7, 0.15, 1, duration: 0.5)) {
            step = next
        }
    }

    private var heroTitle: String {
        guard step == .ready else { return step.title }
        return checklistComplete ? "You're set" : "A few things left"
    }

    private var stepIndicator: some View {
        HStack(spacing: 6) {
            ForEach(Step.allCases, id: \.self) { s in
                Capsule(style: .circular)
                    .fill(s == step ? Theme.Brand.accent : Theme.Surface.track)
                    .frame(width: s == step ? 22 : 6, height: 6)
                    .motion(.spring(response: 0.42, dampingFraction: 0.7), value: step)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch step {
        case .welcome:     welcomeStep
        case .permissions: permissionsStep
        case .model:       modelStep
        case .backend:     backendStep
        case .ready:       readyStep
        }
    }

    private var triggerName: String {
        KeyboardGlyph.triggerName(for: appState.config.hotkey.key)
    }

    private var transformSubtitle: String {
        // Render the live bindings, not hardcoded defaults: the user may
        // have rebound these in Settings.
        let s = appState.config.shortcuts
        var parts: [String] = []
        if !s.proofread.isEmpty { parts.append("\(KeyboardGlyph.display(s.proofread)) to proofread") }
        if !s.rewrite.isEmpty { parts.append("\(KeyboardGlyph.display(s.rewrite)) to rewrite") }
        if !s.promptEngineer.isEmpty { parts.append("\(KeyboardGlyph.display(s.promptEngineer)) to make a prompt") }
        let keys = parts.isEmpty ? "Set the shortcuts in Settings, Shortcuts." : parts.joined(separator: ", ") + "."
        return appState.config.grammar.enabled ? keys : keys + " Needs a grammar pass, chosen in a later step."
    }

    private var speakSubtitle: String {
        let combo = appState.config.tts.speakShortcut
        if !appState.config.tts.enabled {
            return "Off for now. Turn it on in Settings, Voice. It downloads the \(appState.activeVoiceModelName) voice, \(appState.voiceDownloadSizeText)."
        }
        if combo.isEmpty { return "Set a shortcut in Settings, Voice." }
        return "\(KeyboardGlyph.display(combo)) reads the current selection with the \(appState.activeVoiceModelName) voice."
    }

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l + 2) {
            TriggerDemo(
                triggerKey: appState.config.hotkey.key,
                doubleTapWindow: 0.32,
                holdTime: 0
            )
            .frame(height: 136)
            .cardSurface()

            Text("Local Whisper turns your voice into text. By default speech is transcribed on this Mac and nothing is sent anywhere. A remote server is used only if you set one up and choose it. No telemetry.")
                .font(Theme.Typography.body)
                .foregroundStyle(Theme.TextColor.primary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: Theme.Spacing.m - 2) {
                bulletRow(icon: "keyboard", title: "Double-tap \(triggerName)", subtitle: "Starts recording. Tap once or press Space to stop.")
                bulletRow(icon: "hand.tap.fill", title: "Or hold it", subtitle: "Hold the trigger past the double-tap window, speak, then release to stop.")
                bulletRow(icon: "text.cursor", title: "Transform any selection", subtitle: transformSubtitle)
                bulletRow(icon: "speaker.wave.2.fill", title: "Read text aloud", subtitle: speakSubtitle)
            }
        }
    }

    // MARK: Permissions

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l - 2) {
            if appState.connectionState != .connected {
                InlineNotice(
                    kind: .warning,
                    text: "Waiting for the background service. Permission requests go through it, so the buttons unlock when it connects."
                )
            }

            permissionCard(
                kind: "microphone",
                icon: "mic.fill",
                title: "Microphone",
                description: "To capture your voice. If macOS has not asked yet, this shows its prompt now."
            )

            permissionCard(
                kind: "accessibility",
                icon: "keyboard.fill",
                title: "Accessibility",
                description: "To notice the trigger key in any app, read selected text, and paste. This asks for access for the Local Whisper service."
            )

            InlineNotice(
                kind: .info,
                text: "If a permission was denied before, macOS opens the matching System Settings page instead of asking again. Turn Local Whisper on there, then come back."
            )
        }
    }

    // MARK: Model

    private var modelStep: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text(modelIntro)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.TextColor.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ModelsSection(
                remoteSetupOpen: false,
                onToggleRemoteSetup: {
                    appState.showRemoteSetup = true
                    appState.settingsRequest = .transcription
                    openWindow(id: AppWindowID.settings)
                },
                onToggleModelLibrary: {
                    appState.showModelLibrary = true
                    appState.settingsRequest = .transcription
                    openWindow(id: AppWindowID.settings)
                }
            )

            Button("More engine settings…") {
                appState.settingsRequest = .transcription
                openWindow(id: AppWindowID.settings)
            }
            .buttonStyle(.inkLink)
            .controlSize(.small)
        }
    }

    private var modelIntro: String {
        guard let engine = appState.activeEngine else {
            return "The engine list appears once the background service is running."
        }
        if let problem = appState.activeEngineProblem {
            return "\(engine.name) is selected but cannot transcribe yet: \(problem) Use the button on its card, or pick another engine."
        }
        if engine.isReadyToUse {
            return "\(engine.name) is in use and ready. You can keep it, or pick another engine below."
        }
        if engine.isRemote {
            return "\(engine.name) is selected but not set up. Pick a model on this Mac below, or set up the server in Settings."
        }
        return "\(engine.name) is selected, but its model is not on this Mac yet. Download it below, or pick another engine. Each card shows the size, the free space, and where the files go."
    }

    // MARK: Grammar

    private var backendStep: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("Pick a grammar pass for your transcripts. You can always change this later.")
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.TextColor.secondary)

            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                onboardingChoice(id: "apple_intelligence", title: "Apple Intelligence", subtitle: "On-device Foundation Models. The best default on Apple silicon with macOS 26 or later.", icon: "sparkles")
                onboardingChoice(id: "ollama",             title: "Ollama",             subtitle: "An LLM served by the Ollama app. Works on any Mac with a model pulled.", icon: "shippingbox.fill")
                onboardingChoice(id: "lm_studio",          title: "LM Studio",          subtitle: "LM Studio's OpenAI-compatible server. Start it from LM Studio's Developer tab.", icon: "server.rack")
                onboardingChoice(id: "none",               title: "Skip for now",       subtitle: "Transcription only, no grammar pass. Turn it on later in Settings, Grammar.", icon: "xmark.circle.fill")
            }
        }
    }

    // MARK: Ready

    private var engineReady: Bool {
        appState.activeEngineReady
    }

    private var checklistComplete: Bool {
        appState.connectionState == .connected && engineReady
            && appState.permissionState("microphone") != "denied"
            && appState.permissionState("accessibility") != "denied"
    }

    private var readyStep: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l - 2) {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                checklistRow(
                    index: 0,
                    ok: appState.connectionState == .connected,
                    title: appState.connectionState == .connected ? "Background service is running" : "Background service is not running",
                    detail: appState.connectionState == .connected
                        ? "The menu bar icon is your status light."
                        : "Use Start in the Local Whisper menu, or run wh start in Terminal."
                )
                checklistRow(
                    index: 1,
                    ok: engineReady,
                    title: engineChecklistTitle,
                    detail: engineChecklistDetail
                )
                checklistRow(
                    index: 2,
                    ok: appState.permissionState("microphone") == "granted",
                    pending: appState.permissionState("microphone") == nil,
                    title: permissionChecklistTitle("Microphone", kind: "microphone"),
                    detail: "Request it on the permissions step if macOS has not asked yet."
                )
                checklistRow(
                    index: 3,
                    ok: appState.permissionState("accessibility") == "granted",
                    pending: appState.permissionState("accessibility") == nil,
                    title: permissionChecklistTitle("Accessibility", kind: "accessibility"),
                    detail: "Needed for the trigger key and pasting."
                )
            }
            .padding(Theme.Spacing.l - 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()

            Text("Try this first")
                .font(Theme.Typography.captionEmphasized)
                .foregroundStyle(Theme.TextColor.secondary)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: Theme.Spacing.m - 2) {
                bulletRow(icon: "1.circle", title: "Place your cursor where you want text to appear", subtitle: "Any text field, in any app.")
                bulletRow(icon: "2.circle", title: "Double-tap \(triggerName), speak, then tap once to stop", subtitle: "Change the trigger key in Settings, Recording.")
                bulletRow(
                    icon: "3.circle",
                    title: appState.config.ui.autoPaste ? "The transcript is typed at your cursor" : "The transcript lands on your clipboard",
                    subtitle: appState.config.ui.autoPaste
                        ? "Turn off Paste at cursor in Settings, Output to only copy it."
                        : "Turn on Paste at cursor in Settings, Output to have it typed for you."
                )
            }

            InlineNotice(kind: .info, text: "Say \"new line\", \"period\", \"comma\", or \"scratch that\" while dictating.")
        }
    }

    private var engineChecklistTitle: String {
        guard let engine = appState.activeEngine else { return "Speech model: waiting for the service" }
        if let id = appState.switchingEngineID { return "Speech model: switching to \(appState.targetName(id))" }
        if appState.downloadStates[engine.id]?.isActive == true { return "Speech model: \(engine.name) is downloading" }
        if appState.activeEngineProblem != nil { return "Speech model: \(engine.name) cannot transcribe yet" }
        if engine.isReadyToUse {
            if let host = appState.offDeviceHost { return "Speech model: \(engine.name), recordings go to \(host)" }
            return "Speech model: \(engine.name), on this Mac"
        }
        return engine.isRemote ? "Speech model: \(engine.name) is not set up" : "Speech model: \(engine.name) is not downloaded"
    }

    private var engineChecklistDetail: String {
        if engineReady { return "Change it any time in Settings, Transcription." }
        if let problem = appState.activeEngineProblem { return problem + " Fix it on the model step." }
        return "Go back to the model step to download it or pick another engine."
    }

    private func permissionChecklistTitle(_ name: String, kind: String) -> String {
        switch appState.permissionState(kind) {
        case "granted": return "\(name) is allowed"
        case "denied":  return "\(name) is not allowed"
        default:        return "\(name) not confirmed yet"
        }
    }

    // MARK: - Footer

    private var footer: some View {
        ZStack {
            stepIndicator
            footerButtons
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.vertical, Theme.Spacing.l)
    }

    private var footerButtons: some View {
        HStack(spacing: Theme.Spacing.s) {
            if step != .ready {
                Button("Skip setup") { finish() }
                    .buttonStyle(.inkQuiet)
            }

            Spacer()

            if step != .welcome {
                Button("Back") {
                    go(to: Step(rawValue: step.rawValue - 1) ?? .welcome)
                }
                .buttonStyle(.ink)
                .keyboardShortcut(.cancelAction)
            }

            if step != .ready {
                Button("Next") {
                    go(to: Step(rawValue: step.rawValue + 1) ?? .ready)
                }
                .buttonStyle(.inkPrimary)
                .focused($forwardFocused)
                .keyboardShortcut(.return)
            } else {
                Button(checklistComplete ? "Get started" : "Close for now") { finish() }
                    .buttonStyle(.inkPrimary)
                    .focused($forwardFocused)
                    .keyboardShortcut(.return)
            }
        }
        // The window picks its own first control while it opens; this runs after.
        .task {
            try? await Task.sleep(for: .milliseconds(150))
            forwardFocused = true
        }
    }

    // MARK: - Helpers

    private func bulletRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.TextColor.secondary)
                .frame(width: 22, alignment: .center)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.Typography.bodyEmphasized)
                Text(subtitle)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func checklistRow(index: Int, ok: Bool, pending: Bool = false, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            ChecklistMark(ok: ok, pending: pending, index: index)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.Typography.bodyEmphasized)
                    .fixedSize(horizontal: false, vertical: true)
                if !ok {
                    Text(detail)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 1)
        }
        .accessibilityElement(children: .combine)
    }

    private func permissionCard(kind: String, icon: String, title: String, description: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            SectionIcon(symbol: icon, isActive: appState.permissionState(kind) == "granted", diameter: 36, fontSize: 16)
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(title)
                    .font(Theme.Typography.bodyEmphasized)
                Text(description)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Theme.Spacing.s) {
                    Button(appState.permissionState(kind) == "granted" ? "Check again" : "Request \(title) Access") {
                        appState.requestPermission(kind)
                    }
                    .buttonStyle(.ink)
                    .controlSize(.small)
                    .disabled(appState.connectionState != .connected)
                    permissionResult(kind)
                }
                .padding(.top, Theme.Spacing.xs)
            }
            Spacer()
        }
        .padding(Theme.Spacing.l - 2)
        .cardSurface()
    }

    @ViewBuilder
    private func permissionResult(_ kind: String) -> some View {
        switch appState.permissionState(kind) {
        case "granted":
            HStack(spacing: 6) {
                CheckMarkDrawn().foregroundStyle(Theme.Brand.accent)
                Text("Allowed").font(Theme.Typography.captionEmphasized)
            }
            .accessibilityElement(children: .combine)
        case "denied":
            Label("Not allowed. Turn it on in System Settings.", systemImage: "exclamationmark.circle")
                .font(Theme.Typography.captionEmphasized)
                .foregroundStyle(Theme.Tone.danger.color)
                .fixedSize(horizontal: false, vertical: true)
        default:
            if appState.awaitingPermissionKind == kind {
                InkSpinner()
                    .accessibilityHidden(false)
                    .accessibilityLabel("Waiting for macOS")
            }
        }
    }

    private func onboardingChoice(id: String, title: String, subtitle: String, icon: String) -> some View {
        let isCurrent = (id == "none" && !appState.config.grammar.enabled)
            || (id != "none" && appState.config.grammar.enabled && appState.config.grammar.backend == id)
        return ChoiceCard(
            icon: icon,
            title: title,
            subtitle: subtitle,
            isSelected: isCurrent
        ) {
            if id == "none" {
                appState.config.grammar.enabled = false
                appState.ipcClient?.sendBackendSwitch("none")
            } else {
                appState.config.grammar.backend = id
                appState.config.grammar.enabled = true
                appState.ipcClient?.sendBackendSwitch(id)
            }
            go(to: .ready)
        }
    }

    private func finish() {
        OnboardingFlag.markCompleted()
        // Real dismissal: onboarding lives in a proper Window scene.
        dismiss()
    }
}

// MARK: - Checklist mark

/// Ticks itself when its turn comes, one row after another.
private struct ChecklistMark: View {
    let ok: Bool
    let pending: Bool
    let index: Int
    @Environment(\.arrivesInstantly) private var instantly
    @State private var myTurn = false

    var body: some View {
        Group {
            if ok {
                ChoiceMark(isOn: myTurn || instantly)
            } else if pending {
                Circle()
                    .strokeBorder(Theme.TextColor.tertiary, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    .frame(width: 18, height: 18)
            } else {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.Tone.danger.color)
                    .frame(width: 18, height: 18)
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(0.45 + Double(index) * 0.22))
            myTurn = true
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Completion flag

enum OnboardingFlag {
    private static var path: URL {
        let dir = URL(fileURLWithPath: AppDirectories.whisper)
        return dir.appendingPathComponent(".onboarded")
    }

    static var hasCompleted: Bool {
        FileManager.default.fileExists(atPath: path.path)
    }

    static func markCompleted() {
        try? FileManager.default.createDirectory(
            at: path.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? Data().write(to: path)
    }
}
