// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import SwiftUI
import AppKit

// MARK: - Menu bar panel
//
// A rich window-style panel (menuBarExtraStyle(.window)) instead of a plain
// text menu: live status hero, quick toggles, engine/grammar pickers, recent
// transcriptions with inline copy, and a footer with the app-level actions.

struct MenuBarPanel: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openWindow) private var openWindow
    @State private var panelWindow: NSWindow?
    @State private var copiedEntryID: String?
    /// A remote or large-download switch waiting on a yes inside the panel.
    @State private var pendingGate: EngineSwitchGate?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let panelWidth: CGFloat = 336
    private static let recentCount = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.top, Theme.Spacing.m + 2)
                .padding(.bottom, Theme.Spacing.m)

            StatusHero(onOpenSettings: { openSettings(section: $0) })
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.bottom, Theme.Spacing.m)

            quickToggles
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.bottom, Theme.Spacing.m)

            pickers
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.bottom, Theme.Spacing.s)

            if let pendingGate {
                SwitchConfirmation(gate: pendingGate) { confirmed in
                    if confirmed, let id = gateEngineID(pendingGate) {
                        appState.requestEngineSwitch(id)
                    }
                    self.pendingGate = nil
                }
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.bottom, Theme.Spacing.m)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8)))
            }

            PanelDivider()

            recentSection
                .padding(.vertical, Theme.Spacing.s)

            PanelDivider()

            footer
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.vertical, Theme.Spacing.s + 2)
        }
        .frame(width: Self.panelWidth)
        .background(PanelGround())
        .background(
            WindowAccessor { window in
                if panelWindow !== window { panelWindow = window }
            }
        )
        .onExitCommand { closePanel() }
        .onChange(of: appState.isEngineOperationInFlight) { _, busy in
            if busy { pendingGate = nil }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.s + 1) {
            VoiceMark(height: 17)

            Text("Local Whisper")
                .font(Theme.Typography.headline)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)

            Text(connectionPillText)
                .font(Theme.Typography.captionEmphasized)
                .foregroundStyle(connectionPillTone == .danger ? Theme.Tone.danger.color : Theme.TextColor.secondary)
                .contentTransition(.opacity)
                .animation(Theme.Motion.state, value: connectionPillText)
        }
    }

    private var connectionPillText: String {
        switch appState.connectionState {
        case .connected:    return phasePillText
        case .connecting:   return "Connecting"
        case .disconnected: return appState.serviceStartState == .starting ? "Starting" : "Offline"
        }
    }

    private var phasePillText: String {
        switch appState.phase {
        case .idle:
            return appState.activeEngineProblem == nil && appState.missingPermission == nil ? "Ready" : "Needs attention"
        case .recording:  return "Recording"
        case .processing: return "Working"
        case .done:       return "Done"
        case .error:      return "Error"
        case .speaking:   return "Speaking"
        }
    }

    private var connectionPillTone: Theme.Tone {
        switch appState.connectionState {
        case .connecting:   return .neutral
        case .disconnected: return appState.serviceStartState == .starting ? .neutral : .danger
        case .connected:    return appState.phase == .error ? .danger : .neutral
        }
    }

    // MARK: - Quick toggles

    private var quickToggles: some View {
        Grid(horizontalSpacing: Theme.Spacing.s, verticalSpacing: Theme.Spacing.s) {
            GridRow {
                QuickToggleChip(
                    icon: "doc.on.clipboard",
                    title: "Paste at cursor",
                    isOn: appState.config.ui.autoPaste
                ) {
                    let newValue = !appState.config.ui.autoPaste
                    appState.config.ui.autoPaste = newValue
                    appState.ipcClient?.sendConfigUpdate(section: "ui", key: "auto_paste", value: newValue)
                }
                .help("Types the transcription where your cursor is, instead of only copying it.")
                QuickToggleChip(
                    icon: "character.book.closed.fill",
                    title: "Replacements",
                    isOn: appState.config.replacements.enabled
                ) {
                    let newValue = !appState.config.replacements.enabled
                    appState.config.replacements.enabled = newValue
                    appState.ipcClient?.sendConfigUpdate(section: "replacements", key: "enabled", value: newValue)
                }
                .help(replacementsHelp)
            }
            GridRow {
                QuickToggleChip(
                    icon: "speaker.wave.2.fill",
                    title: "Read aloud",
                    isOn: appState.config.tts.enabled
                ) {
                    let newValue = !appState.config.tts.enabled
                    appState.config.tts.enabled = newValue
                    appState.ipcClient?.sendConfigUpdate(section: "tts", key: "enabled", value: newValue)
                }
                .help(readAloudHelp)
                QuickToggleChip(
                    icon: "bell.badge.fill",
                    title: "Sounds",
                    isOn: appState.config.ui.soundsEnabled
                ) {
                    let newValue = !appState.config.ui.soundsEnabled
                    appState.config.ui.soundsEnabled = newValue
                    appState.ipcClient?.sendConfigUpdate(section: "ui", key: "sounds_enabled", value: newValue)
                }
                .help("Plays short start, stop and error sounds.")
            }
        }
    }

    // MARK: - Engine / grammar pickers

    private var pickers: some View {
        VStack(spacing: 2) {
            PanelPickerRow(icon: "waveform", title: "Engine") {
                Menu {
                    Picker("Engine", selection: engineBinding) {
                        ForEach(engineChoices, id: \.id) { choice in
                            Text(choice.label).tag(choice.id)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    Divider()
                    Button("Engine settings…") { openSettings(section: .transcription) }
                } label: {
                    Text(engineMenuTitle)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .menuStyle(.button)
                .buttonStyle(.ink)
                .controlSize(.small)
                .fixedSize(horizontal: false, vertical: true)
                .disabled(!appState.canStartEngineChange)
                .accessibilityLabel("Engine")
                .accessibilityValue(engineMenuTitle)
            }
            .help(engineHelp)

            PanelPickerRow(icon: "text.badge.checkmark", title: "Grammar") {
                // Same control as the engine menu so the two rows line up.
                Menu {
                    Picker("Grammar", selection: grammarBinding) {
                        Text("Apple Intelligence").tag("apple_intelligence")
                        Text("Ollama").tag("ollama")
                        Text("LM Studio").tag("lm_studio")
                        Divider()
                        Text("Off").tag("none")
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    Text(grammarMenuTitle)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .menuStyle(.button)
                .buttonStyle(.ink)
                .controlSize(.small)
                .fixedSize(horizontal: false, vertical: true)
                .disabled(appState.connectionState != .connected)
                .accessibilityLabel("Grammar")
                .accessibilityValue(grammarMenuTitle)
            }
            .help("Cleans up punctuation, capitalization, and obvious mistakes after transcription.")
        }
    }

    private var grammarMenuTitle: String {
        guard appState.config.grammar.enabled else { return "Off" }
        switch appState.config.grammar.backend {
        case "apple_intelligence": return "Apple Intelligence"
        case "ollama":             return "Ollama"
        case "lm_studio":          return "LM Studio"
        default:                   return appState.config.grammar.backend
        }
    }

    private var replacementsHelp: String {
        let count = appState.config.replacements.rules.count
        if count == 0 { return "Rewrites specific words after transcription. No rules yet. Add them in Settings, Vocabulary." }
        return "Rewrites specific words after transcription (\(count) rule\(count == 1 ? "" : "s"))."
    }

    private var readAloudHelp: String {
        let combo = appState.config.tts.speakShortcut
        if combo.isEmpty { return "Reads the selected text aloud. Set a shortcut in Settings, Voice." }
        return "Select text in any app and press \(KeyboardGlyph.display(combo)) to hear it spoken."
    }

    private struct EngineChoice {
        let id: String
        let label: String
    }

    /// Every engine with a short honest suffix: where it runs, or what it
    /// still needs before it can be used.
    private var engineChoices: [EngineChoice] {
        var choices = appState.engines.map { EngineChoice(id: $0.id, label: menuLabel(for: $0)) }
        let current = appState.config.transcription.engine
        if !choices.contains(where: { $0.id == current }) {
            choices.append(EngineChoice(id: current, label: appState.targetName(current)))
        }
        return choices
    }

    private func menuLabel(for engine: EngineStatus) -> String {
        if engine.isRemote {
            guard engine.isConfiguredRemote, let host = engine.host else { return "\(engine.name) · Not set up" }
            switch engine.location {
            case "internet": return "\(engine.name) · Internet (\(host))"
            case "lan":      return "\(engine.name) · Local network (\(host))"
            default:         return "\(engine.name) · This Mac (\(host))"
            }
        }
        if engine.available == false { return "\(engine.name) · Unavailable" }
        if engine.hasUnusableModel { return "\(engine.name) · Check its model in Settings" }
        let named = engine.isModelLibrary ? (engine.modelLabel.map { "\(engine.name) (\($0))" } ?? engine.name) : engine.name
        if engine.downloaded || engine.active { return named }
        if engine.isAppleManaged { return "\(engine.name) · Downloads through macOS" }
        if engine.serviceDownloads {
            return engine.downloadSizeBytes.map { "\(named) · Download \(Format.bytes($0))" } ?? "\(named) · Not downloaded"
        }
        return "\(engine.name) · Downloads on first use"
    }

    private var engineMenuTitle: String {
        if let switching = appState.switchingEngineID {
            return "\(appState.targetName(switching))…"
        }
        let current = appState.activeEngine
        let name = appState.targetName(current?.id ?? appState.config.transcription.engine)
        if let current, current.isRemote, let host = current.host, current.sendsAudioOffDevice {
            return "\(name) · \(host)"
        }
        return name
    }

    private var engineHelp: String {
        if appState.isEngineOperationInFlight && !appState.canStartEngineChange {
            return "An engine change is running. The picker unlocks when it finishes."
        }
        if appState.cancelableEngineDownload != nil {
            return "A model is downloading. Picking another engine cancels that download first."
        }
        if let host = appState.offDeviceHost { return "Recordings are sent to \(host) for transcription." }
        return "The model that turns your speech into text. It runs on this Mac."
    }

    private var engineBinding: Binding<String> {
        Binding(
            get: { appState.switchingEngineID ?? appState.config.transcription.engine },
            set: { handleEngineSelection($0) }
        )
    }

    /// Same gate as the Settings cards. Confirmations happen inside the
    /// panel; a remote server that is not set up opens Settings.
    private func handleEngineSelection(_ id: String) {
        let gate = appState.gate(for: id)
        switch gate {
        case .proceed:
            pendingGate = nil
            appState.requestEngineSwitch(id)
        case .alreadyActive:
            pendingGate = nil
        case .needsSetup:
            pendingGate = nil
            appState.showRemoteSetup = true
            openSettings(section: .transcription)
        case .unavailable, .confirmRemote, .confirmDownload:
            pendingGate = gate
        }
    }

    private func gateEngineID(_ gate: EngineSwitchGate) -> String? {
        switch gate {
        case .confirmRemote(let consent): return consent.engineID
        case .confirmDownload(let consent): return consent.notEnoughSpace ? nil : consent.engineID
        default: return nil
        }
    }

    private var grammarBinding: Binding<String> {
        Binding(
            get: { appState.config.grammar.enabled ? appState.config.grammar.backend : "none" },
            set: { newValue in
                if newValue == "none" {
                    appState.config.grammar.enabled = false
                } else {
                    appState.config.grammar.backend = newValue
                    appState.config.grammar.enabled = true
                }
                appState.ipcClient?.sendBackendSwitch(newValue)
            }
        )
    }

    // MARK: - Recent transcriptions

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Recent")
                    .font(Theme.Typography.captionEmphasized)
                    .foregroundStyle(Theme.TextColor.secondary)
                    .accessibilityLabel("Recent transcriptions")
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !appState.history.isEmpty {
                    Text("\(appState.history.count) saved")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.TextColor.secondary)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.bottom, 2)

            if appState.history.isEmpty {
                HStack(spacing: Theme.Spacing.s) {
                    Image(systemName: "tray")
                        .foregroundStyle(Theme.TextColor.secondary)
                        .accessibilityHidden(true)
                    Text("Transcriptions will appear here.")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.TextColor.secondary)
                }
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.vertical, Theme.Spacing.s)
            } else {
                ForEach(Array(appState.history.prefix(Self.recentCount))) { entry in
                    RecentRow(
                        entry: entry,
                        copied: copiedEntryID == entry.id,
                        onCopy: { copyEntry(entry) },
                        onReveal: entry.audioPath != nil
                            ? { appState.ipcClient?.sendAction("reveal", id: entry.id) }
                            : nil
                    )
                }
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: Theme.Spacing.s) {
            Button {
                openSettings(section: nil)
            } label: {
                Text("Settings…")
            }
            .buttonStyle(.ink)
            .controlSize(.small)
            .keyboardShortcut(",", modifiers: .command)

            Spacer(minLength: 0)

            FooterIconButton(icon: "arrow.clockwise", help: "Retry last transcription") {
                appState.ipcClient?.sendAction("retry")
                closePanel()
            }
            .disabled(!appState.hasHistory || appState.connectionState != .connected)
            .keyboardShortcut("r", modifiers: .command)

            Menu {
                Button("Copy last transcription") {
                    appState.ipcClient?.sendAction("copy")
                }
                .disabled(!appState.hasHistory || appState.connectionState != .connected)
                .keyboardShortcut("c", modifiers: [.command, .shift])
                Divider()
                Button("Open transcripts folder") {
                    openFolder(AppDirectories.historyDir(appState.config))
                }
                Button("Open audio folder") {
                    openFolder(AppDirectories.audioDir(appState.config))
                }
                Button("Open service log") {
                    let path = (NSHomeDirectory() as NSString).appendingPathComponent(".whisper/service.log")
                    NSWorkspace.shared.open(URL(fileURLWithPath: path))
                    closePanel()
                }
                Divider()
                Button("Check for updates…") {
                    appState.ipcClient?.sendAction("update")
                }
                .disabled(appState.connectionState != .connected)
                .keyboardShortcut("u", modifiers: [.command, .shift])
                Button("Restart background service") {
                    appState.ipcClient?.sendAction("restart")
                }
                .disabled(appState.connectionState != .connected)
                .keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Replay tutorial") {
                    openWindow(id: AppWindowID.onboarding)
                    closePanel()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 12, height: 14)
            }
            .menuStyle(.button)
            .buttonStyle(.inkQuiet)
            .controlSize(.small)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More actions")
            .accessibilityLabel("More actions")

            FooterIconButton(icon: "power", help: "Quit Local Whisper") {
                // The app stops its engine on the way out.
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
    }

    // MARK: - Actions

    private func openSettings(section: SettingsSection?) {
        if let section { appState.settingsRequest = section }
        openWindow(id: AppWindowID.settings)
        ActivationPolicy.shared.acquire()
        // The settings root view holds its own acquire in onAppear; this one
        // balances out right after, but guarantees the window comes forward
        // even when it was already open behind other apps.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            ActivationPolicy.shared.release()
        }
        closePanel()
    }

    private func openFolder(_ path: String) {
        // A folder that does not exist yet opens its parent instead of failing silently.
        let target = FileManager.default.fileExists(atPath: path) ? path : (path as NSString).deletingLastPathComponent
        NSWorkspace.shared.open(URL(fileURLWithPath: target))
        closePanel()
    }

    private func copyEntry(_ entry: HistoryEntry) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(entry.text, forType: .string)
        copiedEntryID = entry.id
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            if copiedEntryID == entry.id { copiedEntryID = nil }
        }
    }

    private func closePanel() {
        panelWindow?.close()
    }
}

