// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import SwiftUI
import AppKit

// MARK: - Transcription panel
//
// One "Speech-to-text model" section with a card per engine. Every card says
// where its model runs, where its files are, what it would download, and what
// is happening to it right now. The active engine's knobs render below.

struct TranscriptionPanel: View {
    @Environment(AppState.self) private var appState

    private var activeEngine: String { appState.config.transcription.engine }

    var body: some View {
        PanelScaffold(
            title: "Transcription",
            subtitle: "Choose where speech becomes text: a model on this Mac, or one on a server you pick."
        ) {
            ModelsSection(
                remoteSetupOpen: appState.showRemoteSetup,
                modelLibraryOpen: appState.showModelLibrary,
                onToggleRemoteSetup: { appState.showRemoteSetup.toggle() },
                onToggleModelLibrary: { appState.showModelLibrary.toggle() }
            )
            switch activeEngine {
            case "parakeet_v3": ParakeetSection()
            case "qwen3_asr":   Qwen3Section()
            case "mlx":         MLXSection()
            case "apple_speech": AppleSpeechSection()
            case "whisperkit":  WhisperKitSection()
            default:            EmptyView()
            }
            // These two have to be set up before they are used, so their
            // settings can be opened while another engine is still active.
            if activeEngine != "mlx" && appState.showModelLibrary {
                MLXSection()
            }
            if activeEngine == "remote" || appState.showRemoteSetup {
                RemoteSection()
            }
        }
    }
}

// MARK: - Models section

/// The engine list. Also used by onboarding, where "Set up" opens Settings.
struct ModelsSection: View {
    @Environment(AppState.self) private var appState
    let remoteSetupOpen: Bool
    var modelLibraryOpen: Bool = false
    let onToggleRemoteSetup: () -> Void
    var onToggleModelLibrary: (() -> Void)? = nil

