import SwiftUI
import AppleSpeechCore

// MARK: - Per-engine settings cards
//
// Split out of TranscriptionPanel so the panel can focus on model management.
// Each card owns a single engine's knobs and is rendered by TranscriptionPanel
// below the engine cards, for the active engine only. Parakeet and Qwen3-ASR
// read these settings on every transcription, so nothing here needs a restart.

/// Says what committing a new model id does.
private struct NewModelNote: View {
    var body: some View {
        InlineNotice(kind: .info, text: "A new model downloads first, and dictation keeps working meanwhile.")
    }
}

/// The service refused a committed model id or folder: says why, next to it.
struct FieldErrorRow: View {
    @Environment(AppState.self) private var appState
    let section: String
    let key: String

    var body: some View {
        if let error = appState.fieldError(section: section, key: key) {
            WideRow {
                FailureNotice(
                    title: "Not saved",
                    reason: error,
                    retryLabel: nil,
                    onRetry: nil,
                    onDismiss: { appState.dismissFieldError(section: section, key: key) }
                )
            }
        }
    }
}

/// Shared wording for fields that take a Hugging Face id or a folder.
enum ModelFieldCopy {
    static func subtitle(_ example: String) -> String {
        "A Hugging Face model ID such as \(example), or a folder on this Mac that starts with / or ~."
    }
}

/// Downloaded models of a multi-model engine, each with its own Remove.
struct DownloadedModelsRow: View {
    @Environment(AppState.self) private var appState
    let engineID: String
    let models: [CatalogModel]
    @State private var removalTarget: CatalogModel?

    private var downloaded: [CatalogModel] { models.filter(\.downloaded) }

    private var engineActive: Bool { appState.config.transcription.engine == engineID }