// MARK: - Inline switch confirmation

/// The menu's version of the Settings confirmation dialogs: same wording,
/// shown inside the panel so it never hides behind other windows.
private struct SwitchConfirmation: View {
    let gate: EngineSwitchGate
    let onFinish: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(alignment: .top, spacing: Theme.Spacing.s) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Theme.Typography.bodyEmphasized)
                    Text(message)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: Theme.Spacing.s) {
                Spacer(minLength: 0)
                if let confirm = confirmLabel {
                    Button("Cancel") { onFinish(false) }
                        .buttonStyle(.ink)
                        .controlSize(.small)
                        .keyboardShortcut(.cancelAction)
                    Button(confirm) { onFinish(true) }
                        .buttonStyle(.inkPrimary)
                        .controlSize(.small)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("OK") { onFinish(false) }
                        .buttonStyle(.inkPrimary)
                        .controlSize(.small)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(Theme.Spacing.m)
        .tintedCard(tint, radius: Theme.Radius.medium)
    }

    private var title: String {
        switch gate {
        case .confirmRemote(let consent): return consent.title
        case .confirmDownload(let consent): return consent.title
        case .unavailable: return "Not available on this Mac"
        default: return ""
        }
    }

    private var message: String {
        switch gate {
        case .confirmRemote(let consent): return consent.message
        case .confirmDownload(let consent): return consent.message
        case .unavailable(let reason): return reason
        default: return ""
        }
    }

    private var confirmLabel: String? {
        switch gate {
        case .confirmRemote(let consent): return consent.confirmLabel
        case .confirmDownload(let consent): return consent.notEnoughSpace ? nil : consent.confirmLabel
        default: return nil
        }
    }

    private var icon: String {
        switch gate {
        case .confirmRemote: return "globe"
        case .confirmDownload: return "arrow.down.circle"
        default: return "exclamationmark.triangle"
        }
    }

    private var tint: Color {
        switch gate {
        case .unavailable: return Theme.TextColor.primary
        default: return Theme.Brand.accent
        }
    }
}

