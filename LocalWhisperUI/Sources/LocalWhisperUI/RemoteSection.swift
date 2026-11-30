import SwiftUI

// MARK: - Remote server presets
//
// Ready-made addresses for common services. The model list is a starting
// point: "Check connection" replaces it with what the server really offers.

struct RemotePreset: Identifiable, Sendable {
    let id: String
    let name: String
    let baseUrl: String
    let models: [String]
    let keyHint: String

    static let custom = RemotePreset(
        id: "custom",
        name: "My own server",
        baseUrl: "",
        models: [],
        keyHint: "Only if your server asks for one"
    )

    static let all: [RemotePreset] = [
        RemotePreset(
            id: "openai",
            name: "OpenAI",
            baseUrl: "https://api.openai.com/v1",
            models: ["gpt-transcribe"],
            keyHint: "Starts with sk-"
        ),
        RemotePreset(
            id: "groq",
            name: "Groq",
            baseUrl: "https://api.groq.com/openai/v1",
            models: ["whisper-large-v3-turbo", "whisper-large-v3"],
            keyHint: "Starts with gsk_"
        ),
        RemotePreset(
            id: "mistral",
            name: "Mistral",
            baseUrl: "https://api.mistral.ai/v1",
            models: ["voxtral-mini-transcribe-3", "voxtral-small-transcribe-3"],
            keyHint: "From the Mistral console"
        ),
        custom,
    ]

    static func find(_ id: String) -> RemotePreset {
        all.first { $0.id == id } ?? custom
    }
}

// MARK: - Remote server settings