    @State private var removalTarget: EngineStatus? = nil
    @State private var remoteConsent: RemoteConsent? = nil
    @State private var downloadConsent: DownloadConsent? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s + 2) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                Image(systemName: "cpu")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.TextColor.secondary)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Speech-to-text model")
                        .font(Theme.Typography.sectionHeader)
                        .accessibilityAddTraits(.isHeader)
                    Text(headerDetail)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 2)

            if appState.engines.isEmpty {
                VStack(spacing: 0) {
                    EmptyStateView(
                        icon: appState.connectionState == .disconnected ? "bolt.slash" : "antenna.radiowaves.left.and.right",
                        title: appState.connectionState == .disconnected ? "Service not running" : "Waiting for the service…",
                        message: appState.connectionState == .disconnected
                            ? "Start it from the Local Whisper menu. Engines appear once it is running."
                            : "Engines appear once the background service is connected."
                    )
                }
                .cardSurface()
            } else {
                VStack(spacing: Theme.Spacing.s) {
                    ForEach(Array(appState.engines.enumerated()), id: \.element.id) { index, engine in
                        EngineCard(
                            engine: engine,
                            download: appState.downloadStates[engine.id],
                            failure: appState.failure(for: engine.id),
                            problem: engine.active ? appState.activeEngineProblem : nil,
                            isSwitching: (appState.switchingEngineID == engine.id || appState.queuedEngineSwitch == engine.id)
                                && appState.downloadStates[engine.id]?.isActive != true,
                            isQueued: appState.queuedEngineSwitch == engine.id,
                            controlsDisabled: !appState.canStartEngineChange,
                            isRemoving: appState.removingEngines.contains(engine.id),
                            remoteSetupOpen: remoteSetupOpen,
                            modelLibraryOpen: modelLibraryOpen,
                            onSwitch: { beginSwitch(to: $0) },
                            onRetryActive: { retryActive(engine) },
                            onRequestRemove: { removalTarget = $0 },
                            onToggleRemoteSetup: onToggleRemoteSetup,
                            onToggleModelLibrary: onToggleModelLibrary
                        )
                        .arrives(index)
                    }
                }
            }
        }
        .confirmationDialog(
            removalTitle,
            isPresented: Binding(
                get: { removalTarget != nil },
                set: { if !$0 { removalTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(removalButtonLabel, role: .destructive) {
                if let target = removalTarget {
                    appState.requestRemoveCache(target.id)
                }
                removalTarget = nil
            }
            Button("Cancel", role: .cancel) { removalTarget = nil }
        } message: {
            Text(removalMessage)
        }
        .confirmationDialog(
            remoteConsent?.title ?? "",
            isPresented: Binding(
                get: { remoteConsent != nil },
                set: { if !$0 { remoteConsent = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(remoteConsent?.confirmLabel ?? "Use remote server") {
                if let consent = remoteConsent { appState.requestEngineSwitch(consent.engineID) }
                remoteConsent = nil
            }
            Button("Cancel", role: .cancel) { remoteConsent = nil }
        } message: {
            Text(remoteConsent?.message ?? "")
        }
        .confirmationDialog(
            downloadConsent?.title ?? "",
            isPresented: Binding(
                get: { downloadConsent != nil },
                set: { if !$0 { downloadConsent = nil } }
            ),
            titleVisibility: .visible
        ) {
            if downloadConsent?.notEnoughSpace == true {
                Button("OK", role: .cancel) { downloadConsent = nil }
            } else {
                Button(downloadConsent?.confirmLabel ?? "Download") {
                    if let consent = downloadConsent { appState.requestEngineSwitch(consent.engineID) }
                    downloadConsent = nil
                }
                Button("Cancel", role: .cancel) { downloadConsent = nil }
            }
        } message: {
            Text(downloadConsent?.message ?? "")
        }
    }

    private var headerDetail: String {
        var line = "Only the remote server sends recordings off this Mac."
        if let free = appState.freeDiskBytes {
            line += " \(Format.bytes(free)) free for models."
        }
        return line
    }

    /// One gate for every surface: see `AppState.gate(for:)`.
    private func beginSwitch(to id: String) {
        switch appState.gate(for: id) {
        case .proceed:
            appState.requestEngineSwitch(id)
        case .alreadyActive, .unavailable:
            break
        case .needsSetup:
            if !remoteSetupOpen { onToggleRemoteSetup() }
        case .confirmRemote(let consent):
            remoteConsent = consent
        case .confirmDownload(let consent):
            downloadConsent = consent
        }
    }

    /// The engine in use cannot transcribe. A missing model goes through the
    /// download confirmation; anything else is retried straight away, which
    /// is how the service tries again.
    private func retryActive(_ engine: EngineStatus) {
        if !engine.downloaded && engine.serviceDownloads,
           let consent = appState.downloadConsent(engineID: engine.id, name: engine.name, sizeBytes: engine.downloadSizeBytes) {
            downloadConsent = consent
            return
        }
        appState.requestEngineSwitch(engine.id)
    }

    private var removalTitle: String {
        guard let target = removalTarget else { return "" }
        return target.isAppleManaged
            ? "Release the \(target.name) language?"
            : "Remove the \(target.name) model files?"
    }

    private var removalMessage: String {
        guard let target = removalTarget else { return "" }
        if target.isAppleManaged {
            return "Local Whisper stops reserving this language. macOS decides when the shared files are deleted, so the card may still show it as downloaded."
        }
        var line = "The model downloads again the next time you use it. This frees disk space, not memory."
        if let mb = target.sizeMb, mb > 0 { line = "Frees \(Format.megabytes(mb)). " + line }
        return line
    }

    private var removalButtonLabel: String {
        removalTarget?.isAppleManaged == true ? "Release" : "Remove"
    }
}

// MARK: - Engine card

private struct EngineCard: View {
    let engine: EngineStatus
    let download: DownloadProgress?
    /// Why the last attempt failed, until retried or dismissed.
    let failure: String?
    /// Why the engine in use cannot transcribe right now. Live service state.
    let problem: String?
    /// A switch to THIS engine is in flight without a progress stream.
    let isSwitching: Bool
    /// Waiting for another download to stop before this switch is sent.
    let isQueued: Bool
    /// Not connected, or an engine operation is running that cannot be
    /// canceled: the service would refuse.
    let controlsDisabled: Bool
    let isRemoving: Bool
    /// The remote server settings card is open below the list.
    let remoteSetupOpen: Bool
    /// The model library settings card is open below the list.
    let modelLibraryOpen: Bool
    let onSwitch: (String) -> Void
    let onRetryActive: () -> Void
    let onRequestRemove: (EngineStatus) -> Void
    let onToggleRemoteSetup: () -> Void
    let onToggleModelLibrary: (() -> Void)?

    @Environment(AppState.self) private var appState
    @State private var hovering = false

    private var activeDownload: DownloadProgress? {
        guard let download, download.isActive else { return nil }
        return download
    }

    /// A finished download flashes its outcome for a moment.
    private var finishedDownload: DownloadProgress? {
        guard let download, download.phase == "ready" || download.phase == "canceled" else { return nil }
        return download
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(alignment: .center, spacing: Theme.Spacing.m) {
                SectionIcon(
                    symbol: iconName,
                    isActive: engine.active && problem == nil,
                    diameter: 34,
                    fontSize: 15
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: Theme.Spacing.xs + 2) {
                        Text(engine.name)
                            .font(Theme.Typography.bodyEmphasized)
                        StatusPill(text: pillText, tone: pillTone)
                    }
                    if !engine.description.isEmpty {
                        Text(engine.description)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Theme.TextColor.secondary)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    metaLine
                    filesLine
                    if let message = engine.message, !message.isEmpty, problem == nil {
                        Text(message)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(engine.hasUnusableModel ? Theme.Tone.warning.color : Theme.TextColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
                .help(sourceHelp)

                Spacer(minLength: Theme.Spacing.s)

                actionButtons
            }
            .padding(Theme.Spacing.m)

            if let progress = activeDownload ?? finishedDownload {
                DownloadProgressBar(
                    progress: progress,
                    subject: engine.name,
                    showsBytes: engine.id != "apple_speech",
                    showsLine: false
                )
                    .padding(.horizontal, Theme.Spacing.m)
                    .padding(.bottom, Theme.Spacing.m)
                    .padding(.top, -Theme.Spacing.xs)
            }

            if let problem, activeDownload == nil, !isSwitching {
                FailureNotice(
                    title: "\(engine.name) cannot transcribe right now",
                    reason: problem,
                    retryLabel: nil,
                    onRetry: nil,
                    onDismiss: nil
                )
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.bottom, Theme.Spacing.m)
                .padding(.top, -Theme.Spacing.xs)
            } else if let failure, activeDownload == nil, !isSwitching {
                FailureNotice(
                    title: failureTitle,
                    reason: failure,
                    retryLabel: nil,
                    onRetry: nil,
                    onDismiss: { appState.dismissFailure(for: engine.id) }
                )
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.bottom, Theme.Spacing.m)
                .padding(.top, -Theme.Spacing.xs)
            }
        }
        .background(cardShape.fill(engine.active ? Theme.Brand.accent.opacity(0.13) : Theme.Surface.card))
        // The download runs along the card's own bottom edge.
        .overlay(alignment: .bottom) {
            if let progress = activeDownload {
                InkLinearProgress(fraction: progress.knownFraction, height: 3)
                    .transition(.opacity)
                    .accessibilityElement()
                    .accessibilityLabel("\(engine.name) download")
                    .accessibilityValue(progress.knownFraction.map { "\(Int($0 * 100)) percent" } ?? "")
            }
        }
        .clipShape(cardShape)
        .overlay(cardShape.strokeBorder(
            engine.active ? Theme.Brand.accent : (hovering ? Theme.Surface.controlStroke : Theme.Surface.stroke),
            lineWidth: 1
        ))
        .onHover { hovering = $0 }
        .animation(Theme.Motion.hover, value: hovering)
        .motion(Theme.Motion.page, value: engine.active)
        .motion(Theme.Motion.page, value: activeDownload == nil)
        .motion(Theme.Motion.page, value: failure)
        .accessibilityElement(children: .contain)
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
    }

    private var needsKey: Bool {
        engine.location == "internet" && engine.hasKey == false
    }

    private var failureTitle: String {
        if download?.failedWhileLoading == true { return "Could not load \(engine.name)" }
        if engine.active { return "The last change did not apply" }
        if engine.downloaded || engine.isRemote || engine.isAppleManaged || engine.isFolder {
            return "Could not switch to \(engine.name)"
        }
        return "Download failed"
    }

    private var iconName: String {
        switch engine.id {
        case "parakeet_v3": return "waveform.badge.mic"
        case "qwen3_asr":   return "sparkle"
        case "mlx":         return "books.vertical"
        case "apple_speech": return "apple.logo"
        case "whisperkit":  return "server.rack"
        case "remote":      return "network"
        default:            return "cpu"
        }
    }

    // MARK: Where it runs

    /// One line: where the model runs, then the single most useful fact.
    private var metaLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: locationIcon)
                .font(.system(size: 10, weight: .medium))
                .accessibilityHidden(true)
            Text(locationText)
                .font(Theme.Typography.captionEmphasized)
            if let fact = metaFact {
                Text("· \(fact)")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(engine.sendsAudioOffDevice ? Theme.Tone.warning.color : Theme.TextColor.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Runs on \(locationText)" + (metaFact.map { ". \($0)" } ?? ""))
    }

    private var locationIcon: String {
        switch engine.location {
        case "internet": return "globe"
        case "lan":      return "wifi"
        default:         return engine.isRemote && engine.host == nil ? "questionmark.circle" : "laptopcomputer"
        }
    }

    private var locationText: String {
        if engine.isRemote {
            guard let host = engine.host, !host.isEmpty else { return "Hosted elsewhere" }
            switch engine.location {
            case "internet": return "Internet"
            case "lan":      return "Local network"
            default:         return "This Mac"
            }
        }
        return "This Mac"
    }

    /// The fact after the location chip: size on disk, download size, the
    /// server and model, or the language macOS manages.
    private var metaFact: String? {
        if engine.isRemote {
            guard let host = engine.host, !host.isEmpty else { return "not set up" }
            if let model = engine.model, !model.isEmpty { return "\(host) · \(model)" }
            return host
        }
        if engine.isAppleManaged {
            var parts = ["managed by macOS"]
            if let locale = engine.locale, !locale.isEmpty {
                parts.append(Locale.current.localizedString(forIdentifier: locale) ?? locale)
            }
            return parts.joined(separator: " · ")
        }
        var parts: [String] = []
        // The library's name says nothing about which model it holds.
        if engine.isModelLibrary, let label = engine.modelLabel, !label.isEmpty {
            parts.append(label)
        }
        if engine.isFolder {
            parts.append("your folder")
        } else if engine.downloaded {
            if let mb = engine.sizeMb, mb > 0 { parts.append("\(Format.megabytes(mb)) on disk") }
        } else if engine.downloadStatus == "partial", let left = engine.downloadSizeBytes {
            parts.append("\(Format.bytes(left)) left to download")
        } else if engine.serviceDownloads {
            parts.append(engine.downloadSizeBytes.map { "\(Format.bytes($0)) download" } ?? "not downloaded")
        } else if engine.managedBy == "whisperkit" {
            parts.append("downloads on first use")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The model's source, kept out of the card text.
    private var sourceHelp: String {
        if let repo = engine.hfRepo, !repo.isEmpty, !engine.isFolder {
            return "From Hugging Face: \(repo)"
        }
        return engine.description
    }

    /// The folder that holds the model, once it is on this Mac.
    @ViewBuilder
    private var filesLine: some View {
        if !engine.isRemote, !engine.isAppleManaged, engine.downloaded || engine.isFolder,
           let dir = engine.cacheDir, !dir.isEmpty, FileManager.default.fileExists(atPath: dir) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(Format.path(dir))
                        .font(Theme.Typography.monoSmall)
                        .foregroundStyle(Theme.TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Button {
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: dir)
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.inkQuiet)
                    .help("Show in Finder")
                    .accessibilityLabel("Show \(engine.name) files in Finder")
                }
                if FileManager.default.isUbiquitousItem(at: URL(fileURLWithPath: dir)) {
                    Label("This folder syncs to iCloud Drive.", systemImage: "icloud")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.Tone.warning.color)
                }
            }
        }
    }

    // MARK: State

    private var pillText: String {
        if let d = activeDownload {
            switch d.phase {
            case "preparing": return engine.downloaded ? "Loading" : "Preparing"
            case "downloading": return "Downloading"
            case "verifying": return "Verifying"
            default: return "Loading"
            }
        }
        if let d = finishedDownload { return d.phase == "ready" ? "Ready" : "Canceled" }
        if isRemoving { return engine.isAppleManaged ? "Releasing" : "Removing" }
        if isQueued { return "Waiting" }
        if isSwitching {
            if engine.isAppleManaged && !engine.downloaded { return "Downloading" }
            return engine.isReadyToUse ? "Switching" : "Starting"
        }
        if problem != nil { return "In use · not working" }
        if failure != nil && !engine.active { return "Failed" }
        if engine.downloadStatus == "folder_missing" { return "Folder missing" }
        if engine.downloadStatus == "invalid" { return "Invalid model" }
        if engine.active { return engine.isReadyToUse ? "In use" : "In use · files missing" }
        if engine.isRemote {
            guard engine.isConfiguredRemote else { return "Not set up" }
            // Internet services want a key; the service explains on switch.
            return needsKey ? "No key" : "Ready"
        }
        if engine.available == false { return "Unavailable" }
        if engine.isFolder && engine.downloaded { return "Ready" }
        if engine.downloaded { return "Downloaded" }
        if engine.downloadStatus == "downloading" { return "macOS is downloading" }
        if engine.downloadStatus == "partial" { return "Partly downloaded" }
        return "Not downloaded"
    }

    private var pillTone: Theme.Tone {
        if activeDownload != nil || isSwitching || isRemoving || isQueued { return .info }
        if let d = finishedDownload { return d.phase == "ready" ? .success : .warning }
        if problem != nil { return .danger }
        if failure != nil && !engine.active { return .danger }
        if engine.downloadStatus == "invalid" { return .danger }
        if engine.downloadStatus == "folder_missing" { return .warning }
        if engine.active { return engine.isReadyToUse ? .success : .warning }
        if engine.isRemote {
            guard engine.isConfiguredRemote else { return .neutral }
            return needsKey ? .warning : .info
        }
        if engine.available == false { return .warning }
        if engine.downloaded { return .info }
        if engine.downloadStatus == "partial" { return .warning }
        return .neutral
    }

    // MARK: Actions

    @ViewBuilder
    private var actionButtons: some View {
        if let d = activeDownload {
            if d.canCancel {
                Button {
                    appState.cancelDownload(engine.id)
                } label: {
                    HStack(spacing: 6) {
                        if let fraction = d.knownFraction {
                            Text("\(Int(fraction * 100))%")
                                .monospacedDigit()
                                .foregroundStyle(Theme.TextColor.secondary)
                        }
                        Text("Cancel")
                    }
                }
                .buttonStyle(.ink)
                .controlSize(.small)
                .accessibilityLabel("Cancel the \(engine.name) download")
                .help("Stop this download and keep the current engine. It resumes from where it stopped next time.")
            } else {
                InkSpinner()
                    .accessibilityLabel(d.phase == "verifying" ? "Checking the files" : "Loading the model")
            }
        } else if isSwitching || isRemoving {
            HStack(spacing: Theme.Spacing.xs + 2) {
                InkSpinner()
                    .accessibilityHidden(true)
                Text(busyLabel)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
            }
            .accessibilityElement(children: .combine)
        } else if engine.active {
            HStack(spacing: Theme.Spacing.xs) {
                setupButton
                if problem != nil || (!engine.isReadyToUse && engine.serviceDownloads) {
                    Button(activeRetryLabel) { onRetryActive() }
                        .buttonStyle(.inkPrimary)
                        .controlSize(.small)
                        .disabled(controlsDisabled)
                        .help(activeRetryLabel == "Try again"
                              ? "Asks the service to load \(engine.name) again."
                              : "Downloads the missing model files, then loads \(engine.name).")
                }
                if problem == nil {
                    ChoiceMark(isOn: true)
                        .padding(.leading, Theme.Spacing.xs)
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                        .help("This engine is in use.")
                }
            }
        } else if engine.isRemote {
            HStack(spacing: Theme.Spacing.xs) {
                if engine.isConfiguredRemote {
                    Button(failure == nil ? "Use" : "Retry") { onSwitch(engine.id) }
                        .buttonStyle(.ink)
                        .controlSize(.small)
                        .disabled(controlsDisabled)
                        .help("Checks the server, then switches dictation to it.")
                }
                setupButton
            }
        } else if engine.available == false || engine.hasUnusableModel {
            HStack(spacing: Theme.Spacing.xs) {
                setupButton
                Button(engine.hasUnusableModel ? "Use" : "Unavailable") {}
                    .buttonStyle(.ink)
                    .controlSize(.small)
                    .disabled(true)
                    .help(engine.message ?? "Not available on this Mac.")
            }
        } else {
            HStack(spacing: Theme.Spacing.xs) {
                setupButton
                Button(primaryLabel) { onSwitch(engine.id) }
                    .buttonStyle(.ink)
                    .controlSize(.small)
                    .disabled(controlsDisabled)
                    .help(primaryHelp)
                if engine.downloaded && engine.removable != false && !engine.isFolder {
                    Button(role: .destructive) {
                        onRequestRemove(engine)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.inkQuiet)
                    .controlSize(.small)
                    .disabled(controlsDisabled)
                    .help(engine.isAppleManaged ? "Stop reserving this language model." : "Remove this model's files from this Mac.")
                    .accessibilityLabel(engine.isAppleManaged ? "Release \(engine.name) language" : "Remove \(engine.name) model files")
                }
            }
        }
    }

    /// Opens the settings that must be filled in before use: the remote
    /// server's address, or which model the library should use.
    @ViewBuilder
    private var setupButton: some View {
        if engine.isRemote {
            if engine.isConfiguredRemote || remoteSetupOpen || engine.active {
                Button(remoteSetupOpen ? "Hide settings" : "Edit") { onToggleRemoteSetup() }
                    .buttonStyle(.ink)
                    .controlSize(.small)
                    .help("Server address, API key and model.")
            } else {
                Button("Set up") { onToggleRemoteSetup() }
                    .buttonStyle(.ink)
                    .controlSize(.small)
                    .help("Server address, API key and model.")
            }
        } else if engine.isModelLibrary, !engine.active, let onToggleModelLibrary {
            Button(modelLibraryOpen ? "Hide models" : "Choose model") { onToggleModelLibrary() }
                .buttonStyle(.ink)
                .controlSize(.small)
                .help("Pick which model the library downloads and uses.")
        }
    }

    private var activeRetryLabel: String {
        !engine.downloaded && engine.serviceDownloads
            ? (engine.downloadStatus == "partial" ? "Resume download" : "Download")
            : "Try again"
    }

    private var busyLabel: String {
        if isRemoving { return engine.isAppleManaged ? "Releasing…" : "Removing…" }
        if isQueued { return "Stopping the other download…" }
        if engine.isAppleManaged && !engine.downloaded { return "macOS is downloading…" }
        if !engine.serviceDownloads && !engine.downloaded && !engine.isRemote { return "Starting, can take minutes…" }
        return "Switching…"
    }

    private var primaryLabel: String {
        // Downloads resume where they stopped, so a partial one says so even
        // after a failure.
        if engine.downloadStatus == "partial" && engine.serviceDownloads { return "Resume download" }
        if failure != nil { return "Retry" }
        if engine.downloaded { return "Use" }
        if engine.isAppleManaged { return "Download & use" }
        if !engine.serviceDownloads { return "Use" }
        return "Download & use"
    }

    private var primaryHelp: String {
        if engine.downloaded { return "Switch dictation to \(engine.name)." }
        if engine.isAppleManaged { return engine.message ?? "macOS downloads the language model, then dictation switches to it." }
        if !engine.serviceDownloads {
            return engine.managedBy == "whisperkit"
                ? "whisperkit-cli downloads the model on first use. Install whisperkit-cli first."
                : "Switch dictation to \(engine.name)."
        }
        return "Downloads the model to this Mac, then switches dictation to it. You can keep dictating meanwhile."
    }
}