    var body: some View {
        if !downloaded.isEmpty {
            WideRow {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs + 2) {
                    Text("Downloaded models")
                        .font(Theme.Typography.bodyEmphasized)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(downloaded) { model in
                        HStack(spacing: Theme.Spacing.s) {
                            Text(model.name)
                                .font(Theme.Typography.body)
                            if let mb = model.sizeMb, mb > 0 {
                                Text(Format.megabytes(mb))
                                    .font(Theme.Typography.caption)
                                    .foregroundStyle(Theme.TextColor.secondary)
                                    .monospacedDigit()
                            }
                            if inUse(model) {
                                Text("In use")
                                    .font(Theme.Typography.captionEmphasized)
                                    .foregroundStyle(Theme.Brand.accent)
                            }
                            Spacer(minLength: Theme.Spacing.s)
                            if appState.isRemovingModel(engine: engineID, model: model.id) {
                                ProgressView()
                                    .controlSize(.small)
                                    .accessibilityLabel("Removing \(model.name)")
                            } else {
                                Button("Remove", role: .destructive) { removalTarget = model }
                                    .buttonStyle(.borderless)
                                    .foregroundStyle(inUse(model) ? Theme.TextColor.tertiary : Theme.Tone.danger.color)
                                    .controlSize(.small)
                                    .disabled(inUse(model) || appState.connectionState != .connected)
                                    .help(inUse(model)
                                          ? "This model is in use. Switch to another one before removing it."
                                          : "Delete this model's files from this Mac.")
                                    .accessibilityLabel("Remove \(model.name)")
                            }
                        }
                    }
                }
            }
            .confirmationDialog(
                "Remove \(removalTarget?.name ?? "this model")?",
                isPresented: Binding(
                    get: { removalTarget != nil },
                    set: { if !$0 { removalTarget = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) {
                    if let target = removalTarget {
                        appState.requestRemoveModel(engine: engineID, model: target.id)
                    }
                    removalTarget = nil
                }
                Button("Cancel", role: .cancel) { removalTarget = nil }
            } message: {
                Text(removalMessage)
            }
        }
    }

    private func inUse(_ model: CatalogModel) -> Bool {
        engineActive && model.selected
    }

    private var removalMessage: String {
        var line = "It downloads again if you choose it later."
        if let mb = removalTarget?.sizeMb, mb > 0 { line = "Frees \(Format.megabytes(mb)) on this Mac. " + line }
        return line
    }
}

// MARK: - Parakeet-TDT

struct ParakeetSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        SettingsCard(
            icon: "waveform.badge.mic",
            title: "Parakeet-TDT v3 settings",
            description: "Changes apply to the next recording."
        ) {
            SettingRow(
                title: "Model",
                subtitle: ModelFieldCopy.subtitle("mlx-community/parakeet-tdt-0.6b-v3")
            ) {
                DeferredTextField(
                    label: "Model",
                    placeholder: "mlx-community/parakeet-tdt-0.6b-v3",
                    initialValue: appState.config.parakeet.model
                ) { value in
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    appState.config.parakeet.model = trimmed
                    appState.commitModelField(section: "parakeet_v3", key: "model", value: trimmed)
                }
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
            }

            FieldErrorRow(section: "parakeet_v3", key: "model")

            WideRow {
                NewModelNote()
            }

            WideRow {
                DisclosureGroup("Chunking") {
                    VStack(spacing: 0) {
                        SettingRow(
                            title: "Chunk duration",
                            subtitle: "Split long audio into overlapping windows. 0 disables chunking. Default 120s."
                        ) {
                            StepperRowControl(
                                value: Int(appState.config.parakeet.chunkDuration),
                                range: 0...600,
                                step: 15,
                                display: appState.config.parakeet.chunkDuration <= 0 ? "Off" : "\(Int(appState.config.parakeet.chunkDuration))s",
                                displayWidth: 56
                            ) { v in
                                appState.config.parakeet.chunkDuration = Double(v)
                                appState.ipcClient?.sendConfigUpdate(section: "parakeet_v3", key: "chunk_duration", value: Double(v))
                            }
                        }

                        SettingRow(
                            title: "Overlap",
                            subtitle: "Overlap between consecutive chunks. Default 15s."
                        ) {
                            StepperRowControl(
                                value: Int(appState.config.parakeet.overlapDuration),
                                range: 0...60,
                                step: 5,
                                display: "\(Int(appState.config.parakeet.overlapDuration))s",
                                displayWidth: 56
                            ) { v in
                                appState.config.parakeet.overlapDuration = Double(v)
                                appState.ipcClient?.sendConfigUpdate(section: "parakeet_v3", key: "overlap_duration", value: Double(v))
                            }
                        }
                    }
                    .padding(.top, Theme.Spacing.xs)
                }
                .font(Theme.Typography.bodyEmphasized)
            }

            WideRow {
                DisclosureGroup("Decoding") {
                    VStack(spacing: 0) {
                        SettingRow(
                            title: "Strategy",
                            subtitle: "Greedy picks the top token at each step. Beam explores multiple hypotheses."
                        ) {
                            Picker("Strategy", selection: Binding(
                                get: { appState.config.parakeet.decoding },
                                set: { v in
                                    appState.config.parakeet.decoding = v
                                    appState.ipcClient?.sendConfigUpdate(section: "parakeet_v3", key: "decoding", value: v)
                                }
                            )) {
                                Text("Greedy (fast)").tag("greedy")
                                Text("Beam (slower, slight quality gain)").tag("beam")
                            }
                            .pickerStyle(.menu)
                            .fixedSize()
                        }

                        if appState.config.parakeet.decoding == "beam" {
                            SettingRow(title: "Beam size") {
                                StepperRowControl(
                                    value: appState.config.parakeet.beamSize,
                                    range: 1...16,
                                    step: 1,
                                    display: "\(appState.config.parakeet.beamSize)",
                                    displayWidth: 40
                                ) { v in
                                    appState.config.parakeet.beamSize = v
                                    appState.ipcClient?.sendConfigUpdate(section: "parakeet_v3", key: "beam_size", value: v)
                                }
                            }

                            SettingRow(title: "Length penalty") {
                                CommitSlider(
                                    value: appState.config.parakeet.lengthPenalty,
                                    in: 0...1,
                                    step: 0.01,
                                    onCommit: { v in
                                        appState.config.parakeet.lengthPenalty = v
                                        appState.ipcClient?.sendConfigUpdate(section: "parakeet_v3", key: "length_penalty", value: v)
                                    }
                                ) { v in
                                    Text(String(format: "%.3f", v)).monoStat(width: 48)
                                }
                            }

                            SettingRow(title: "Patience") {
                                CommitSlider(
                                    value: appState.config.parakeet.patience,
                                    in: 1...10,
                                    step: 0.1,
                                    onCommit: { v in
                                        appState.config.parakeet.patience = v
                                        appState.ipcClient?.sendConfigUpdate(section: "parakeet_v3", key: "patience", value: v)
                                    }
                                ) { v in
                                    Text(String(format: "%.1f", v)).monoStat(width: 40)
                                }
                            }

                            SettingRow(
                                title: "Duration reward",
                                subtitle: "Below 0.5 favors token logprobs, above favors duration logprobs. Default 0.67."
                            ) {
                                CommitSlider(
                                    value: appState.config.parakeet.durationReward,
                                    in: 0...1,
                                    step: 0.01,
                                    onCommit: { v in
                                        appState.config.parakeet.durationReward = v
                                        appState.ipcClient?.sendConfigUpdate(section: "parakeet_v3", key: "duration_reward", value: v)
                                    }
                                ) { v in
                                    Text(String(format: "%.2f", v)).monoStat(width: 40)
                                }
                            }
                        }

                        SettingRow(
                            title: "Timeout",
                            subtitle: "Maximum seconds to wait for transcription. 0 means no limit."
                        ) {
                            StepperRowControl(
                                value: Int(appState.config.parakeet.timeout),
                                range: 0...600,
                                step: 10,
                                display: appState.config.parakeet.timeout == 0 ? "Unlimited" : "\(Int(appState.config.parakeet.timeout))s"
                            ) { v in
                                appState.config.parakeet.timeout = Double(v)
                                appState.ipcClient?.sendConfigUpdate(section: "parakeet_v3", key: "timeout", value: Double(v))
                            }
                        }
                    }
                    .padding(.top, Theme.Spacing.xs)
                }
                .font(Theme.Typography.bodyEmphasized)
            }

            WideRow {
                DisclosureGroup("Advanced") {
                    VStack(spacing: 0) {
                        ToggleRow(
                            title: "Local attention",
                            subtitle: "Reduces peak memory for very long unchunked audio. Leave off unless chunk duration is 0.",
                            isOn: appState.config.parakeet.localAttention
                        ) { v in
                            appState.config.parakeet.localAttention = v
                            appState.ipcClient?.sendConfigUpdate(section: "parakeet_v3", key: "local_attention", value: v)
                        }

                        if appState.config.parakeet.localAttention {
                            SettingRow(title: "Context size") {
                                StepperRowControl(
                                    value: appState.config.parakeet.localAttentionContextSize,
                                    range: 64...2048,
                                    step: 64,
                                    display: "\(appState.config.parakeet.localAttentionContextSize)",
                                    displayWidth: 56
                                ) { v in
                                    appState.config.parakeet.localAttentionContextSize = v
                                    appState.ipcClient?.sendConfigUpdate(section: "parakeet_v3", key: "local_attention_context_size", value: v)
                                }
                            }
                        }
                    }
                    .padding(.top, Theme.Spacing.xs)
                }
                .font(Theme.Typography.bodyEmphasized)
            }
        }
    }
}

