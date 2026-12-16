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
        HStack(spacing: Theme.Spacing.s + 1) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Theme.Brand.accent.opacity(0.14))
                Image(systemName: "waveform")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.Brand.accent)
            }
            .frame(width: 26, height: 26)
            .accessibilityHidden(true)

            Text("Local Whisper")
                .font(Font.system(.body, design: .rounded).weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)

            StatusPill(text: connectionPillText, tone: connectionPillTone)
        }
    }

    private var connectionPillText: String {
        switch appState.connectionState {
        case .connected:    return phasePillText
        case .connecting:   return "Connecting"
        case .disconnected: return "Offline"
        }
    }

    private var phasePillText: String {
        switch appState.phase {
        case .idle:       return appState.activeEngineProblem == nil ? "Ready" : "Needs attention"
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
        case .disconnected: return .warning
        case .connected:
            switch appState.phase {
            case .idle:       return appState.activeEngineProblem == nil ? .success : .warning
            case .recording:  return .danger
            case .processing: return .info
            case .done:       return .success
            case .error:      return .warning
            case .speaking:   return .accent
            }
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
                Text("RECENT")
                    .font(Theme.Typography.captionEmphasized)
                    .kerning(0.8)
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
                Label("Settings…", systemImage: "gearshape.fill")
                    .font(Theme.Typography.bodyEmphasized)
            }
            .buttonStyle(.bordered)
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
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 13, weight: .medium))
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More actions")
            .accessibilityLabel("More actions")

            FooterIconButton(icon: "power", help: "Quit Local Whisper and its background service") {
                appState.ipcClient?.sendAction("quit")
                // Give the async socket write a beat to flush: terminating
                // immediately raced it and could leave the service running
                // headless with no menu bar icon.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    NSApplication.shared.terminate(nil)
                }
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
                        .controlSize(.small)
                        .keyboardShortcut(.cancelAction)
                    Button(confirm) { onFinish(true) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("OK") { onFinish(false) }
                        .buttonStyle(.borderedProminent)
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
        default: return "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        switch gate {
        case .confirmDownload: return Theme.Brand.sky
        default: return Theme.Tone.warning.color
        }
    }
}

// MARK: - Status hero

private struct StatusHero: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onOpenSettings: (SettingsSection?) -> Void

    @State private var rmsHistory: [Double] = Array(repeating: 0, count: 36)

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.m)
            .frame(minHeight: 58)
            .background(Theme.Surface.well, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .strokeBorder(Theme.Surface.stroke, lineWidth: 1)
            )
            .animation(reduceMotion ? nil : Theme.Motion.state, value: appState.phase)
            .onChange(of: appState.rmsLevel) { _, newValue in
                recordRMS(newValue)
            }
            .onChange(of: appState.phase) { _, newPhase in
                if newPhase == .recording { rmsHistory = Array(repeating: 0, count: 36) }
            }
            // Contain, not combine: a combined element swallowed the Start
            // and Cancel buttons for VoiceOver.
            .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var content: some View {
        if appState.connectionState != .connected {
            disconnectedContent
        } else {
            switch appState.phase {
            case .idle:       idleContent
            case .recording:  recordingContent
            case .processing: workingContent(icon: nil, label: appState.statusText.isEmpty ? "Transcribing…" : appState.statusText, sending: true)
            case .speaking:   workingContent(icon: "speaker.wave.2.fill", label: appState.statusText.isEmpty ? "Speaking…" : appState.statusText, sending: false)
            case .done:       doneContent
            case .error:      errorContent
            }
        }
    }

    private var disconnectedContent: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(spacing: Theme.Spacing.m) {
                Image(systemName: "bolt.slash.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.Tone.warning.color)
                    .symbolRenderingMode(.hierarchical)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(appState.connectionState == .connecting ? "Connecting to the service…" : "Service not running")
                        .font(Theme.Typography.bodyEmphasized)
                    Text("Dictation is unavailable until the background service is up.")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if appState.connectionState == .disconnected {
                    Button(appState.serviceStartState == .starting ? "Starting…" : "Start") {
                        appState.startService()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(appState.serviceStartState == .starting)
                }
            }
            if case .failed(let reason) = appState.serviceStartState {
                Text(reason)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.Tone.warning.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Idle

    @ViewBuilder
    private var idleContent: some View {
        if let download = appState.prominentDownload {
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

    private var readyContent: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            Image(systemName: "mic.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.Brand.accent)
                .symbolRenderingMode(.hierarchical)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(readyTitle)
                    .font(Theme.Typography.bodyEmphasized)
                    .lineLimit(2)
                HStack(spacing: 4) {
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
            Spacer(minLength: 0)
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
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(Theme.Brand.sky)
                    .accessibilityHidden(true)
                Text(appState.targetName(download.target))
                    .font(Theme.Typography.bodyEmphasized)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if download.canCancel {
                    Button("Cancel") { appState.cancelDownload(download.target) }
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
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.Tone.warning.color)
                .symbolRenderingMode(.hierarchical)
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
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    } else {
                        Button(needsDownload ? "Download" : "Try again") { appState.retryActiveEngine() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(!appState.canStartEngineChange)
                    }
                    Button("Open Settings") { onOpenSettings(.transcription) }
                        .buttonStyle(.link)
                        .font(Theme.Typography.caption)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func busyContent(title: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            ProgressView()
                .controlSize(.small)
                .accessibilityHidden(true)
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
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.Tone.warning.color)
                .symbolRenderingMode(.hierarchical)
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
                        .buttonStyle(.link)
                        .font(Theme.Typography.caption)
                }
            }
            .accessibilityElement(children: .contain)
            Spacer(minLength: 0)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(.borderless)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        }
    }

    // MARK: Active phases

    private var recordingContent: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.m) {
                Image(systemName: "record.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.Tone.danger.color)
                    .symbolRenderingMode(.hierarchical)
                    .accessibilityHidden(true)
                Text(formattedDuration)
                    .font(Theme.Typography.monoLarge)
                    .monospacedDigit()
                    .numericTransition(reduceMotion)
                    .accessibilityLabel("Recording, \(Int(appState.durationSeconds)) seconds")
                WaveformBars(samples: rmsHistory)
                    .frame(maxWidth: .infinity)
                    .frame(height: 24)
            }
            if let host = appState.offDeviceHost {
                RemoteAudioMarker(text: "Sent to \(host) when you stop")
            }
        }
    }

    private func workingContent(icon: String?, label: String, sending: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.m) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.Brand.accent)
                        .symbolRenderingMode(.hierarchical)
                        .accessibilityHidden(true)
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                }
                Text(label)
                    .font(Theme.Typography.bodyEmphasized)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            if sending, let host = appState.offDeviceHost {
                RemoteAudioMarker(text: "Sending audio to \(host)")
            }
        }
    }

    private var doneContent: some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.Tone.success.color)
                .symbolRenderingMode(.hierarchical)
                .accessibilityHidden(true)
            Text(appState.doneStatusText.isEmpty ? "Copied!" : appState.doneStatusText)
                .font(Theme.Typography.bodyEmphasized)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
    }

    private var errorContent: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.Tone.warning.color)
                .symbolRenderingMode(.hierarchical)
                .accessibilityHidden(true)
            Text(errorLabel)
                .font(Theme.Typography.bodyEmphasized)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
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

    private func recordRMS(_ rms: Double) {
        guard appState.phase == .recording else { return }
        let normalized: Double
        if rms <= 0.001 {
            normalized = 0
        } else {
            normalized = max(0, min(1, log10(rms / 0.001) / 2.5))
        }
        var next = rmsHistory
        next.append(normalized)
        if next.count > 36 { next.removeFirst(next.count - 36) }
        if reduceMotion {
            rmsHistory = next
        } else {
            withAnimation(.smooth(duration: 0.15)) { rmsHistory = next }
        }
    }
}