struct RemoteSection: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    @State private var keyInput: String = ""
    @State private var savingKey = false
    @State private var checking = false
    @State private var checkTimeout: Task<Void, Never>? = nil
    @State private var confirmRemoveKey = false
    /// An address change waiting on the "recordings go somewhere new" yes.
    @State private var pendingAddress: PendingAddress? = nil

    private struct PendingAddress {
        let value: String
        /// Set when a Service preset brought the new address.
        var provider: String? = nil
        let consent: RemoteConsent
    }

    private var remote: RemoteConfig { appState.config.remote }

    private var status: EngineStatus? {
        appState.engines.first { $0.id == "remote" }
    }

    private var preset: RemotePreset { RemotePreset.find(remote.provider) }

    private var hasKey: Bool { status?.hasKey == true }

    /// Preset suggestions first, then whatever the server listed.
    private var modelChoices: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for model in preset.models + appState.remoteModels where !model.isEmpty {
            if seen.insert(model).inserted { out.append(model) }
        }
        return out
    }

    var body: some View {
        SettingsCard(
            icon: "network",
            title: "Remote server",
            description: "Use a speech-to-text model hosted on a cloud service or on your own server."
        ) {
            WideRow {
                InlineNotice(kind: privacyKind, text: privacyText)
            }

            SettingRow(
                title: "Service",
                subtitle: "Pick a service, or use your own server that speaks the OpenAI audio API."
            ) {
                Picker("Service", selection: providerBinding) {
                    ForEach(RemotePreset.all) { preset in
                        Text(preset.name).tag(preset.id)
                    }
                }
                .pickerStyle(.menu)
                .fixedSize()
            }

            SettingRow(
                title: "Server address",
                subtitle: addressSubtitle
            ) {
                DeferredTextField(
                    label: "Server address",
                    placeholder: preset.id == "custom" ? "http://192.168.1.20:8000/v1" : preset.baseUrl,
                    initialValue: remote.baseUrl
                ) { value in
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let consent = consentNeeded(forAddress: trimmed) {
                        // The engine is in use: recordings would start going
                        // to a new place without a fresh yes.
                        pendingAddress = PendingAddress(value: trimmed, consent: consent)
                    } else {
                        applyAddress(trimmed)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
            }

            SettingRow(
                title: "API key",
                subtitle: keySubtitle
            ) {
                keyControls
            }

            SettingRow(
                title: "Model",
                subtitle: "The model name exactly as the server expects it."
            ) {
                HStack(spacing: Theme.Spacing.xs) {
                    DeferredTextField(
                        label: "Model",
                        placeholder: "Model name",
                        initialValue: remote.model
                    ) { value in
                        setModel(value)
                    }
                    .textFieldStyle(.roundedBorder)
                    .frame(width: modelChoices.isEmpty ? 280 : 246)

                    if !modelChoices.isEmpty {
                        Menu {
                            ForEach(modelChoices, id: \.self) { model in
                                Button(model) { setModel(model) }
                            }
                        } label: {
                            Image(systemName: "chevron.down.circle")
                        }
                        .menuStyle(.button)
                        .buttonStyle(.borderless)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Choose from this server's models")
                        .accessibilityLabel("Choose a model")
                    }
                }
            }

            SettingRow(
                title: "Language",
                subtitle: "Auto lets the server detect it. Setting it can improve accuracy."
            ) {
                Picker("Language", selection: Binding(
                    get: { remote.language },
                    set: { value in
                        appState.config.remote.language = value
                        appState.ipcClient?.sendConfigUpdate(section: "remote", key: "language", value: value)
                    }
                )) {
                    Section("Auto") {
                        Text("Detect from audio").tag("auto")
                    }
                    Section("Common") {
                        Text("English").tag("en")
                        Text("Spanish").tag("es")
                        Text("French").tag("fr")
                        Text("German").tag("de")
                        Text("Portuguese").tag("pt")
                        Text("Italian").tag("it")
                    }
                    Section("Other") {
                        Text("Persian").tag("fa")
                        Text("Arabic").tag("ar")
                        Text("Chinese").tag("zh")
                        Text("Japanese").tag("ja")
                        Text("Korean").tag("ko")
                        Text("Russian").tag("ru")
                        Text("Turkish").tag("tr")
                        Text("Dutch").tag("nl")
                        Text("Hindi").tag("hi")
                    }
                    if !Self.knownLanguages.contains(remote.language) {
                        Section("Current") {
                            Text(remote.language).tag(remote.language)
                        }
                    }
                }
                .pickerStyle(.menu)
                .fixedSize()
            }

            WideRow {
                HStack(alignment: .center, spacing: Theme.Spacing.s) {
                    Button {
                        runCheck()
                    } label: {
                        if checking {
                            HStack(spacing: Theme.Spacing.xs + 2) {
                                ProgressView().controlSize(.small)
                                Text("Checking…")
                            }
                        } else {
                            Text("Check connection")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(checking || remote.baseUrl.isEmpty || appState.connectionState != .connected)

                    if let result = appState.remoteTestResult, !checking {
                        Image(systemName: result.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle((result.ok ? Theme.Tone.success : Theme.Tone.danger).color(for: colorScheme))
                            .accessibilityHidden(true)
                        Text(result.message)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Theme.TextColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    Spacer(minLength: 0)
                }
            }

            WideRow {
                DisclosureGroup("Advanced") {
                    VStack(spacing: 0) {
                        ToggleRow(
                            title: "Send Vocabulary spellings",
                            subtitle: "Pass your enabled Vocabulary spellings to the server as hints.",
                            isOn: remote.useVocabulary
                        ) { value in
                            appState.config.remote.useVocabulary = value
                            appState.ipcClient?.sendConfigUpdate(section: "remote", key: "use_vocabulary", value: value)
                        }

                        SettingRow(
                            title: "Spelling hints",
                            subtitle: "Names and terms the model should spell your way. Optional."
                        ) {
                            DeferredTextField(
                                label: "Spelling hints",
                                placeholder: "Kubernetes, Zürich, …",
                                initialValue: remote.prompt
                            ) { value in
                                appState.config.remote.prompt = value
                                appState.ipcClient?.sendConfigUpdate(section: "remote", key: "prompt", value: value)
                            }
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 280)
                        }

                        SettingRow(
                            title: "Timeout",
                            subtitle: "How long to wait for the server to answer one request."
                        ) {
                            StepperRowControl(
                                value: remote.timeout,
                                range: 10...3600,
                                step: 10,
                                display: "\(remote.timeout)s"
                            ) { value in
                                appState.config.remote.timeout = value
                                appState.ipcClient?.sendConfigUpdate(section: "remote", key: "timeout", value: value)
                            }
                        }

                        SettingRow(
                            title: "Upload limit",
                            subtitle: "The largest file the server accepts. Longer recordings are split at a pause."
                        ) {
                            StepperRowControl(
                                value: remote.maxUploadMb,
                                range: 1...2000,
                                step: 1,
                                display: "\(remote.maxUploadMb) MB"
                            ) { value in
                                appState.config.remote.maxUploadMb = value
                                appState.ipcClient?.sendConfigUpdate(section: "remote", key: "max_upload_mb", value: value)
                            }
                        }

                        SettingRow(
                            title: "Longest request",
                            subtitle: "The most audio sent in one request. Off uses only the upload limit."
                        ) {
                            StepperRowControl(
                                value: remote.maxChunkSeconds,
                                range: 0...7200,
                                step: 60,
                                display: remote.maxChunkSeconds == 0 ? "Off" : "\(remote.maxChunkSeconds / 60) min"
                            ) { value in
                                appState.config.remote.maxChunkSeconds = value
                                appState.ipcClient?.sendConfigUpdate(section: "remote", key: "max_chunk_seconds", value: value)
                            }
                        }
                    }
                    .padding(.top, Theme.Spacing.xs)
                }
                .font(Theme.Typography.bodyEmphasized)
            }
        }
        .onChange(of: appState.remoteTestResult) { _, _ in
            checkTimeout?.cancel()
            checking = false
        }
        .onChange(of: appState.remoteKeyResult) { _, result in
            savingKey = false
            if result?.ok == true { keyInput = "" }
        }
        .onChange(of: appState.connectionState) { _, state in
            if state != .connected {
                checkTimeout?.cancel()
                checking = false
                savingKey = false
            }
        }
        .confirmationDialog(
            "Remove the saved API key?",
            isPresented: $confirmRemoveKey,
            titleVisibility: .visible
        ) {
            Button("Remove key", role: .destructive) {
                appState.remoteKeyResult = nil
                appState.ipcClient?.sendRemoteClearKey()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The key for \(status?.host ?? "this server") is deleted from the Keychain. The server will reject requests until you add a key again.")
        }
        .confirmationDialog(
            pendingAddress?.consent.title ?? "",
            isPresented: Binding(
                get: { pendingAddress != nil },
                set: { if !$0 { pendingAddress = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Use this address") {
                if let pending = pendingAddress {
                    if let provider = pending.provider {
                        applyProvider(RemotePreset.find(provider))
                    } else {
                        applyAddress(pending.value)
                    }
                }
                pendingAddress = nil
            }
            Button("Cancel", role: .cancel) { pendingAddress = nil }
        } message: {
            Text("The remote server is in use, so the next recording goes to the new address. " + (pendingAddress?.consent.message ?? ""))
        }
    }

    // MARK: - API key controls

    @ViewBuilder
    private var keyControls: some View {
        VStack(alignment: .trailing, spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.xs) {
                SecureField(
                    "API key",
                    text: $keyInput,
                    prompt: Text(hasKey ? "Replace saved key" : "Paste key").foregroundStyle(Theme.TextColor.tertiary)
                )
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: hasKey ? 168 : 214)
                .onSubmit { saveKey() }
                .disabled(remote.baseUrl.isEmpty)
                .accessibilityLabel("API key")

                Button(savingKey ? "Saving…" : "Save") { saveKey() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(savingKey || keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || remote.baseUrl.isEmpty || appState.connectionState != .connected)

                if hasKey {
                    Button(role: .destructive) {
                        confirmRemoveKey = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove the saved key from the Keychain")
                    .accessibilityLabel("Remove saved key")
                }
            }
            if let result = appState.remoteKeyResult, !result.message.isEmpty {
                Text(result.message)
                    .font(Theme.Typography.caption)
                    .foregroundStyle((result.ok ? Theme.Tone.success : Theme.Tone.danger).color)
                    .frame(maxWidth: 280, alignment: .trailing)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Copy

    private var privacyKind: InlineNotice.Kind {
        status?.sendsAudioOffDevice == true ? .warning : .info
    }

    private var privacyText: String {
        guard let status, let host = status.host, !host.isEmpty else {
            return "Local engines keep audio on this Mac. With a remote server, each recording is uploaded to the address you enter here. Nothing is sent until you switch to this engine."
        }
        switch status.location {
        case "internet":
            return "While this engine is in use, each recording is uploaded to \(host) over an encrypted connection. That service's own terms decide how audio is handled. History and cleanup stay on this Mac."
        case "lan":
            return "While this engine is in use, each recording is sent to \(host) on your local network. History and cleanup stay on this Mac."
        default:
            return "\(host) is on this Mac, so audio does not leave it."
        }
    }

    private var addressSubtitle: String {
        if let status, let host = status.host, let label = status.locationLabel {
            return "\(label) · \(host). https:// is required for servers on the internet."
        }
        if !remote.baseUrl.isEmpty, let message = status?.message, status?.host == nil {
            return message
        }
        return preset.id == "custom"
            ? "Your server's OpenAI-compatible address, for example http://192.168.1.20:8000/v1."
            : "For example \(preset.baseUrl)."
    }

    private var keySubtitle: String {
        if remote.baseUrl.isEmpty { return "Enter the server address first." }
        if hasKey {
            return "Saved in the macOS Keychain for \(status?.host ?? "this server"). It is never shown again."
        }
        return "\(preset.keyHint). Stored in the macOS Keychain, not in the config file."
    }

    private static let knownLanguages: Set<String> = [
        "auto", "en", "es", "fr", "de", "pt", "it", "fa", "ar", "zh", "ja", "ko", "ru", "tr", "nl", "hi",
    ]

    // MARK: - Actions

    private var providerBinding: Binding<String> {
        Binding(
            get: { RemotePreset.find(remote.provider).id },
            set: { id in
                let chosen = RemotePreset.find(id)
                if chosen.id != "custom", let consent = consentNeeded(forAddress: chosen.baseUrl) {
                    pendingAddress = PendingAddress(value: chosen.baseUrl, provider: chosen.id, consent: consent)
                    return
                }
                applyProvider(chosen)
            }
        )
    }

    private func applyProvider(_ chosen: RemotePreset) {
        appState.config.remote.provider = chosen.id
        appState.ipcClient?.sendConfigUpdate(section: "remote", key: "provider", value: chosen.id)
        appState.remoteTestResult = nil
        appState.remoteKeyResult = nil
        appState.remoteModels = []
        guard chosen.id != "custom" else { return }
        appState.config.remote.baseUrl = chosen.baseUrl
        appState.ipcClient?.sendConfigUpdate(section: "remote", key: "base_url", value: chosen.baseUrl)
        if let first = chosen.models.first, !chosen.models.contains(remote.model) {
            setModel(first)
        }
    }

    /// A consent is needed when the remote engine is in use and the new
    /// address sends audio off this Mac to a different host.
    private func consentNeeded(forAddress value: String) -> RemoteConsent? {
        guard status?.active == true, !value.isEmpty,
              let host = URL(string: value)?.host(percentEncoded: false)?.lowercased(), !host.isEmpty else { return nil }
        let place = HostRule.place(of: host)
        guard place != .thisMac, host != status?.host?.lowercased() else { return nil }
        return RemoteConsent(engineID: "remote", host: host, location: place == .localNetwork ? "lan" : "internet")
    }

    private func applyAddress(_ trimmed: String) {
        appState.config.remote.baseUrl = trimmed
        // A hand-edited address no longer matches a preset.
        if preset.id != "custom", trimmed != preset.baseUrl {
            appState.config.remote.provider = "custom"
            appState.ipcClient?.sendConfigUpdate(section: "remote", key: "provider", value: "custom")
        }
        appState.ipcClient?.sendConfigUpdate(section: "remote", key: "base_url", value: trimmed)
        appState.remoteTestResult = nil
        appState.remoteModels = []
    }

    private func setModel(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        appState.config.remote.model = trimmed
        appState.ipcClient?.sendConfigUpdate(section: "remote", key: "model", value: trimmed)
        appState.remoteTestResult = nil
    }

    private func saveKey() {
        let key = keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !savingKey else { return }
        savingKey = true
        appState.remoteKeyResult = nil
        appState.remoteTestResult = nil
        appState.ipcClient?.sendRemoteSetKey(key)
    }

    private func runCheck() {
        checking = true
        appState.remoteTestResult = nil
        appState.ipcClient?.sendRemoteTest()
        checkTimeout?.cancel()
        checkTimeout = Task { @MainActor in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, checking else { return }
            checking = false
            appState.remoteTestResult = RemoteResult(
                action: "test",
                ok: false,
                message: "The check did not finish. Try again.",
                models: []
            )
        }
    }
}