// MARK: - Qwen3-ASR

struct Qwen3Section: View {
    @Environment(AppState.self) private var appState
    /// Variant waiting on the download confirmation.
    @State private var pendingVariant: PendingModel?

    /// Used until the service sends its variant list with sizes.
    private let modelPresets: [(id: String, label: String)] = [
        ("mlx-community/Qwen3-ASR-1.7B-bf16", "1.7B · Higher quality"),
        ("mlx-community/Qwen3-ASR-0.6B-bf16", "0.6B · Lower memory and latency"),
    ]

    private var variants: [CatalogModel] {
        if !appState.qwenModels.isEmpty { return appState.qwenModels }
        return modelPresets.map { CatalogModel(id: $0.id, name: $0.label) }
    }

    private func variantLabel(_ model: CatalogModel) -> String {
        var parts = [model.name]
        if model.downloaded {
            parts.append("Downloaded")
        } else if let bytes = model.bytesToDownload {
            parts.append(Format.bytes(bytes))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        SettingsCard(
            icon: "sparkle",
            title: "Qwen3-ASR settings",
            description: "Multilingual transcription on this Mac through a community-maintained MLX runtime. Changes apply to the next recording."
        ) {
            SettingRow(
                title: "Variant",
                subtitle: "1.7B is the higher-quality default. 0.6B uses less memory and responds faster."
            ) {
                Picker("Variant", selection: modelPresetBinding) {
                    ForEach(variants) { variant in
                        Text(variantLabel(variant)).tag(variant.id)
                    }
                    Text("Custom model or folder").tag("custom")
                }
                .pickerStyle(.menu)
                .fixedSize()
                .disabled(appState.isEngineOperationInFlight)
            }

            if modelPresetBinding.wrappedValue == "custom" {
                SettingRow(
                    title: "Model ID",
                    subtitle: ModelFieldCopy.subtitle("a qwen3-asr-mlx-compatible repo")
                ) {
                    DeferredTextField(
                        label: "Model ID",
                        placeholder: "mlx-community/Qwen3-ASR-…",
                        initialValue: appState.config.qwen3Asr.model
                    ) { value in
                        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        appState.config.qwen3Asr.model = trimmed
                        appState.commitModelField(section: "qwen3_asr", key: "model", value: trimmed)
                    }
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 280)
                }
            }

            FieldErrorRow(section: "qwen3_asr", key: "model")

            DownloadedModelsRow(engineID: "qwen3_asr", models: appState.qwenModels)

            WideRow {
                NewModelNote()
            }

            WideRow {
                InlineNotice(
                    kind: .info,
                    text: "The MLX conversion and runtime are community maintained, not Qwen's official PyTorch stack. The 1.7B model needs more memory and has higher latency than 0.6B."
                )
            }

            ToggleRow(
                title: "Use Vocabulary as context",
                subtitle: "Pass enabled Vocabulary rules to supported Qwen models as local context and hotwords. Up to 4,096 characters per request.",
                isOn: appState.config.qwen3Asr.useVocabulary
            ) { value in
                appState.config.qwen3Asr.useVocabulary = value
                appState.ipcClient?.sendConfigUpdate(section: "qwen3_asr", key: "use_vocabulary", value: value)
            }

            WideRow {
                DisclosureGroup("Sampling") {
                    VStack(spacing: 0) {
                        SettingRow(
                            title: "Temperature",
                            subtitle: "0.0 is greedy. Higher values increase variation. Default 0.0."
                        ) {
                            CommitSlider(
                                value: appState.config.qwen3Asr.temperature,
                                in: 0...1,
                                step: 0.05,
                                onCommit: { v in
                                    appState.config.qwen3Asr.temperature = v
                                    appState.ipcClient?.sendConfigUpdate(section: "qwen3_asr", key: "temperature", value: v)
                                }
                            ) { v in
                                Text(String(format: "%.2f", v)).monoStat(width: 40)
                            }
                        }

                        SettingRow(
                            title: "Top P",
                            subtitle: "Active when temperature is above 0. Default 1.0."
                        ) {
                            CommitSlider(
                                value: appState.config.qwen3Asr.topP,
                                in: 0...1,
                                step: 0.05,
                                onCommit: { v in
                                    appState.config.qwen3Asr.topP = v
                                    appState.ipcClient?.sendConfigUpdate(section: "qwen3_asr", key: "top_p", value: v)
                                }
                            ) { v in
                                Text(String(format: "%.2f", v)).monoStat(width: 40)
                            }
                        }

                        SettingRow(
                            title: "Top K",
                            subtitle: "Top-K sampling when temperature is above 0. 0 disables. Default 0."
                        ) {
                            StepperRowControl(
                                value: appState.config.qwen3Asr.topK,
                                range: 0...200,
                                step: 1,
                                display: appState.config.qwen3Asr.topK == 0 ? "Off" : "\(appState.config.qwen3Asr.topK)",
                                displayWidth: 40
                            ) { v in
                                appState.config.qwen3Asr.topK = v
                                appState.ipcClient?.sendConfigUpdate(section: "qwen3_asr", key: "top_k", value: v)
                            }
                        }
                    }
                    .padding(.top, Theme.Spacing.xs)
                }
                .font(Theme.Typography.bodyEmphasized)
            }

            WideRow {
                DisclosureGroup("Decoding") {
                    VStack(spacing: 0) {
                        SettingRow(
                            title: "Repetition penalty",
                            subtitle: "Penalty for repeated tokens. 1.0 disables. Default 1.2."
                        ) {
                            CommitSlider(
                                value: appState.config.qwen3Asr.repetitionPenalty,
                                in: 1.0...2.0,
                                step: 0.05,
                                onCommit: { v in
                                    appState.config.qwen3Asr.repetitionPenalty = v
                                    appState.ipcClient?.sendConfigUpdate(section: "qwen3_asr", key: "repetition_penalty", value: v)
                                }
                            ) { v in
                                Text(String(format: "%.2f", v)).monoStat(width: 40)
                            }
                        }

                        SettingRow(
                            title: "Repetition context",
                            subtitle: "Tokens of context for the repetition penalty. Default 100."
                        ) {
                            StepperRowControl(
                                value: appState.config.qwen3Asr.repetitionContextSize,
                                range: 1...500,
                                step: 10,
                                display: "\(appState.config.qwen3Asr.repetitionContextSize)",
                                displayWidth: 40
                            ) { v in
                                appState.config.qwen3Asr.repetitionContextSize = v
                                appState.ipcClient?.sendConfigUpdate(section: "qwen3_asr", key: "repetition_context_size", value: v)
                            }
                        }

                        SettingRow(
                            title: "Chunk duration",
                            subtitle: "Maximum chunk size for very long audio. Default 1200s."
                        ) {
                            StepperRowControl(
                                value: Int(appState.config.qwen3Asr.chunkDuration),
                                range: 60...3600,
                                step: 60,
                                display: "\(Int(appState.config.qwen3Asr.chunkDuration))s",
                                displayWidth: 56
                            ) { v in
                                appState.config.qwen3Asr.chunkDuration = Double(v)
                                appState.ipcClient?.sendConfigUpdate(section: "qwen3_asr", key: "chunk_duration", value: Double(v))
                            }
                        }

                        SettingRow(
                            title: "Max tokens",
                            subtitle: "Maximum decoded tokens per request. 0 uses the engine default."
                        ) {
                            StepperRowControl(
                                value: appState.config.qwen3Asr.maxTokens,
                                range: 0...4096,
                                step: 64,
                                display: appState.config.qwen3Asr.maxTokens == 0 ? "Default" : "\(appState.config.qwen3Asr.maxTokens)"
                            ) { v in
                                appState.config.qwen3Asr.maxTokens = v
                                appState.ipcClient?.sendConfigUpdate(section: "qwen3_asr", key: "max_tokens", value: v)
                            }
                        }

                        SettingRow(
                            title: "Timeout",
                            subtitle: "Maximum seconds to wait for transcription. 0 means no limit."
                        ) {
                            StepperRowControl(
                                value: Int(appState.config.qwen3Asr.timeout),
                                range: 0...600,
                                step: 10,
                                display: appState.config.qwen3Asr.timeout == 0 ? "Unlimited" : "\(Int(appState.config.qwen3Asr.timeout))s"
                            ) { v in
                                appState.config.qwen3Asr.timeout = Double(v)
                                appState.ipcClient?.sendConfigUpdate(section: "qwen3_asr", key: "timeout", value: Double(v))
                            }
                        }
                    }
                    .padding(.top, Theme.Spacing.xs)
                }
                .font(Theme.Typography.bodyEmphasized)
            }
        }
        .confirmationDialog(
            pendingVariant?.consent.title ?? "",
            isPresented: Binding(
                get: { pendingVariant != nil },
                set: { if !$0 { pendingVariant = nil } }
            ),
            titleVisibility: .visible
        ) {
            if pendingVariant?.consent.notEnoughSpace == true {
                Button("OK", role: .cancel) { pendingVariant = nil }
            } else {
                Button("Download and switch") {
                    if let variant = pendingVariant { applyVariant(variant.id) }
                    pendingVariant = nil
                }
                Button("Cancel", role: .cancel) { pendingVariant = nil }
            }
        } message: {
            Text(pendingVariant?.consent.message ?? "")
        }
    }