// MARK: - Status hero

private struct StatusHero: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onOpenSettings: (SettingsSection?) -> Void

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.l - 2)
            .frame(minHeight: 90)
            .background(Theme.Surface.card, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            .motion(Theme.Motion.page, value: stage)
            // Contain, not combine: a combined element swallowed the Start
            // and Cancel buttons for VoiceOver.
            .accessibilityElement(children: .contain)
    }

    /// What the hero is about. Recording, transcribing and the result are one
    /// stage, so the voice morphs through them instead of being swapped.
    private enum Stage { case offline, resting, live }

    private var stage: Stage {
        if appState.connectionState != .connected { return .offline }
        return appState.phase == .idle ? .resting : .live
    }

    @ViewBuilder
    private var content: some View {
        let swap: AnyTransition = reduceMotion
            ? .opacity
            : .asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity.combined(with: .offset(y: -8)))
        switch stage {
        case .offline: disconnectedContent.transition(swap)
        case .resting: idleContent.transition(swap)
        case .live:    LiveVoice().transition(swap)
        }
    }

    private var disconnectedContent: some View {
        let isStarting = appState.connectionState == .connecting || appState.serviceStartState == .starting
        return VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(spacing: Theme.Spacing.m) {
                if isStarting {
                    InkSpinner()
                } else {
                    Image(systemName: "bolt.slash")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Theme.TextColor.secondary)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(isStarting ? "Starting…" : "Local Whisper is not listening")
                        .font(Theme.Typography.bodyEmphasized)
                    Text(isStarting ? "You can dictate in a moment." : "The voice engine is stopped.")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if !isStarting {
                    Button("Start") { appState.startService() }
                        .buttonStyle(.inkPrimary)
                        .controlSize(.small)
                }
            }
            if case .failed(let reason) = appState.serviceStartState {
                Text(reason)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.Tone.danger.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Idle

    @ViewBuilder
    private var idleContent: some View {
        if let permission = appState.missingPermission {
            permissionContent(permission)
        } else if let download = appState.prominentDownload {
            downloadContent(download)
        } else if let switching = appState.switchingEngineID {
            busyContent(title: "Switching to \(appState.targetName(switching))…")
        } else if let problem = appState.activeEngineProblem {
            engineProblemContent(problem)
        } else if let failed = appState.lastFailedTarget, let reason = appState.failure(for: failed) {
            problemContent(
                title: appState.engine(failed)?.active == true
                    ? "The last \(appState.targetName(failed)) change did not apply"
                    : "Could not switch to \(appState.targetName(failed))",
                detail: reason,
                onDismiss: { appState.dismissFailure(for: failed) },
                settings: .transcription
            )
        } else if !appState.latchedErrorText.isEmpty {
            problemContent(
                title: appState.latchedErrorText,
                detail: nil,
                onDismiss: { appState.clearLatchedError() },
                settings: nil
            )
        } else {
            readyContent
        }
    }

    /// macOS has not allowed something dictation cannot do without. The button
    /// always brings up the macOS prompt.
    private func permissionContent(_ permission: Permission) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            Image(systemName: permission == .microphone ? "mic.slash" : "keyboard")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.Tone.danger.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Allow \(permission.title)")
                    .font(Theme.Typography.bodyEmphasized)
                Text(appState.awaitingPermissionKind == permission.rawValue
                    ? "Turn on Local Whisper in the window macOS opened."
                    : permission.need)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Allow…") { appState.requestPermission(permission.rawValue) }
                    .buttonStyle(.inkPrimary)
                    .controlSize(.small)
            }
            Spacer(minLength: 0)
        }
    }

    private var readyContent: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(readyTitle)
                .font(Theme.Typography.plex(17, .light, .title3))
                .lineLimit(2)
            HStack(spacing: 5) {
                Text("Double-tap")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
                ForEach(Array(KeyboardGlyph.triggerTokens(for: appState.config.hotkey.key).enumerated()), id: \.offset) { _, token in
                    KeyCap(label: token)
                }
                Text("to dictate")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Double-tap \(KeyboardGlyph.triggerName(for: appState.config.hotkey.key)) to dictate")
            if let detail = appState.idleStatusDetail {
                Text(detail)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let host = appState.offDeviceHost {
                RemoteAudioMarker(text: "Recordings go to \(host)")
            }
        }
    }

    private var readyTitle: String {
        guard let engine = appState.activeEngine else { return "Ready to dictate" }
        if engine.hasUnusableModel { return "\(engine.name) needs a valid model" }
        if !engine.isReadyToUse {
            return engine.isRemote ? "\(engine.name) is not set up" : "\(engine.name) needs its model"
        }
        return "Ready to dictate"
    }

    private func downloadContent(_ download: DownloadProgress) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs + 2) {
            HStack(spacing: Theme.Spacing.s) {
                Text(appState.targetName(download.target))
                    .font(Theme.Typography.bodyEmphasized)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if download.canCancel {
                    Button("Cancel") { appState.cancelDownload(download.target) }
                        .buttonStyle(.ink)
                        .controlSize(.small)
                        .help("Stop this download and keep the current engine.")
                }
            }
            DownloadProgressBar(
                progress: download,
                subject: appState.targetName(download.target),
                showsBytes: download.target != "apple_speech"
            )
            if !AppState.voiceTargets.contains(download.target) {
                Text("Dictation keeps using the current engine until this is ready.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
            }
        }
    }

    /// The engine in use cannot transcribe. The fix is one button away: the
    /// service retries (or downloads) when asked to switch to the same engine.
    private func engineProblemContent(_ problem: String) -> some View {
        let engine = appState.activeEngine
        let needsDownload = engine.map { !$0.downloaded && $0.serviceDownloads } ?? false
        let large = engine.flatMap { appState.downloadConsent(engineID: $0.id, name: $0.name, sizeBytes: $0.downloadSizeBytes) } != nil
        return HStack(alignment: .top, spacing: Theme.Spacing.m) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.Tone.danger.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(engine?.name ?? "The speech engine") cannot transcribe")
                    .font(Theme.Typography.bodyEmphasized)
                    .fixedSize(horizontal: false, vertical: true)
                Text(problem)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Theme.Spacing.s) {
                    if needsDownload && large {
                        // Big downloads confirm size and free space in Settings.
                        Button("Download…") { onOpenSettings(.transcription) }
                            .buttonStyle(.inkPrimary)
                            .controlSize(.small)
                    } else {
                        Button(needsDownload ? "Download" : "Try again") { appState.retryActiveEngine() }
                            .buttonStyle(.inkPrimary)
                            .controlSize(.small)
                            .disabled(!appState.canStartEngineChange)
                    }
                    Button("Open Settings") { onOpenSettings(.transcription) }
                        .buttonStyle(.inkLink)
                        .controlSize(.small)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func busyContent(title: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            InkSpinner()
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.Typography.bodyEmphasized)
                    .lineLimit(2)
                Text(appState.idleStatusDetail ?? "Dictation keeps using the current engine until this is ready.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func problemContent(title: String, detail: String?, onDismiss: @escaping () -> Void, settings: SettingsSection?) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.Tone.danger.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.Typography.bodyEmphasized)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.TextColor.secondary)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let settings {
                    Button("Open Settings") { onOpenSettings(settings) }
                        .buttonStyle(.inkLink)
                        .controlSize(.small)
                        .padding(.top, 3)
                }
            }
            .accessibilityElement(children: .contain)
            Spacer(minLength: 0)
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

}

