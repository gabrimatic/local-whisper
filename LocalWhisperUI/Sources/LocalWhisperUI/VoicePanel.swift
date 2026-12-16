import SwiftUI
import AppKit

// MARK: - Voice & Speech panel

struct VoicePanel: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        PanelScaffold(
            title: "Voice",
            subtitle: "Read text aloud and speak punctuation while dictating."
        ) {
            ttsCard
            // Only Kokoro takes another model from a setting.
            if appState.config.tts.enabled && appState.config.tts.provider == "kokoro" {
                ttsAdvancedCard
            }
            dictationCard
        }
    }

    // MARK: - TTS

    private var ttsCard: some View {
        SettingsCard(
            icon: "speaker.wave.2.fill",
            title: "Text to speech",
            description: "Runs on this Mac after a one-time download of the voice model you pick."
        ) {
            ToggleRow(
                title: "Read selected text aloud",
                subtitle: "Press the speak shortcut in any app to hear the selection. Press it again to stop.",
                isOn: appState.config.tts.enabled
            ) { v in
                appState.config.tts.enabled = v
                appState.ipcClient?.sendConfigUpdate(section: "tts", key: "enabled", value: v)
            }

            SettingRow(
                title: "Voice model",
                subtitle: voiceModelSubtitle
            ) {
                Picker("Voice model", selection: Binding(
                    get: { appState.config.tts.provider },
                    set: { v in
                        appState.config.tts.provider = v
                        appState.ipcClient?.sendConfigUpdate(section: "tts", key: "provider", value: v)
                    }
                )) {
                    Text("Kokoro").tag("kokoro")
                    Text("Phonon").tag("phonon")
                    Text("Ming-3.0").tag("ming")
                }
                .pickerStyle(.menu)
                .fixedSize()
            }

            WideRow {
                voiceModelStatus
            }

            if let progress = voiceProgress {
                WideRow {
                    HStack(alignment: .top, spacing: Theme.Spacing.s) {
                        DownloadProgressBar(progress: progress, subject: "\(appState.activeVoiceModelName) voice")
                        if progress.isActive && progress.canCancel {
                            Button("Cancel") { appState.cancelDownload(appState.activeVoiceTarget) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("Stop this download. Read aloud stays on and tries again next time.")
                        }
                    }
                }
            }

            if let failure = appState.failure(for: appState.activeVoiceTarget), voiceProgress?.isActive != true {
                WideRow {
                    FailureNotice(
                        title: voiceFailureTitle,
                        reason: failure,
                        retryLabel: "Try again",
                        retryDisabled: appState.connectionState != .connected || !appState.config.tts.enabled,
                        onRetry: { appState.retryVoiceDownload() },
                        onDismiss: { appState.dismissFailure(for: appState.activeVoiceTarget) }
                    )
                }
            }

            // The recorder stays visible even while TTS is off: the combo
            // still reserves its slot in the conflict map, and freeing it
            // must not require enabling TTS (which starts a model download).
            WideRow {
                ShortcutRecorderField(
                    title: "Speak shortcut",
                    description: appState.config.tts.enabled
                        ? "Reads the current selection aloud; press again to stop."
                        : "Active once Read aloud is on. Recorded now so other shortcuts can't take it.",
                    icon: "speaker.wave.2.fill",
                    tint: Theme.Brand.sky,
                    value: appState.config.tts.speakShortcut,
                    defaultValue: "alt+t",
                    conflicts: ttsConflicts,
                    blockedKeys: blockedTriggerKeys,
                    onCommit: { v in
                        appState.config.tts.speakShortcut = v
                        appState.ipcClient?.sendConfigUpdate(section: "tts", key: "speak_shortcut", value: v)
                    }
                )
            }

            if appState.config.tts.enabled {
                SettingRow(title: "Voice") {
                    switch appState.config.tts.provider {
                    case "phonon":
                        Picker("Voice", selection: Binding(
                            get: { appState.config.phononTts.voice },
                            set: { v in
                                appState.config.phononTts.voice = v
                                appState.ipcClient?.sendConfigUpdate(section: "phonon_tts", key: "voice", value: v)
                            }
                        )) {
                            ForEach(Self.phononVoiceGroups, id: \.title) { group in
                                Section(group.title) {
                                    ForEach(group.voices, id: \.self) { Text($0).tag($0) }
                                }
                            }
                        }
                        .pickerStyle(.menu)
                        .fixedSize()
                    case "ming":
                        Picker("Voice", selection: Binding(
                            get: { appState.config.mingTts.voice },
                            set: { v in
                                appState.config.mingTts.voice = v
                                appState.ipcClient?.sendConfigUpdate(section: "ming_tts", key: "voice", value: v)
                            }
                        )) {
                            Section("American") {
                                Text("Emma").tag("US_Emma")
                                Text("James").tag("US_James")
                                Text("Stella").tag("US_Stella")
                            }
                            Section("British") {
                                Text("Charlotte").tag("UK_Charlotte")
                                Text("George").tag("UK_George")
                            }
                        }
                        .pickerStyle(.menu)
                        .fixedSize()
                    default:
                        Picker("Voice", selection: Binding(
                            get: { appState.config.kokoroTts.voice },
                            set: { v in
                                appState.config.kokoroTts.voice = v
                                appState.ipcClient?.sendConfigUpdate(section: "kokoro_tts", key: "voice", value: v)
                            }
                        )) {
                            Section("American female") {
                                Text("Heart").tag("af_heart")
                                Text("Bella").tag("af_bella")
                                Text("Nova").tag("af_nova")
                                Text("Sky").tag("af_sky")
                                Text("Sarah").tag("af_sarah")
                                Text("Nicole").tag("af_nicole")
                            }
                            Section("American male") {
                                Text("Adam").tag("am_adam")
                                Text("Echo").tag("am_echo")
                                Text("Eric").tag("am_eric")
                                Text("Liam").tag("am_liam")
                            }
                            Section("British female") {
                                Text("Alice").tag("bf_alice")
                                Text("Emma").tag("bf_emma")
                            }
                            Section("British male") {
                                Text("Daniel").tag("bm_daniel")
                                Text("George").tag("bm_george")
                            }
                        }
                        .pickerStyle(.menu)
                        .fixedSize()
                    }
                }
            }
        }
    }

    // MARK: Voice model state

    /// Phonon's English voices, as its voice catalog groups them.
    private static let phononVoiceGroups: [(title: String, voices: [String])] = [
        ("American female", ["Zoey", "Juniper", "Everly", "Harper", "Hadley", "Delia", "Marlowe", "Brooklyn"]),
        ("American male", ["Easton", "Micah", "Trevor", "Russell", "Preston", "Miles", "Sterling"]),
        ("British female", ["Maeve", "Freya", "Pippa", "Elodie-Rose", "Imogen", "Lottie", "Bryony", "Tilly"]),
        ("British male", ["Alfie", "Hugh", "Edwin", "Spencer", "Toby", "Teddy", "Reuben"]),
        ("Characters", ["Captain Silas Blackwater", "Morwenna of the Deep", "Old Mortlake", "Azgorath",
                        "Fennick the Young Elf", "The Thing Under the Stairs", "Vyrmathrax the Ancient",
                        "Grub the Ogre", "Master Aldric", "The Snow Queen", "Sir Bramwell", "Fairy Godmother"]),
    ]

    private var voiceModelSubtitle: String {
        switch appState.config.tts.provider {
        case "phonon": return "English. Starts speaking at once and is the lightest. Fixed speed."
        case "ming":   return "The most natural voice. A 3 GB download. Fixed speed."
        default:       return "Many languages and an adjustable speed."
        }
    }

    private var voiceStatus: VoiceModelStatus? { appState.activeVoiceStatus }

    /// Where the voice's files are, as the service reports it.
    private var voiceCacheDir: String? {
        voiceStatus?.cacheDir.flatMap { $0.isEmpty ? nil : $0 }
    }

    private var voiceDownloaded: Bool {
        voiceStatus?.downloaded == true
    }

    private var voiceProgress: DownloadProgress? {
        guard let progress = appState.downloadStates[appState.activeVoiceTarget], !progress.isFailed else { return nil }
        return progress
    }

    private var voiceFailureTitle: String {
        appState.downloadStates[appState.activeVoiceTarget]?.failedWhileLoading == true
            ? "Could not load the \(appState.activeVoiceModelName) voice"
            : "\(appState.activeVoiceModelName) voice download failed"
    }

    @ViewBuilder
    private var voiceModelStatus: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            if voiceStatus == nil {
                Text("The voice's status appears once the background service is connected.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
            } else if voiceDownloaded {
                HStack(spacing: 4) {
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(voiceFilesText)
                        .font(Theme.Typography.caption)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    if let dir = voiceCacheDir, FileManager.default.fileExists(atPath: dir) {
                        Button {
                            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: dir)
                        } label: {
                            Image(systemName: "folder").font(.system(size: 11))
                        }
                        .buttonStyle(.borderless)
                        .help("Show in Finder")
                        .accessibilityLabel("Show \(appState.activeVoiceModelName) voice files in Finder")
                    }
                }
                .foregroundStyle(Theme.TextColor.secondary)
            } else {
                InlineNotice(kind: .info, text: voiceMissingText)
            }
            if let message = voiceStatus?.message, !message.isEmpty {
                Text(message)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(voiceStatus?.downloadStatus == "invalid"
                        || voiceStatus?.downloadStatus == "folder_missing"
                        ? Theme.Tone.warning.color : Theme.TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var voiceFilesText: String {
        var line = "On this Mac"
        if let mb = voiceStatus?.sizeMb, mb > 0 { line += ", uses \(Format.megabytes(mb))" }
        if let dir = voiceCacheDir {
            line += voiceStatus?.source == "folder" ? " · Your folder: \(Format.path(dir))" : " · Files: \(Format.path(dir))"
        }
        return line
    }

    private var voiceMissingText: String {
        if voiceStatus?.canDownload == false {
            return "The voice model is not available yet. Check the model below."
        }
        let size = appState.voiceDownloadSizeText
        let name = appState.activeVoiceModelName
        return appState.config.tts.enabled
            ? "The \(name) voice is not on this Mac yet. It downloads \(size) to this Mac."
            : "Turning this on downloads the \(name) voice, \(size), to this Mac."
    }

    private var ttsConflicts: [String: String] {
        var map: [String: String] = [:]
        let bindings: [(String, String)] = [
            (appState.config.shortcuts.proofread, "Proofread"),
            (appState.config.shortcuts.rewrite, "Rewrite"),
            (appState.config.shortcuts.promptEngineer, "Prompt engineer"),
        ]
        for (combo, owner) in bindings where !combo.isEmpty {
            map[combo] = owner
        }
        return map
    }

    private var blockedTriggerKeys: [String: String] {
        let trigger = appState.config.hotkey.key
        guard ShortcutSpec.functionKeys.contains(trigger) else { return [:] }
        return [trigger: "recording trigger key"]
    }

    private var ttsAdvancedCard: some View {
        SettingsCard(
            icon: "wrench.and.screwdriver",
            title: "Advanced"
        ) {
            SettingRow(
                title: "Model",
                subtitle: ModelFieldCopy.subtitle("mlx-community/Kokoro-82M-bf16") + " A new voice downloads right away, with progress above."
            ) {
                DeferredTextField(label: "Model", placeholder: "mlx-community/Kokoro-82M-bf16", initialValue: appState.config.kokoroTts.model) { v in
                    let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    appState.config.kokoroTts.model = trimmed
                    appState.commitModelField(section: "kokoro_tts", key: "model", value: trimmed)
                }
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
            }

            FieldErrorRow(section: "kokoro_tts", key: "model")
        }
    }

    // MARK: - Dictation commands

    private var dictationCard: some View {
        SettingsCard(
            icon: "text.cursor",
            title: "Dictation commands",
            description: "Voice phrases that turn into punctuation, whitespace, or text edits."
        ) {
            ToggleRow(
                title: "Speak punctuation and whitespace",
                subtitle: "Replaces phrases like \"new line\" or \"period\" with the literal character before grammar runs.",
                isOn: appState.config.dictation.enabled
            ) { v in
                appState.config.dictation.enabled = v
                appState.ipcClient?.sendConfigUpdate(section: "dictation", key: "enabled", value: v)
            }

            // Filler stripping runs inside the dictation-commands pass, so it
            // is honestly disabled when the master toggle is off instead of
            // pretending to be active.
            ToggleRow(
                title: "Remove speech fillers (um, uh, er…)",
                subtitle: appState.config.dictation.enabled
                    ? "Removes uh, umm and hmm in any language, and um, er, ah and oh between pauses in English. Nothing next to a number is removed."
                    : "Requires \"Speak punctuation and whitespace\" to be on.",
                isOn: appState.config.dictation.stripFillers
            ) { v in
                appState.config.dictation.stripFillers = v
                appState.ipcClient?.sendConfigUpdate(section: "dictation", key: "strip_fillers", value: v)
            }
            .disabled(!appState.config.dictation.enabled)
            .opacity(appState.config.dictation.enabled ? 1.0 : 0.55)

            if appState.config.dictation.enabled {
                WideRow {
                    DictationCommandsEditor()
                }
            }
        }
    }

}

// MARK: - Dictation commands editor

struct DictationCommandsEditor: View {
    @Environment(AppState.self) private var appState

    @State private var newPhrase: String = ""
    @State private var newReplacement: String = ""
    @State private var showAllDefaults = false
    @State private var testInput: String = ""
    @FocusState private var focusReplacement: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m - 2) {
            commandGrid
            addRow
            testRow
        }
    }

    // MARK: Grid

    private var visibleCommands: [(phrase: String, replacement: String, isCustom: Bool)] {
        let all = appState.config.dictation.effectiveCommands
        if all.isEmpty {
            // Older service that doesn't send defaults yet: show user
            // commands only.
            return appState.config.dictation.commands
                .sorted { $0.key < $1.key }
                .map { (phrase: $0.key, replacement: $0.value, isCustom: true) }
        }
        if showAllDefaults {
            return all
        }
        // Compact view: customs + a handful of representative defaults.
        let highlights: Set<String> = [
            "new line", "new paragraph", "period", "comma",
            "question mark", "open quote", "close quote", "scratch that",
        ]
        return all.filter { $0.isCustom || highlights.contains($0.phrase) }
    }

    private var commandGrid: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Grid(alignment: .leading, horizontalSpacing: Theme.Spacing.l + 2, verticalSpacing: Theme.Spacing.xs + 1) {
                ForEach(visibleCommands, id: \.phrase) { command in
                    GridRow {
                        Text(command.phrase)
                            .font(Theme.Typography.body)
                            .foregroundStyle(command.isCustom ? Color.primary : Theme.TextColor.secondary)
                        KeyCap(label: visualize(command.replacement))
                        HStack(spacing: Theme.Spacing.xs) {
                            if command.isCustom {
                                Text("custom")
                                    .font(Theme.Typography.captionEmphasized)
                                    .foregroundStyle(Theme.Brand.sky)
                                Button {
                                    appState.config.dictation.commands.removeValue(forKey: command.phrase)
                                    appState.ipcClient?.sendDictationCommandRemove(spoken: command.phrase)
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(Theme.Tone.danger.color)
                                        .symbolRenderingMode(.hierarchical)
                                }
                                .buttonStyle(.plain)
                                .help("Remove custom command \"\(command.phrase)\".")
                                .accessibilityLabel("Remove command \(command.phrase)")
                            } else if command.replacement != scratchSentinel {
                                // The scratch sentinel is engine behavior, not
                                // replaceable text — overriding it would just
                                // break "scratch that".
                                Button {
                                    newPhrase = command.phrase
                                    newReplacement = displayEscape(command.replacement)
                                    focusReplacement = true
                                } label: {
                                    Image(systemName: "pencil.circle")
                                        .foregroundStyle(Theme.TextColor.secondary)
                                        .symbolRenderingMode(.hierarchical)
                                }
                                .buttonStyle(.plain)
                                .help("Override the default \"\(command.phrase)\" command.")
                                .accessibilityLabel("Override command \(command.phrase)")
                            }
                        }
                    }
                }
            }

            if !appState.config.dictation.defaults.isEmpty {
                Button(showAllDefaults ? "Show fewer" : "Show all \(appState.config.dictation.effectiveCommands.count) commands") {
                    showAllDefaults.toggle()
                }
                .buttonStyle(.link)
                .font(Theme.Typography.caption)
            }
        }
    }

    // MARK: Add / override row

    private var addRow: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Divider()
            HStack(spacing: Theme.Spacing.s) {
                TextField("Spoken phrase (e.g. next bullet)", text: $newPhrase)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                Image(systemName: "arrow.right")
                    .font(.caption2)
                    .foregroundStyle(Theme.TextColor.tertiary)
                    .accessibilityHidden(true)
                TextField("Replacement", text: $newReplacement)
                    .textFieldStyle(.roundedBorder)
                    .focused($focusReplacement)
                    .autocorrectionDisabled()
                    .onSubmit { commitCommand() }
                Button("Add") { commitCommand() }
                    .buttonStyle(.borderedProminent)
                    .disabled(newPhrase.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text("Overrides a default when the phrase matches. Use \\n for a new line and \\t for a tab. Leave it empty to remove the phrase.")
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.TextColor.secondary)
        }
    }

    // MARK: Tester

    private var testRow: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Divider()
            HStack(spacing: Theme.Spacing.s) {
                TextField("Try it: \"hello comma world period\"", text: $testInput)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .onSubmit { runTest() }
                Button("Test") { runTest() }
                    .disabled(testInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let result = appState.dictationTestResult {
                HStack(alignment: .top, spacing: Theme.Spacing.s) {
                    Text("Out")
                        .font(Theme.Typography.captionEmphasized)
                        .foregroundStyle(Theme.TextColor.secondary)
                    Text(result.output.isEmpty ? "(empty)" : result.output)
                        .font(Theme.Typography.bodyEmphasized)
                        .textSelection(.enabled)
                }
            }
        }
    }

    // MARK: Helpers

    private func commitCommand() {
        let phrase = newPhrase.trimmingCharacters(in: .whitespaces).lowercased()
        guard !phrase.isEmpty else { return }
        let replacement = inputUnescape(newReplacement)
        appState.config.dictation.commands[phrase] = replacement
        appState.ipcClient?.sendDictationCommandAdd(spoken: phrase, replacement: replacement)
        newPhrase = ""
        newReplacement = ""
    }

    private func runTest() {
        let text = testInput.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        appState.ipcClient?.sendDictationTest(text: text)
    }

    /// Typed "\n"/"\t" become real control characters.
    private func inputUnescape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\t", with: "\t")
    }

    /// Real control characters render as typeable escapes in the edit field.
    private func displayEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\t", with: "\\t")
    }

    private var scratchSentinel: String { "__SCRATCH__" }

    private func visualize(_ s: String) -> String {
        if s == scratchSentinel { return "removes last phrase" }
        let mapped = s
            .replacingOccurrences(of: "\n\n", with: "¶¶")
            .replacingOccurrences(of: "\n", with: "¶")
            .replacingOccurrences(of: "\t", with: "→")
        return mapped.isEmpty ? "removed" : mapped
    }
}