    private var modelPresetBinding: Binding<String> {
        Binding(
            get: {
                let current = appState.config.qwen3Asr.model
                return variants.contains { $0.id.caseInsensitiveCompare(current) == .orderedSame }
                    ? (variants.first { $0.id.caseInsensitiveCompare(current) == .orderedSame }?.id ?? current)
                    : "custom"
            },
            set: { value in
                guard value != "custom", value != appState.config.qwen3Asr.model,
                      let variant = variants.first(where: { $0.id == value }) else { return }
                // A variant that is already on this Mac, or a small one, just
                // switches. Anything big asks first, with size and free space.
                if !variant.downloaded,
                   let consent = appState.downloadConsent(
                    engineID: "qwen3_asr", name: "Qwen3-ASR \(variant.name)", sizeBytes: variant.bytesToDownload) {
                    pendingVariant = PendingModel(id: value, consent: consent)
                } else {
                    applyVariant(value)
                }
            }
        )
    }

    private func applyVariant(_ value: String) {
        appState.config.qwen3Asr.model = value
        appState.commitModelField(section: "qwen3_asr", key: "model", value: value)
    }
}

/// A model choice waiting on the download confirmation.
struct PendingModel: Equatable {
    let id: String
    let consent: DownloadConsent
}

// MARK: - Model library

