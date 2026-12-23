// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import Foundation
import SwiftUI
import UserNotifications

// MARK: - AppState

@Observable
@MainActor
final class AppState {
    var phase: AppPhase = .idle
    var durationSeconds: Double = 0.0
    var rmsLevel: Double = 0.0
    var lastText: String? = nil
    var statusText: String = "Starting…"
    // Latched so the idle state_update (sent ~1.5s after done) can't wipe "Copied!"/"Pasted!".
    var doneStatusText: String = ""
    // Latched so an error stays readable in the menu after the overlay hides.
    // Cleared by new activity, a dismiss, a reconnect, or after two minutes.
    var latchedErrorText: String = ""
    var history: [HistoryEntry] = []
    var config: AppConfig = .defaultConfig
    var engines: [EngineStatus] = []
    var connectionState: ConnectionState = .connecting
    // Keyed by target id: engine ids and "kokoro_tts". Progress rows listen on
    // this so the bar sits under the section that triggered the download.
    var downloadStates: [String: DownloadProgress] = [:]
    /// Free space on the disk that holds the models, from the service.
    var freeDiskBytes: Int64?
    /// Why the active engine cannot transcribe right now, from the service.
    private(set) var engineProblem: String?
    /// The model library catalog and the Qwen3-ASR variants, with disk state.
    private(set) var mlxModels: [CatalogModel] = []
    private(set) var qwenModels: [CatalogModel] = []
    /// Disk state of the Kokoro voice.
    private(set) var kokoroStatus: VoiceModelStatus?
    /// Disk state of every voice model, keyed by download id.
    private(set) var voiceModelStatuses: [String: VoiceModelStatus] = [:]
    /// Download ids of the read-aloud voice models. Their downloads never
    /// block an engine switch.
    static let voiceTargets: Set<String> = ["kokoro_tts", "phonon_tts", "ming_tts"]
    // Live tester results (Vocabulary / Voice panels).
    var replacementTestResult: PipelineTestResult?
    var dictationTestResult: PipelineTestResult?
    // Latest answers from the service for the remote-server card.
    var remoteKeyResult: RemoteResult?
    var remoteTestResult: RemoteResult?
    /// Models the remote server listed on the last successful check.
    var remoteModels: [String] = []

    /// Engine switch this app asked for and the service has not finished.
    /// Lives here, not in a view, so every surface shows the same state and
    /// it survives navigating between panels.
    private(set) var pendingEngineSwitch: String?
    /// Engine switch the service reports as running, whoever started it.
    private(set) var serviceSwitchingTo: String?
    /// Switch to send once the download being canceled has stopped. The
    /// service refuses a second change while one runs.
    private(set) var queuedEngineSwitch: String?
    /// Model field commits the service refused, keyed "section.key".
    private(set) var fieldErrors: [String: String] = [:]
    private var pendingFieldCommit: (key: String, sentAt: Date)?
    /// Why the last attempt for a target failed. Kept until a retry, a
    /// dismiss, or a success, so the reason stays readable after the service
    /// moves on.
    private(set) var targetErrors: [String: String] = [:]
    /// Engine whose switch failed most recently, for the menu.
    private(set) var lastFailedTarget: String?
    private(set) var removingEngines: Set<String> = []
    /// Single models being removed, keyed "engine/model".
    private(set) var removingModels: Set<String> = []

    /// What macOS allows this app. The engine runs as its child and shares it.
    private(set) var permissions: PermissionsStatus?
    /// A permission macOS was just asked for.
    private(set) var awaitingPermissionKind: String?
    private var permissionCheck: Task<Void, Never>?
    /// Counts up when the app is opened while it already runs.
    var openRequests = 0

    /// Settings panel another surface wants shown next.
    var settingsRequest: SettingsSection?
    /// Remote server settings are open below the engine list.
    var showRemoteSetup = false
    /// Model library settings are open while another engine is in use.
    var showModelLibrary = false

    enum ServiceStartState: Equatable {
        case idle
        case starting
        case failed(String)
    }
    /// Result of the menu's Start button.
    private(set) var serviceStartState: ServiceStartState = .idle
    private var startWatchdog: Task<Void, Never>?

