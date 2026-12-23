// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import SwiftUI
import AppKit

// MARK: - Advanced panel (status + permissions + storage + diagnostics)

struct AdvancedPanel: View {
    @Environment(AppState.self) private var appState
    @State private var doctorError: String?

    var body: some View {
        PanelScaffold(
            title: "Advanced",
            subtitle: "Service status, permissions, storage, and diagnostics."
        ) {
            statusCard
            permissionsCard
            storageCard
            lifecycleCard
            diagnosticsCard
        }
    }

    // MARK: - Live status

    private var statusCard: some View {
        SettingsCard(
            icon: "antenna.radiowaves.left.and.right",
            title: "Live status",
            description: "What the running service is doing right now."
        ) {
            SettingRow(title: "Service") {
                HStack(spacing: Theme.Spacing.s) {
                    StatusPill(text: appState.connectionState.label, tone: appState.connectionState.tone)
                    Button("Restart") {
                        appState.ipcClient?.sendAction("restart")
                    }
                    .buttonStyle(.ink)
                    .disabled(appState.connectionState != .connected)
                    .help("Relaunch the background recording / transcription service. Reloads models cleanly.")
                }
            }
            SettingRow(title: "Engine") {
                Text(engineDisplay)
                    .font(Theme.Typography.body)
                    .foregroundStyle(Theme.TextColor.secondary)
                    .multilineTextAlignment(.trailing)
            }
            SettingRow(title: "Grammar") {
                Text(backendDisplay)
                    .font(Theme.Typography.body)
                    .foregroundStyle(Theme.TextColor.secondary)
            }
        }
    }

    private var engineDisplay: String {
        let name = appState.activeEngine?.name ?? appState.targetName(appState.config.transcription.engine)
        if let host = appState.offDeviceHost { return "\(name) · \(host)" }
        return "\(name) · this Mac"
    }

    private var backendDisplay: String {
        guard appState.config.grammar.enabled else { return "Disabled" }
        switch appState.config.grammar.backend {
        case "apple_intelligence": return "Apple Intelligence"
        case "ollama":             return "Ollama"
        case "lm_studio":          return "LM Studio"
        default:                   return appState.config.grammar.backend
        }
    }

    // MARK: - Permissions

    private var permissionsCard: some View {
        SettingsCard(
            icon: "lock.shield",
            title: "Permissions",
            description: "Ask macOS for the access needed by global dictation."
        ) {
            PermissionRow(kind: "microphone", title: "Microphone", icon: "mic.fill")
            PermissionRow(kind: "accessibility", title: "Accessibility", icon: "keyboard.fill")

            WideRow {
                InlineNotice(
                    kind: .info,
                    text: "Use these when macOS did not show the prompt during setup. If access was denied before, the matching System Settings page opens."
                )
            }
        }
    }

    // MARK: - Storage