/// Spoken-language picker shared by engines that take a language code.
struct LanguagePicker: View {
    let selection: String
    /// False for models that cannot detect the language themselves.
    var allowsAuto = true
    let onChange: (String) -> Void

    static let common: [(code: String, name: String)] = [
        ("en", "English"), ("es", "Spanish"), ("fr", "French"),
        ("de", "German"), ("pt", "Portuguese"), ("it", "Italian"),
    ]
    static let other: [(code: String, name: String)] = [
        ("fa", "Persian"), ("ar", "Arabic"), ("zh", "Chinese"), ("ja", "Japanese"),
        ("ko", "Korean"), ("ru", "Russian"), ("tr", "Turkish"), ("nl", "Dutch"), ("hi", "Hindi"),
    ]

    private var isKnown: Bool {
        (allowsAuto && selection == "auto")
            || Self.common.contains { $0.code == selection }
            || Self.other.contains { $0.code == selection }
    }

    var body: some View {
        Picker("Language", selection: Binding(get: { selection }, set: { onChange($0) })) {
            if allowsAuto {
                Section("Auto") {
                    Text("Detect from audio").tag("auto")
                }
            }
            Section("Common") {
                ForEach(Self.common, id: \.code) { Text($0.name).tag($0.code) }
            }
            Section("Other") {
                ForEach(Self.other, id: \.code) { Text($0.name).tag($0.code) }
            }
            if !isKnown {
                Section("Current") {
                    Text(selection == "auto" ? "Not chosen" : (Locale.current.localizedString(forLanguageCode: selection) ?? selection))
                        .tag(selection)
                }
            }
        }
        .pickerStyle(.menu)
        .fixedSize()
    }
}

struct MLXSection: View {
    @Environment(AppState.self) private var appState
    @State private var pendingModel: PendingModel?
    /// Shows the custom field before a custom model has been saved.
    @State private var customChosen = false

    private var config: MLXConfig { appState.config.mlx }

    private var isActive: Bool { appState.config.transcription.engine == "mlx" }

    /// The catalog entry in use, if the configured model is one.
    private var selected: CatalogModel? {
        appState.mlxModels.first { $0.selected }
            ?? appState.mlxModels.first { $0.id.caseInsensitiveCompare(config.model) == .orderedSame }
    }

    private var isCustom: Bool {
        customChosen || (selected == nil && !config.model.isEmpty)
    }