// MARK: - Live voice

/// The recording, the wait and the result, drawn by one voice: the wave runs
/// above its words, then the cursor steps beside the result.
private struct LiveVoice: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let metrics = VoiceMetrics(width: 272, wordsWidth: 236, height: 40)

    private var phase: VoicePhase { VoicePhase(appState.phase) }
    private var hasResult: Bool { phase == .done || phase == .failed }

    var body: some View {
        let layout = hasResult
            ? AnyLayout(HStackLayout(alignment: .center, spacing: Theme.Spacing.m))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        layout {
            VoiceView(phase: phase, rms: appState.rmsLevel, metrics: Self.metrics, opensFromCursor: true)
                .frame(width: Self.metrics.extent(in: phase), alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(label)
                        .font(hasResult ? Theme.Typography.headline : Theme.Typography.captionEmphasized)
                        .foregroundStyle(hasResult ? Theme.TextColor.primary : Theme.TextColor.secondary)
                        .lineLimit(hasResult ? 3 : 2)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                    Spacer(minLength: Theme.Spacing.s)
                    if phase == .recording {
                        Text(formattedDuration)
                            .font(Theme.Typography.mono)
                            .numericTransition(reduceMotion)
                            .animation(.easeOut(duration: 0.2), value: formattedDuration)
                            .accessibilityLabel("Recording, \(Int(appState.durationSeconds)) seconds")
                    }
                }
                if let host = appState.offDeviceHost, phase == .recording || phase == .transcribing {
                    RemoteAudioMarker(text: phase == .recording ? "Sent to \(host) when you stop" : "Sending audio to \(host)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .motion(Theme.Motion.page, value: appState.phase)
    }

    private var label: String {
        switch appState.phase {
        case .idle:       return ""
        case .recording:  return "Listening"
        case .processing: return appState.statusText.isEmpty ? "Transcribing…" : appState.statusText
        case .speaking:   return appState.statusText.isEmpty ? "Speaking…" : appState.statusText
        case .done:       return appState.doneStatusText.isEmpty ? "Copied!" : appState.doneStatusText
        case .error:      return errorLabel
        }
    }

    private var errorLabel: String {
        let latched = appState.latchedErrorText
        if !latched.isEmpty { return latched }
        let status = appState.statusText
        return status.isEmpty ? "Something went wrong." : status
    }

    private var formattedDuration: String {
        let total = Int(appState.durationSeconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}

// MARK: - Off-device marker

/// Small, quiet reminder that recordings leave this Mac with the current engine.
struct RemoteAudioMarker: View {
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.up.forward.circle")
                .font(.system(size: 10, weight: .medium))
                .accessibilityHidden(true)
            Text(text)
                .font(Theme.Typography.caption)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(Theme.TextColor.secondary)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Picker row

private struct PanelPickerRow<Control: View>: View {
    let icon: String
    let title: String
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.TextColor.secondary)
                .frame(width: 16)
                .accessibilityHidden(true)
            // The title keeps its width. A long control title ("Model library
            // (Whisper large-v3 turbo)") used to squeeze it into one or two
            // letters per line; now the control gives way and truncates.
            Text(title)
                .font(Theme.Typography.body)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
                .accessibilityHidden(true)
            Spacer(minLength: Theme.Spacing.s)
            control()
        }
        .padding(.vertical, 3)
    }
}

// MARK: - Recent transcription row

private struct RecentRow: View {
    let entry: HistoryEntry
    let copied: Bool
    let onCopy: () -> Void
    var onReveal: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var rowShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
    }

    var body: some View {
        HStack(spacing: 2) {
            Button(action: onCopy) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                    // "Yesterday" is wider than the column; shrink it a
                    // little instead of breaking it into "Yester-" / "day".
                    Text(timeAgo(entry.timestamp))
                        .font(Theme.Typography.monoSmall)
                        .foregroundStyle(Theme.TextColor.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(width: 58, alignment: .leading)
                    Text(truncated(entry.text, limit: 64))
                        .font(Theme.Typography.body)
                        .foregroundStyle(Theme.TextColor.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    if hovering, !copied {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.TextColor.secondary)
                            .accessibilityHidden(true)
                            .transition(.opacity)
                    }
                }
                .opacity(copied ? 0.3 : 1)
                .padding(.horizontal, Theme.Spacing.s + 2)
                .padding(.vertical, 6)
            }
            .buttonStyle(PressableStyle(scale: 0.985))
            .help("Click to copy this transcription.")
            .accessibilityLabel("Copy transcription from \(timeAgo(entry.timestamp)): \(truncated(entry.text, limit: 64))")

            // A real button next to the row, so keyboard and VoiceOver reach it.
            if let onReveal {
                Button(action: onReveal) {
                    Image(systemName: "waveform")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.TextColor.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(hovering ? 1 : 0.55)
                .help("Show the audio recording in Finder.")
                .accessibilityLabel("Show audio from \(timeAgo(entry.timestamp)) in Finder")
                .padding(.trailing, 4)
            }
        }
        .background(rowShape.fill(hovering ? Theme.Surface.hover : Color.clear))
        // The confirmation slides over the row's end and leaves again.
        .overlay(alignment: .trailing) {
            if copied {
                HStack(spacing: 6) {
                    CheckMarkDrawn()
                    Text("Copied").font(Theme.Typography.captionEmphasized)
                }
                .foregroundStyle(Theme.Brand.onAccent)
                .padding(.horizontal, 11)
                .frame(maxHeight: .infinity)
                .background(Theme.Brand.accent, in: rowShape)
                .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                .accessibilityHidden(true)
            }
        }
        .clipShape(rowShape)
        .padding(.horizontal, Theme.Spacing.s)
        .onHover { hovering = $0 }
        .animation(Theme.Motion.hover, value: hovering)
        .animation(.spring(response: 0.36, dampingFraction: 0.82), value: copied)
    }

    private static let dateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.setLocalizedDateFormatFromTemplate("MMM d")
        return fmt
    }()

    private func timeAgo(_ timestamp: Double) -> String {
        let elapsed = Date().timeIntervalSince1970 - timestamp
        if elapsed < 60 { return "\(max(0, Int(elapsed)))s ago" }
        if elapsed < 3600 { return "\(Int(elapsed / 60))m ago" }
        if elapsed < 86400 { return "\(Int(elapsed / 3600))h ago" }
        if elapsed < 172800 { return "Yesterday" }
        if elapsed < 2592000 { return "\(Int(elapsed / 86400))d ago" }
        return Self.dateFormatter.string(from: Date(timeIntervalSince1970: timestamp))
    }

    private func truncated(_ s: String, limit: Int) -> String {
        let collapsed = s.replacingOccurrences(of: "\n", with: " ")
        if collapsed.count <= limit { return collapsed }
        return collapsed.prefix(limit).trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// A check that draws itself when it appears.
struct CheckMarkDrawn: View {
    var lineWidth: CGFloat = 1.8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        CheckShape()
            .trim(from: 0, to: drawn || reduceMotion ? 1 : 0)
            .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            .frame(width: 9, height: 8)
            .onAppear { withAnimation(.easeOut(duration: 0.28).delay(0.1)) { drawn = true } }
            .accessibilityHidden(true)
    }
}

// MARK: - Footer icon button

private struct FooterIconButton: View {
    let icon: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 12, height: 14)
        }
        .buttonStyle(.inkQuiet)
        .controlSize(.small)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Full-width hairline divider

private struct PanelDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.Surface.divider)
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

/// The panel's ground lets a little of the menu bar window through, so the
/// two read as one surface.
private struct PanelGround: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Theme.Surface.window
            .opacity(reduceTransparency ? 1 : 0.93)
            .ignoresSafeArea()
    }
}