    private var storageCard: some View {
        SettingsCard(
            icon: "internaldrive",
            title: "Storage",
            description: "Where Local Whisper writes audio backups, transcripts, and config."
        ) {
            SettingRow(
                title: "Backup directory",
                subtitle: "Transcription history and audio recordings live here. Restart required after changing."
            ) {
                DeferredTextField(label: "Backup directory", placeholder: "~/.whisper", initialValue: appState.config.backup.directory) { v in
                    let trimmed = v.trimmingCharacters(in: .whitespaces)
                    // An empty directory would send history to the service's
                    // working directory — refuse rather than persist garbage.
                    guard !trimmed.isEmpty else { return }
                    appState.config.backup.directory = trimmed
                    appState.ipcClient?.sendConfigUpdate(section: "backup", key: "directory", value: trimmed)
                }
                .inkField()
                .frame(width: 260)
            }

            WideRow {
                HStack(spacing: Theme.Spacing.s) {
                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: AppDirectories.backupRoot(appState.config)))
                    } label: {
                        Label("Open backup folder", systemImage: "folder")
                    }
                    Button {
                        NSWorkspace.shared.selectFile(AppDirectories.config, inFileViewerRootedAtPath: "")
                    } label: {
                        Label("Show config.toml", systemImage: "doc.text.magnifyingglass")
                    }
                }
            }

            SettingRow(
                title: "Speech models",
                subtitle: modelsSubtitle
            ) {
                Button {
                    let path = FileManager.default.fileExists(atPath: AppDirectories.models)
                        ? AppDirectories.models : AppDirectories.whisper
                    NSWorkspace.shared.open(URL(fileURLWithPath: path))
                } label: {
                    Label("Open models folder", systemImage: "folder")
                }
            }

            WideRow {
                InlineNotice(
                    kind: .info,
                    text: "Each engine card on the Transcription panel shows its folder. Models in your own folders stay where they are, and macOS keeps Apple SpeechTranscriber languages itself."
                )
            }
        }
    }

    private var modelsSubtitle: String {
        // Engines with several models report each one in their own list.
        let multiModel: Set<String> = appState.qwenModels.isEmpty ? ["mlx"] : ["mlx", "qwen3_asr"]
        let single = appState.engines
            .filter { $0.downloaded && !$0.isAppleManaged && !$0.isRemote && !$0.isFolder && !multiModel.contains($0.id) }
            .compactMap(\.sizeMb)
        let catalogs = (appState.mlxModels + appState.qwenModels).filter(\.downloaded).compactMap(\.sizeMb)
        let used = (single + catalogs).reduce(0, +)
        var line = "Downloaded models live in \(Format.path(AppDirectories.models))."
        if used > 0 { line += " They use \(Format.megabytes(used))." }
        if let free = appState.freeDiskBytes { line += " \(Format.bytes(free)) is free." }
        return line
    }

    // MARK: - Lifecycle

    private var lifecycleCard: some View {
        SettingsCard(
            icon: "memorychip",
            title: "Model lifecycle",
            description: "Balance memory pressure against first-word latency."
        ) {
            SettingRow(
                title: "Unload models after idle",
                subtitle: "Lower values free memory sooner; higher values make the next dictation start faster. 0 keeps models loaded."
            ) {
                StepperRowControl(
                    value: appState.config.service.idleUnloadMinutes,
                    range: 0...240,
                    step: 5,
                    display: idleUnloadLabel,
                    displayWidth: 60
                ) { value in
                    appState.config.service.idleUnloadMinutes = value
                    appState.ipcClient?.sendConfigUpdate(section: "service", key: "idle_unload_minutes", value: value)
                }
            }
        }
    }

    private var idleUnloadLabel: String {
        let minutes = appState.config.service.idleUnloadMinutes
        return minutes == 0 ? "Never" : "\(minutes)m"
    }

    // MARK: - Diagnostics

    private var diagnosticsCard: some View {
        SettingsCard(
            icon: "stethoscope",
            title: "Diagnostics",
            description: "Inspect the running service and its environment."
        ) {
            WideRow {
                HStack(spacing: Theme.Spacing.s) {
                    Button {
                        let path = (NSHomeDirectory() as NSString).appendingPathComponent(".whisper/service.log")
                        NSWorkspace.shared.open(URL(fileURLWithPath: path))
                    } label: {
                        Label("Open service log", systemImage: "doc.plaintext")
                    }
                    Button {
                        runWhInTerminal("doctor")
                    } label: {
                        Label("Run wh doctor", systemImage: "stethoscope")
                    }
                }

                if let doctorError {
                    InlineNotice(kind: .warning, text: doctorError)
                }

                InlineNotice(
                    kind: .info,
                    text: "If something feels off, the doctor checks dependencies, models, permissions, and the service. To update, use Check for updates in the menu bar."
                )
            }
        }
    }

    /// Opens Terminal with a small command file. Terminal runs .command files
    /// on open, which needs no Apple Events permission.
    private func runWhInTerminal(_ command: String) {
        doctorError = nil
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("local-whisper-\(command).command")
        let script = "#!/bin/zsh -l\nwh \(command)\n"
        do {
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        } catch {
            doctorError = "Could not prepare the command. Open Terminal and run wh \(command)."
            return
        }
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            doctorError = "Terminal was not found. Run wh \(command) in your terminal app."
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: configuration) { _, error in
            guard error != nil else { return }
            Task { @MainActor in
                doctorError = "Terminal did not open. Run wh \(command) in your terminal app."
            }
        }
    }
}

// MARK: - Permission row

/// One permission with its last known state and a request button. The
/// service owns the grants, so the state comes from its replies.
private struct PermissionRow: View {
    @Environment(AppState.self) private var appState
    let kind: String
    let title: String
    let icon: String

    var body: some View {
        SettingRow(title: title, subtitle: stateText) {
            Button {
                appState.requestPermission(kind)
            } label: {
                Label(appState.permissionState(kind) == "granted" ? "Check again" : "Request access", systemImage: icon)
            }
            .disabled(appState.connectionState != .connected)
            .accessibilityLabel("Request \(title.lowercased()) access")
        }
    }

    private var stateText: String {
        if appState.connectionState != .connected { return "Start the service to check this." }
        if appState.awaitingPermissionKind == kind { return "Waiting for macOS…" }
        switch appState.permissionState(kind) {
        case "granted": return "Allowed."
        case "denied": return "Not allowed. Turn on Local Whisper in System Settings, Privacy & Security, \(title)."
        default: return "Not decided yet. Request access to see the macOS prompt."
        }
    }
}