    var body: some View {
        SettingsCard(
            icon: "books.vertical",
            title: "Model library settings",
            description: isActive
                ? "Pick a model. It downloads to this Mac once and runs here. Changes apply to the next recording."
                : "Pick the model to use, then choose Download & use on the Model library card above."
        ) {
            SettingRow(
                title: "Model",
                subtitle: appState.mlxModels.isEmpty
                    ? "The model list appears once the background service is connected."
                    : "Sizes are what still needs to download."
            ) {
                Picker("Model", selection: modelBinding) {
                    ForEach(appState.mlxModels) { model in
                        Text(choiceLabel(model)).tag(model.id)
                    }
                    Divider()
                    Text("Custom model or folder").tag("custom")
                }
                .pickerStyle(.menu)
                .fixedSize()
                // The service takes one model change at a time.
                .disabled(isActive && appState.isEngineOperationInFlight)
            }

            if let selected, !isCustom {
                WideRow {
                    modelDetails(selected)
                }
            }

            if isCustom {
                SettingRow(
                    title: "Custom model",
                    subtitle: ModelFieldCopy.subtitle("mlx-community/whisper-large-v3-turbo")
                ) {
                    DeferredTextField(
                        label: "Custom model",
                        placeholder: "mlx-community/… or ~/Models/…",
                        initialValue: selected == nil ? config.model : ""
                    ) { value in
                        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        appState.config.mlx.model = trimmed
                        appState.commitModelField(section: "mlx", key: "model", value: trimmed)
                    }
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 280)
                }
            }

            FieldErrorRow(section: "mlx", key: "model")

            DownloadedModelsRow(engineID: "mlx", models: appState.mlxModels)

            SettingRow(
                title: "Language",
                subtitle: needsLanguage
                    ? "This model cannot detect the language. Choose the one you speak."
                    : "Auto lets the model detect it. Setting it can improve accuracy."
            ) {
                LanguagePicker(selection: config.language, allowsAuto: !needsLanguage) { value in
                    appState.config.mlx.language = value
                    appState.ipcClient?.sendConfigUpdate(section: "mlx", key: "language", value: value)
                }
            }

            if needsLanguage && config.language == "auto" {
                WideRow {
                    InlineNotice(kind: .warning, text: "Choose a language before you dictate. This model needs one.")
                }
            }

            if selected?.supportsCleanMode == true && !isCustom {
                ToggleRow(
                    title: "Remove fillers and repeats",
                    subtitle: "The model drops um, uh and repeated words itself, in any language it supports.",
                    isOn: config.cleanMode
                ) { value in
                    appState.config.mlx.cleanMode = value
                    appState.ipcClient?.sendConfigUpdate(section: "mlx", key: "clean_mode", value: value)
                }
            }

            if selected?.supportsHints == true && !isCustom {
                ToggleRow(
                    title: "Use Vocabulary as hints",
                    subtitle: "Passes your enabled Vocabulary spellings to the model so names come out right.",
                    isOn: config.useVocabulary
                ) { value in
                    appState.config.mlx.useVocabulary = value
                    appState.ipcClient?.sendConfigUpdate(section: "mlx", key: "use_vocabulary", value: value)
                }
            }

            SettingRow(
                title: "Timeout",
                subtitle: "Maximum seconds to wait for transcription. 0 means no limit."
            ) {
                StepperRowControl(
                    value: config.timeout,
                    range: 0...600,
                    step: 10,
                    display: config.timeout == 0 ? "Unlimited" : "\(config.timeout)s"
                ) { value in
                    appState.config.mlx.timeout = value
                    appState.ipcClient?.sendConfigUpdate(section: "mlx", key: "timeout", value: value)
                }
            }

            if isActive {
                WideRow {
                    NewModelNote()
                }
            }
        }
        .confirmationDialog(
            pendingModel?.consent.title ?? "",
            isPresented: Binding(
                get: { pendingModel != nil },
                set: { if !$0 { pendingModel = nil } }
            ),
            titleVisibility: .visible
        ) {
            if pendingModel?.consent.notEnoughSpace == true {
                Button("OK", role: .cancel) { pendingModel = nil }
            } else {
                Button("Download and switch") {
                    if let model = pendingModel { applyModel(model.id) }
                    pendingModel = nil
                }
                Button("Cancel", role: .cancel) { pendingModel = nil }
            }
        } message: {
            Text(pendingModel?.consent.message ?? "")
        }
    }

    private var needsLanguage: Bool {
        selected?.needsLanguage == true && !isCustom
    }

    private func choiceLabel(_ model: CatalogModel) -> String {
        var parts = [model.name]
        if model.downloaded {
            parts.append("Downloaded")
        } else if let bytes = model.bytesToDownload {
            parts.append(Format.bytes(bytes))
        }
        return parts.joined(separator: " · ")
    }

    private func modelDetails(_ model: CatalogModel) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if !model.summary.isEmpty {
                Text(model.summary)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(detailParts(model).joined(separator: " · "))
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.TextColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func detailParts(_ model: CatalogModel) -> [String] {
        var parts: [String] = []
        if !model.languages.isEmpty { parts.append(model.languages) }
        if model.downloaded {
            if let mb = model.sizeMb, mb > 0 { parts.append("On this Mac, uses \(Format.megabytes(mb))") }
            else { parts.append("On this Mac") }
        } else if model.downloadStatus == "partial", let left = model.downloadSizeBytes {
            parts.append("Partly downloaded, \(Format.bytes(left)) left")
        } else if let bytes = model.bytesToDownload {
            parts.append("Download: \(Format.bytes(bytes))")
        }
        if !model.license.isEmpty { parts.append("License: \(model.license)") }
        return parts
    }

    private var modelBinding: Binding<String> {
        Binding(
            get: { isCustom ? "custom" : (selected?.id ?? "custom") },
            set: { value in
                if value == "custom" {
                    customChosen = true
                    return
                }
                customChosen = false
                guard let model = appState.mlxModels.first(where: { $0.id == value }),
                      value != selected?.id || selected == nil else { return }
                // Only the engine in use downloads right away; otherwise the
                // card's Download & use asks with size and free space.
                if isActive, !model.downloaded,
                   let consent = appState.downloadConsent(
                    engineID: "mlx", name: model.name, sizeBytes: model.bytesToDownload) {
                    pendingModel = PendingModel(id: value, consent: consent)
                } else {
                    applyModel(value)
                }
            }
        )
    }

    private func applyModel(_ id: String) {
        appState.config.mlx.model = id
        appState.commitModelField(section: "mlx", key: "model", value: id)
    }
}

// MARK: - Apple SpeechTranscriber

struct AppleSpeechSection: View {
    @Environment(AppState.self) private var appState
    @State private var supported: [String] = []
    @State private var installed: Set<String> = []
    @State private var loaded = false

    var body: some View {
        SettingsCard(
            icon: "apple.logo",
            title: "Apple SpeechTranscriber settings",
            description: "On-device transcription through SpeechAnalyzer on macOS 26 or later."
        ) {
            SettingRow(
                title: "Language",
                subtitle: supported.isEmpty
                    ? "BCP 47 locale such as en-US, de-DE, or fa-IR. SpeechTranscriber needs a supported locale."
                    : "Languages SpeechTranscriber supports on this Mac. A language that is not downloaded yet is fetched by macOS when you switch."
            ) {
                if supported.isEmpty {
                    DeferredTextField(
                        label: "Language",
                        placeholder: "en-US",
                        initialValue: appState.config.appleSpeech.locale
                    ) { value in
                        setLocale(value)
                    }
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
                } else {
                    Picker("Language", selection: Binding(
                        get: { appState.config.appleSpeech.locale },
                        set: { setLocale($0) }
                    )) {
                        ForEach(sortedLocales, id: \.self) { id in
                            Text(localeLabel(id)).tag(id)
                        }
                        if !supported.contains(appState.config.appleSpeech.locale) {
                            Section("Current") {
                                Text(appState.config.appleSpeech.locale).tag(appState.config.appleSpeech.locale)
                            }
                        }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                    .disabled(appState.isEngineOperationInFlight)
                }
            }

            SettingRow(
                title: "Timeout",
                subtitle: "Maximum time to wait for a completed transcription. 0 means no limit."
            ) {
                StepperRowControl(
                    value: Int(appState.config.appleSpeech.timeout),
                    range: 0...3600,
                    step: 30,
                    display: appState.config.appleSpeech.timeout == 0 ? "Unlimited" : "\(Int(appState.config.appleSpeech.timeout))s"
                ) { value in
                    appState.config.appleSpeech.timeout = Double(value)
                    appState.ipcClient?.sendConfigUpdate(section: "apple_speech", key: "timeout", value: Double(value))
                }
            }

            WideRow {
                InlineNotice(
                    kind: .info,
                    text: "Audio stays on this Mac. macOS downloads, updates, and shares the language model; Local Whisper does not manage its files."
                )
            }
        }
        .task {
            guard !loaded else { return }
            loaded = true
            let result = await AppleSpeechService.supportedLocaleIdentifiers()
            supported = result.supported
            installed = result.installed
        }
    }

    private var sortedLocales: [String] {
        supported.sorted { localeName($0).localizedCaseInsensitiveCompare(localeName($1)) == .orderedAscending }
    }

    private func localeName(_ id: String) -> String {
        Locale.current.localizedString(forIdentifier: id) ?? id
    }

    private func localeLabel(_ id: String) -> String {
        installed.contains(id) ? "\(localeName(id)) · downloaded" : localeName(id)
    }

    private func setLocale(_ value: String) {
        let locale = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !locale.isEmpty, locale != appState.config.appleSpeech.locale else { return }
        appState.config.appleSpeech.locale = locale
        appState.ipcClient?.sendConfigUpdate(section: "apple_speech", key: "locale", value: locale)
    }
}

// MARK: - WhisperKit

struct WhisperKitSection: View {
    @Environment(AppState.self) private var appState
    @State private var addressError: String?