// MARK: - Off-device marker

/// Small, quiet reminder that recordings leave this Mac with the current engine.
struct RemoteAudioMarker: View {
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.up.forward.circle")
                .font(.system(size: 10, weight: .semibold))
                .accessibilityHidden(true)
            Text(text)
                .font(Theme.Typography.caption)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(Theme.Tone.warning.color)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Waveform bars (menu panel hero)

private struct WaveformBars: View {
    let samples: [Double]

    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .center, spacing: 2) {
                ForEach(Array(samples.enumerated()), id: \.offset) { index, value in
                    Capsule()
                        .fill(Theme.Brand.accent.opacity(0.35 + 0.65 * Double(index) / Double(max(1, samples.count - 1))))
                        .frame(width: 2.5, height: max(2, geo.size.height * CGFloat(value)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .trailing)
        }
        .accessibilityHidden(true)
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
                .font(.system(size: 11, weight: .semibold))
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

    @State private var hovering = false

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
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    if copied {
                        Label("Copied", systemImage: "checkmark")
                            .font(Theme.Typography.captionEmphasized)
                            .foregroundStyle(Theme.Brand.accent)
                            .labelStyle(.titleAndIcon)
                            .transition(.opacity)
                    } else if hovering {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.TextColor.secondary)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, Theme.Spacing.s + 2)
                .padding(.vertical, 5)
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.small))
            }
            .buttonStyle(.plain)
            .help("Click to copy this transcription.")
            .accessibilityLabel("Copy transcription from \(timeAgo(entry.timestamp)): \(truncated(entry.text, limit: 64))")

            // A real button next to the row, so keyboard and VoiceOver reach it.
            if let onReveal {
                Button(action: onReveal) {
                    Image(systemName: "waveform.circle")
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
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                .fill(hovering ? Theme.Surface.hover : Color.clear)
        )
        .padding(.horizontal, Theme.Spacing.s)
        .onHover { hovering = $0 }
        .animation(Theme.Motion.hover, value: hovering)
        .animation(Theme.Motion.hover, value: copied)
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

// MARK: - Footer icon button

private struct FooterIconButton: View {
    let icon: String
    let help: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.TextColor.secondary)
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                        .fill(hovering ? Theme.Surface.hover : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.small))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Theme.Motion.hover, value: hovering)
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