    // Called whenever phase changes. Set by OverlayWindowController.
    var onPhaseChange: ((AppPhase) -> Void)?
    // Called for every state_update snapshot, including repeated recording ticks.
    var onStateUpdate: ((AppPhase) -> Void)?

    private(set) var ipcClient: IPCClient?
    private var latchExpiry: Task<Void, Never>?
    private var pendingSwitchSafety: Task<Void, Never>?
    private var notificationAuthorizationRequested = false

    /// Downloads bigger than this ask for confirmation with size and free space.
    static let confirmDownloadBytes: Int64 = 500 * 1_000_000

    /// Registry order. Cards and menus keep this order so nothing jumps
    /// under the cursor when the active engine changes.
    static let engineOrder = ["parakeet_v3", "qwen3_asr", "mlx", "apple_speech", "whisperkit", "remote"]

    init() {}

    func setupIPC() {
        let client = IPCClient(appState: self)
        ipcClient = client
    }

    // MARK: - Incoming message handling

    func apply(_ message: IncomingMessage) {
        switch message {
        case .configSnapshot(let config):
            self.config = config
            // The answer to a model field commit: a refusal arrives as an
            // error first, so a snapshot without one means it was accepted.
            pendingFieldCommit = nil
            if config.ui.notificationsEnabled { requestNotificationAuthorizationIfNeeded() }

        case .stateUpdate(let phase, let duration, let rms, let text, let statusText):
            applyStateUpdate(phase: phase, duration: duration, rms: rms, text: text, statusText: statusText)

        case .historyUpdate(let entries):
            self.history = entries

        case .enginesStatus(let engines, let extras):
            applyEngines(engines, extras: extras)

        case .downloadProgress(let progress):
            applyDownload(progress)

        case .replacementTestResult(let result):
            self.replacementTestResult = result

        case .dictationTestResult(let result):
            self.dictationTestResult = result

        case .remoteResult(let result):
            if result.action == "test" {
                self.remoteTestResult = result
                if !result.models.isEmpty { self.remoteModels = result.models }
            } else {
                self.remoteKeyResult = result
            }

        case .permissionsStatus(let status):
            // The app reads its own permissions. Only the debug launches that
            // run beside the real app show what the service reports.
            if LaunchFlags.isDebugLaunch { self.permissions = status }

        case .connectionChanged(let state):
            self.connectionState = state
            switch state {
            case .connected:
                // A fresh connection starts clean: errors latched against the
                // previous service instance are no longer meaningful.
                clearLatchedError()
                startWatchdog?.cancel()
                serviceStartState = .idle
            case .disconnected:
                // A download or switch in flight when the service died will
                // never report again: drop it instead of showing a dead bar.
                for (target, progress) in downloadStates where progress.isActive {
                    downloadStates.removeValue(forKey: target)
                }
                finishPendingSwitch()
                serviceSwitchingTo = nil
                queuedEngineSwitch = nil
                removingEngines = []
                removingModels = []
            case .connecting:
                break
            }

        case .notification(let title, let body):
            let content = UNMutableNotificationContent()
            content.title = title.normalizingEllipsis
            content.body = body.normalizingEllipsis
            content.sound = .default
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request)
        }
    }

    private func applyStateUpdate(phase: AppPhase, duration: Double, rms: Double, text: String?, statusText: String?) {
        let oldPhase = self.phase
        let normalizedStatus = (statusText ?? defaultStatusText(for: phase)).normalizingEllipsis
        self.phase = phase
        self.statusText = normalizedStatus
        if let text {
            self.lastText = text
        }
        self.rmsLevel = rms
        self.durationSeconds = duration

        switch phase {
        case .done:
            self.doneStatusText = normalizedStatus
        default:
            self.doneStatusText = ""
        }

        switch phase {
        case .error:
            latchError(normalizedStatus)
            if let field = pendingFieldCommit, Date().timeIntervalSince(field.sentAt) < 10 {
                // A model field the service refused: say so next to the field.
                fieldErrors[field.key] = normalizedStatus
                pendingFieldCommit = nil
            } else if let target = pendingEngineSwitch {
                // The service reports a failed or refused switch as an error.
                recordFailure(target: target, message: normalizedStatus)
                finishPendingSwitch()
            }
            removingEngines = []
            removingModels = []
        case .recording, .processing, .speaking, .done:
            // Any new activity replaces the stale error.
            clearLatchedError()
        case .idle:
            break
        }

        if phase != oldPhase {
            onPhaseChange?(phase)
        }
        onStateUpdate?(phase)
    }

    private func applyEngines(_ incoming: [EngineStatus], extras: EnginesStatusExtras) {
        engines = incoming.sorted { a, b in
            let ia = Self.engineOrder.firstIndex(of: a.id) ?? Int.max
            let ib = Self.engineOrder.firstIndex(of: b.id) ?? Int.max
            return ia == ib ? a.id < b.id : ia < ib
        }
        if let free = extras.freeDiskBytes { freeDiskBytes = free }
        serviceSwitchingTo = extras.switchingTo
        engineProblem = extras.problem
        mlxModels = extras.mlxModels
        qwenModels = extras.qwenModels
        kokoroStatus = extras.kokoro
        voiceModelStatuses = extras.voiceModels
        removingEngines = []
        removingModels = []

        if let target = pendingEngineSwitch, let engine = engine(target),
           engine.active, engine.isReadyToUse {
            targetErrors[target] = nil
            if lastFailedTarget == target { lastFailedTarget = nil }
            clearLatchedError()
            finishPendingSwitch()
        }

        // A failed download is cleared once that engine is active or on disk.
        for (target, progress) in downloadStates where progress.isFailed {
            if let engine = engine(target), engine.active || engine.downloaded {
                downloadStates.removeValue(forKey: target)
            }
        }
        sendQueuedSwitchIfIdle()
    }

    private func applyDownload(_ progress: DownloadProgress) {
        let target = progress.target
        downloadStates[target] = progress
        switch progress.phase {
        case "error":
            let fallback = progress.failedWhileLoading ? "Could not load the model." : "The download failed."
            recordFailure(target: target, message: progress.error.flatMap { $0.isEmpty ? nil : $0 } ?? fallback)
            if pendingEngineSwitch == target { finishPendingSwitch() }
        case "canceled":
            if pendingEngineSwitch == target { finishPendingSwitch() }
            targetErrors[target] = nil
            sendQueuedSwitchIfIdle()
        case "ready":
            targetErrors[target] = nil
            if lastFailedTarget == target { lastFailedTarget = nil }
        default:
            break
        }
        // Keep terminal states briefly so the card can show the outcome. A
        // new download for the same target within the delay must keep its
        // fresh bar, so only remove the same terminal snapshot.
        if progress.phase == "ready" || progress.phase == "canceled" {
            let terminalPhase = progress.phase
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2.5))
                guard let self else { return }
                if self.downloadStates[target]?.phase == terminalPhase {
                    self.downloadStates.removeValue(forKey: target)
                }
            }
        }
    }

    private func defaultStatusText(for phase: AppPhase) -> String {
        switch phase {
        case .idle: return ""
        case .recording: return "Recording…"
        case .processing: return "Transcribing…"
        case .done: return "Done"
        case .error: return "Something went wrong."
        case .speaking: return "Speaking…"
        }
    }

    // MARK: - Errors

    private func latchError(_ text: String) {
        latchedErrorText = text
        latchExpiry?.cancel()
        latchExpiry = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard let self, !Task.isCancelled, self.latchedErrorText == text else { return }
            self.latchedErrorText = ""
        }
    }

    func clearLatchedError() {
        latchExpiry?.cancel()
        latchExpiry = nil
        latchedErrorText = ""
    }

    private func recordFailure(target: String, message: String) {
        targetErrors[target] = message
        if !Self.voiceTargets.contains(target) { lastFailedTarget = target }
    }

    /// Why the last attempt for this engine or download failed, if it did.
    func failure(for target: String) -> String? {
        targetErrors[target]
    }

    /// Hides a failure the user has read. The service is not involved.
    func dismissFailure(for target: String) {
        targetErrors[target] = nil
        if lastFailedTarget == target { lastFailedTarget = nil }
        if downloadStates[target]?.isFailed == true {
            downloadStates.removeValue(forKey: target)
        }
    }

    // MARK: - Engine switching

    /// The engine a switch is running for, from this app or the service.
    var switchingEngineID: String? {
        pendingEngineSwitch ?? serviceSwitchingTo
    }

    /// Any engine download or switch is running. The service refuses a second
    /// one while busy, so every surface gates its controls on this.
    var isEngineOperationInFlight: Bool {
        switchingEngineID != nil || queuedEngineSwitch != nil || downloadStates.contains { key, value in
            !Self.voiceTargets.contains(key) && value.isActive
        }
    }

    /// An engine download that can be stopped to make room for another choice.
    var cancelableEngineDownload: DownloadProgress? {
        downloadStates.values.first { !Self.voiceTargets.contains($0.target) && $0.isActive && $0.canCancel }
    }

    /// Engine controls stay usable while a running download can be canceled:
    /// picking another engine cancels it first.
    var canStartEngineChange: Bool {
        connectionState == .connected && queuedEngineSwitch == nil
            && (!isEngineOperationInFlight || cancelableEngineDownload != nil)
    }

    /// Sends a switch the caller has already gated. See `gate(for:)`. When a
    /// cancelable download for another engine is running, it is canceled and
    /// this switch follows once the service confirms.
    func requestEngineSwitch(_ id: String) {
        guard connectionState == .connected, queuedEngineSwitch == nil else { return }
        if isEngineOperationInFlight {
            guard let running = cancelableEngineDownload, running.target != id else { return }
            queuedEngineSwitch = id
            ipcClient?.sendCancelDownload(running.target)
            return
        }
        targetErrors[id] = nil
        if lastFailedTarget == id { lastFailedTarget = nil }
        if downloadStates[id]?.isFailed == true { downloadStates.removeValue(forKey: id) }
        pendingEngineSwitch = id
        ipcClient?.sendEngineSwitch(id)
        // Only a guard against a service that never answers: every success,
        // failure and cancel arrives as a message and ends the switch sooner.
        pendingSwitchSafety?.cancel()
        pendingSwitchSafety = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(30 * 60))
            guard let self, !Task.isCancelled, self.pendingEngineSwitch == id else { return }
            self.finishPendingSwitch()
        }
    }

    private func finishPendingSwitch() {
        pendingSwitchSafety?.cancel()
        pendingSwitchSafety = nil
        pendingEngineSwitch = nil
    }

    private func sendQueuedSwitchIfIdle() {
        guard let queued = queuedEngineSwitch else { return }
        let stillBusy = switchingEngineID != nil
            || downloadStates.contains { !Self.voiceTargets.contains($0.key) && $0.value.isActive }
        guard !stillBusy else { return }
        queuedEngineSwitch = nil
        requestEngineSwitch(queued)
    }

    /// Asks the service to retry the engine in use: it downloads missing
    /// files or loads the engine again.
    func retryActiveEngine() {
        guard let id = activeEngine?.id else { return }
        requestEngineSwitch(id)
    }

    /// The active engine cannot transcribe: the service's reason.
    var activeEngineProblem: String? {
        guard connectionState == .connected else { return nil }
        return engineProblem
    }

    var activeEngineReady: Bool {
        activeEngine?.isReadyToUse == true && activeEngineProblem == nil
    }

    // MARK: - Model fields

    /// Sends a model id or folder. The service checks it and answers with an
    /// error when it is neither a known repo nor a usable folder.
    func commitModelField(section: String, key: String, value: String) {
        let fieldKey = "\(section).\(key)"
        fieldErrors[fieldKey] = nil
        pendingFieldCommit = (fieldKey, Date())
        ipcClient?.sendConfigUpdate(section: section, key: key, value: value)
    }

    func fieldError(section: String, key: String) -> String? {
        fieldErrors["\(section).\(key)"]
    }

    func dismissFieldError(section: String, key: String) {
        fieldErrors["\(section).\(key)"] = nil
    }

    func requestRemoveCache(_ id: String) {
        guard connectionState == .connected else { return }
        removingEngines.insert(id)
        ipcClient?.sendEngineRemoveCache(id)
    }

    /// Removes one downloaded model of a multi-model engine. The service
    /// refuses the one in use and folders the user owns.
    func requestRemoveModel(engine: String, model: String) {
        guard connectionState == .connected else { return }
        removingModels.insert("\(engine)/\(model)")
        ipcClient?.sendEngineRemoveCache(engine, model: model)
    }

    func isRemovingModel(engine: String, model: String) -> Bool {
        removingModels.contains("\(engine)/\(model)")
    }

    func cancelDownload(_ target: String) {
        ipcClient?.sendCancelDownload(target)
    }

    /// Fetch and load the voice model in use again after a failure.
    func retryVoiceDownload() {
        let target = activeVoiceTarget
        targetErrors[target] = nil
        if downloadStates[target]?.isFailed == true { downloadStates.removeValue(forKey: target) }
        ipcClient?.sendRetryDownload(target)
    }

    /// Download id of the voice model Read aloud uses.
    var activeVoiceTarget: String {
        switch config.tts.provider {
        case "phonon": return "phonon_tts"
        case "ming":   return "ming_tts"
        default:       return "kokoro_tts"
        }
    }

    /// Name of the voice model Read aloud uses.
    var activeVoiceModelName: String {
        switch config.tts.provider {
        case "phonon": return "Phonon"
        case "ming":   return "Ming-3.0"
        default:       return "Kokoro"
        }
    }

    /// Disk state of the voice model Read aloud uses.
    var activeVoiceStatus: VoiceModelStatus? {
        voiceModelStatuses[activeVoiceTarget] ?? (activeVoiceTarget == "kokoro_tts" ? kokoroStatus : nil)
    }

    /// What the voice model in use downloads, from the service when it knows.
    var voiceDownloadSizeText: String {
        if let bytes = activeVoiceStatus?.downloadSizeBytes, bytes > 0 { return Format.bytes(bytes) }
        switch config.tts.provider {
        case "phonon": return "about 110 MB"
        case "ming":   return "about 3 GB"
        default:       return "about 360 MB"
        }
    }

    // MARK: - Permissions

    /// Shows the macOS prompt for one permission.
    func requestPermission(_ kind: String) {
        guard let permission = Permission(rawValue: kind) else { return }
        awaitingPermissionKind = kind
        permission.ask { [weak self] in self?.refreshPermissions() }
    }

    /// Reads what macOS allows right now. While something is missing this
    /// looks again every moment, so a switch flipped in System Settings
    /// counts at once and nobody has to restart anything.
    func refreshPermissions() {
        let now = PermissionsStatus(
            microphone: Permission.microphone.state,
            accessibility: Permission.accessibility.state
        )
        let before = permissions
        if now != before { permissions = now }
        if let kind = awaitingPermissionKind, permissionState(kind) != nil,
           kind == "microphone" || now.accessibility == "granted" {
            awaitingPermissionKind = nil
        }
        // The engine sets up its keys and microphone once, when it starts.
        if let before, now != before, now.accessibility == "granted",
           now.microphone == "granted" || before.accessibility != "granted" {
            EngineHost.shared.restart()
        }
        permissionCheck?.cancel()
        guard now.microphone != "granted" || now.accessibility != "granted" else { return }
        permissionCheck = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            if !Task.isCancelled { self?.refreshPermissions() }
        }
    }

    /// "granted", "denied" or nil when not known yet.
    func permissionState(_ kind: String) -> String? {
        guard let permissions else { return nil }
        let value = kind == "microphone" ? permissions.microphone : permissions.accessibility
        return value == "granted" || value == "denied" ? value : nil
    }

    // MARK: - Service start

    /// Starts the voice engine. `serviceStartState` says how it went.
    func startService() {
        if case .starting = serviceStartState { return }
        do {
            try EngineHost.shared.start()
        } catch {
            engineFailed((error as? EngineHost.Failure)?.message ?? error.localizedDescription)
        }
    }

    /// The engine is on its way up; the connection follows in a moment.
    func engineIsStarting() {
        serviceStartState = .starting
        startWatchdog?.cancel()
        startWatchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(45))
            guard let self, !Task.isCancelled, self.connectionState != .connected,
                  self.serviceStartState == .starting else { return }
            self.engineFailed("The voice engine did not answer. Run lw log in Terminal to see why.")
        }
    }

    func engineFailed(_ reason: String) {
        startWatchdog?.cancel()
        serviceStartState = .failed(reason)
    }

    // MARK: - Notifications

    func requestNotificationAuthorizationIfNeeded() {
        guard !notificationAuthorizationRequested else { return }
        notificationAuthorizationRequested = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    // MARK: - Lookups

    func engine(_ id: String) -> EngineStatus? {
        engines.first { $0.id == id }
    }

    var activeEngine: EngineStatus? {
        engines.first { $0.active } ?? engine(config.transcription.engine)
    }

    /// Display name for an engine id or download target.
    func targetName(_ id: String) -> String {
        if id == "kokoro_tts" { return "Kokoro voice" }
        if id == "phonon_tts" { return "Phonon voice" }
        if id == "ming_tts" { return "Ming-3.0 voice" }
        if let engine = engine(id) {
            // The library's name alone does not say which model it is.
            if engine.isModelLibrary, let label = engine.modelLabel, !label.isEmpty {
                return "\(engine.name) (\(label))"
            }
            return engine.name
        }
        switch id {
        case "parakeet_v3":  return "Parakeet-TDT v3"
        case "qwen3_asr":    return "Qwen3-ASR"
        case "apple_speech": return "Apple SpeechTranscriber"
        case "whisperkit":   return "WhisperKit"
        case "mlx":          return "Model library"
        case "remote":       return "Remote server"
        default:             return id
        }
    }


    /// Host that recordings go to, when the active engine is off this Mac.
    var offDeviceHost: String? {
        guard let engine = activeEngine, engine.sendsAudioOffDevice else { return nil }
        return engine.host ?? engine.locationLabel ?? "a remote server"
    }

    /// The download the menu should show: engine downloads first.
    var prominentDownload: DownloadProgress? {
        let active = downloadStates.values.filter(\.isActive)
        return active.first { !Self.voiceTargets.contains($0.target) } ?? active.first
    }

    /// Service narration while idle ("Loading Qwen3-ASR…", permission
    /// results). "Ready" and the startup placeholder say nothing new.
    var idleStatusDetail: String? {
        let text = statusText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != "Ready", text != "Starting…", text != latchedErrorText else { return nil }
        return text
    }

    // MARK: - Menu bar

    var menuBarLook: MenuBarMark.Look {
        if connectionState != .connected, serviceStartState == .starting { return .working }
        if connectionState == .disconnected { return .offline }
        switch phase {
        case .idle:
            if missingPermission != nil { return .problem }
            if isEngineOperationInFlight { return .working }
            return activeEngineProblem == nil ? .idle : .problem
        case .recording: return .recording
        case .processing: return .transcribing
        case .done: return .done
        case .error: return .failed
        case .speaking: return .speaking
        }
    }

    /// What VoiceOver says for the menu bar item.
    var menuBarAccessibilityLabel: String {
        if connectionState != .connected, serviceStartState == .starting { return "Local Whisper, starting" }
        if connectionState == .disconnected { return "Local Whisper, service not running" }
        if connectionState == .connecting { return "Local Whisper, connecting" }
        switch phase {
        case .idle:
            if let missingPermission { return "Local Whisper, needs \(missingPermission.title) access" }
            if let id = switchingEngineID { return "Local Whisper, switching to \(targetName(id))" }
            if isEngineOperationInFlight { return "Local Whisper, downloading a model" }
            return activeEngineProblem == nil ? "Local Whisper, ready" : "Local Whisper, the speech engine needs attention"
        case .recording: return "Local Whisper, recording"
        case .processing: return "Local Whisper, transcribing"
        case .done: return "Local Whisper, done"
        case .error: return "Local Whisper, error"
        case .speaking: return "Local Whisper, speaking"
        }
    }

    var hasHistory: Bool {
        !history.isEmpty
    }

    var historyWithAudio: [HistoryEntry] {
        history.filter { $0.audioPath != nil }
    }
}

// MARK: - Ellipsis normalization

private extension String {
    /// Three-dot ellipses from Python status strings get mapped to the single
    /// Unicode ellipsis so everything the user sees uses one glyph.
    var normalizingEllipsis: String {
        replacingOccurrences(of: "...", with: "…")
    }
}

// MARK: - Connection state

enum ConnectionState: Sendable {
    case connecting
    case connected
    case disconnected

    var label: String {
        switch self {
        case .connecting:   return "Connecting…"
        case .connected:    return "Connected"
        case .disconnected: return "Not running"
        }
    }

    @MainActor
    var tone: Theme.Tone {
        switch self {
        case .connecting:   return .neutral
        case .connected:    return .success
        case .disconnected: return .warning
        }
    }
}