    private let modelPresets: [(id: String, label: String)] = [
        ("large-v3-v20240930_626MB", "Best accuracy"),
        ("large-v3-v20240930_turbo_632MB", "Fast accuracy"),
        ("large-v3-v20240930_turbo", "Fast"),
        ("large-v3-v20240930", "Large v3"),
        ("small", "Small"),
        ("base", "Base"),
    ]

    private static let knownLanguages: Set<String> = [
        "auto", "en", "es", "fr", "de", "pt", "it", "fa", "ar", "zh", "ja", "ko", "ru",
    ]

    var body: some View {
        SettingsCard(
            icon: "server.rack",
            title: "WhisperKit settings",
            description: "Runs on this Mac with the whisperkit-cli tool, and audio stays here. For a server on another machine, use the Remote server engine instead."
        ) {
            SettingRow(
                title: "Preset",
                subtitle: "Argmax recommends Large v3 626 MB for maximum multilingual accuracy. A model that is not on this Mac yet downloads first."
            ) {
                Picker("Preset", selection: modelPresetBinding) {
                    ForEach(modelPresets, id: \.id) { preset in
                        Text(preset.label).tag(preset.id)
                    }
                    Text("Custom").tag("custom")
                }
                .pickerStyle(.menu)
                .fixedSize()
                .disabled(appState.isEngineOperationInFlight)
            }

            SettingRow(title: "Model", subtitle: "The WhisperKit model name. A new one downloads to this Mac before it is used.") {
                DeferredTextField(label: "Model", placeholder: "large-v3-v20240930_626MB", initialValue: appState.config.whisper.model) { value in
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    appState.config.whisper.model = trimmed
                    appState.commitModelField(section: "whisper", key: "model", value: trimmed)
                }
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
            }

            FieldErrorRow(section: "whisper", key: "model")

            SettingRow(title: "Language") {
                Picker("Language", selection: Binding(
                    get: { appState.config.whisper.language },
                    set: { newValue in
                        appState.config.whisper.language = newValue
                        appState.ipcClient?.sendConfigUpdate(section: "whisper", key: "language", value: newValue)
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
                    }
                    if !Self.knownLanguages.contains(appState.config.whisper.language) {
                        Section("Current") {
                            Text(currentLanguageLabel).tag(appState.config.whisper.language)
                        }
                    }
                }
                .pickerStyle(.menu)
                .fixedSize()
            }

            WideRow {
                DisclosureGroup("Decoding") {
                    VStack(spacing: 0) {
                        SettingRow(title: "Temperature") {
                            CommitSlider(
                                value: appState.config.whisper.temperature,
                                in: 0...1,
                                step: 0.05,
                                onCommit: { v in
                                    appState.config.whisper.temperature = v
                                    appState.ipcClient?.sendConfigUpdate(section: "whisper", key: "temperature", value: v)
                                }
                            ) { v in
                                Text(String(format: "%.2f", v)).monoStat(width: 40)
                            }
                        }

                        SettingRow(
                            title: "Compression-ratio threshold",
                            subtitle: "Filters segments above this ratio as likely repetitive or hallucinated. Default 2.4."
                        ) {
                            CommitSlider(
                                value: appState.config.whisper.compressionRatioThreshold,
                                in: 1...5,
                                step: 0.1,
                                onCommit: { v in
                                    appState.config.whisper.compressionRatioThreshold = v
                                    appState.ipcClient?.sendConfigUpdate(section: "whisper", key: "compression_ratio_threshold", value: v)
                                }
                            ) { v in
                                Text(String(format: "%.1f", v)).monoStat(width: 40)
                            }
                        }

                        SettingRow(
                            title: "No-speech threshold",
                            subtitle: "Filters segments above this no-speech probability. Default 0.6."
                        ) {
                            CommitSlider(
                                value: appState.config.whisper.noSpeechThreshold,
                                in: 0...1,
                                step: 0.05,
                                onCommit: { v in
                                    appState.config.whisper.noSpeechThreshold = v
                                    appState.ipcClient?.sendConfigUpdate(section: "whisper", key: "no_speech_threshold", value: v)
                                }
                            ) { v in
                                Text(String(format: "%.2f", v)).monoStat(width: 40)
                            }
                        }

                        SettingRow(
                            title: "Log-probability threshold",
                            subtitle: "Filters segments below this log-probability. Default -1.0."
                        ) {
                            CommitSlider(
                                value: appState.config.whisper.logprobThreshold,
                                in: -2...0,
                                step: 0.05,
                                onCommit: { v in
                                    appState.config.whisper.logprobThreshold = v
                                    appState.ipcClient?.sendConfigUpdate(section: "whisper", key: "logprob_threshold", value: v)
                                }
                            ) { v in
                                Text(String(format: "%.2f", v)).monoStat(width: 40)
                            }
                        }

                        SettingRow(title: "Temperature fallback count") {
                            StepperRowControl(
                                value: appState.config.whisper.temperatureFallbackCount,
                                range: 1...10,
                                step: 1,
                                display: "\(appState.config.whisper.temperatureFallbackCount)",
                                displayWidth: 40
                            ) { v in
                                appState.config.whisper.temperatureFallbackCount = v
                                appState.ipcClient?.sendConfigUpdate(section: "whisper", key: "temperature_fallback_count", value: v)
                            }
                        }
                    }
                    .padding(.top, Theme.Spacing.xs)
                }
                .font(Theme.Typography.bodyEmphasized)
            }

            WideRow {
                DisclosureGroup("Vocabulary hints") {
                    VStack(spacing: 0) {
                        SettingRow(title: "Preset") {
                            Picker("Preset", selection: Binding(
                                get: { appState.config.whisper.promptPreset },
                                set: { v in
                                    appState.config.whisper.promptPreset = v
                                    appState.ipcClient?.sendConfigUpdate(section: "whisper", key: "prompt_preset", value: v)
                                }
                            )) {
                                Text("None").tag("none")
                                Text("Technical").tag("technical")
                                Text("Dictation").tag("dictation")
                                Text("Custom").tag("custom")
                            }
                            .pickerStyle(.menu)
                            .fixedSize()
                        }

                        if appState.config.whisper.promptPreset == "custom" {
                            WideRow {
                                Text("Custom prompt")
                                    .font(Theme.Typography.bodyEmphasized)
                                DeferredTextEditor(label: "Custom prompt", initialValue: appState.config.whisper.prompt) { value in
                                    appState.config.whisper.prompt = value
                                    appState.ipcClient?.sendConfigUpdate(section: "whisper", key: "prompt", value: value)
                                }
                                .font(Theme.Typography.body)
                                .frame(height: 60)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.Surface.stroke))
                            }
                        }
                    }
                    .padding(.top, Theme.Spacing.xs)
                }
                .font(Theme.Typography.bodyEmphasized)
            }

            SettingRow(title: "Timeout", subtitle: "Maximum wait per request. 0 means no limit.") {
                StepperRowControl(
                    value: Int(appState.config.whisper.timeout),
                    range: 0...300,
                    step: 5,
                    display: appState.config.whisper.timeout == 0 ? "Unlimited" : "\(Int(appState.config.whisper.timeout))s"
                ) { v in
                    appState.config.whisper.timeout = Double(v)
                    appState.ipcClient?.sendConfigUpdate(section: "whisper", key: "timeout", value: Double(v))
                }
            }

            WideRow {
                DisclosureGroup("Advanced") {
                    VStack(spacing: 0) {
                        SettingRow(
                            title: "Server address",
                            subtitle: "Where whisperkit-cli listens on this Mac. Must use localhost. The port here is the port it starts on."
                        ) {
                            DeferredTextField(
                                label: "Server address",
                                placeholder: "http://localhost:50060/v1/audio/transcriptions",
                                initialValue: appState.config.whisper.url,
                                shouldAccept: acceptAddress
                            ) { value in
                                commitAddress(value, key: "url")
                            }
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 260)
                        }

                        SettingRow(
                            title: "Check address",
                            subtitle: "Probed to see whether whisperkit-cli is running."
                        ) {
                            DeferredTextField(
                                label: "Check address",
                                placeholder: "http://localhost:50060/",
                                initialValue: appState.config.whisper.checkUrl,
                                shouldAccept: acceptAddress
                            ) { value in
                                commitAddress(value, key: "check_url")
                            }
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 260)
                        }

                        if let addressError {
                            InlineNotice(kind: .warning, text: addressError)
                                .padding(.horizontal, Theme.Spacing.l)
                                .padding(.bottom, Theme.Spacing.s)
                        }
                    }
                    .padding(.top, Theme.Spacing.xs)
                }
                .font(Theme.Typography.bodyEmphasized)
            }
        }
    }

    private var currentLanguageLabel: String {
        let code = appState.config.whisper.language
        return Locale.current.localizedString(forLanguageCode: code).map { "\($0) (\(code))" } ?? code
    }

    /// Refuses an address the service would refuse, and says why.
    private func acceptAddress(_ value: String) -> Bool {
        addressError = HostRule.thisMacError(value).map { "Not saved. \($0)" }
        return addressError == nil
    }

    private func commitAddress(_ value: String, key: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if key == "url" {
            appState.config.whisper.url = trimmed
        } else {
            appState.config.whisper.checkUrl = trimmed
        }
        appState.ipcClient?.sendConfigUpdate(section: "whisper", key: key, value: trimmed)
    }

    private var modelPresetBinding: Binding<String> {
        Binding(
            get: {
                modelPresets.contains { $0.id == appState.config.whisper.model }
                    ? appState.config.whisper.model
                    : "custom"
            },
            set: { value in
                guard value != "custom" else { return }
                appState.config.whisper.model = value
                appState.ipcClient?.sendConfigUpdate(section: "whisper", key: "model", value: value)
            }
        )
    }
}
