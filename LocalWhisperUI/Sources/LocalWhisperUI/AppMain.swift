// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import SwiftUI
import AppKit
import ServiceManagement

// MARK: - Shared app state (singleton for delegate bridge)

@MainActor
let sharedAppState = AppState()

// MARK: - Window identifiers

enum AppWindowID {
    static let settings = "settings"
    static let onboarding = "onboarding"
}

// MARK: - Debug launch flags
//
// Development / screenshot-tooling switches; harmless in normal launches.
//   --settings [panel]   open the settings window at launch (panel = rawValue)
//   --onboarding         present onboarding even when already completed
//   --panel-preview      open the menu bar panel content in a plain window
//   --appearance light|dark   force the app's appearance
//   --snapshot <folder>  render every panel to PNG files off screen, then quit

enum LaunchFlags {
    static let openSettings = CommandLine.arguments.contains("--settings")
    static let showOnboarding = CommandLine.arguments.contains("--onboarding")
    static let panelPreview = CommandLine.arguments.contains("--panel-preview")
    static let removeLoginItem = CommandLine.arguments.contains("--remove-login-item")

    static var isDebugLaunch: Bool {
        openSettings || showOnboarding || panelPreview
            || CommandLine.arguments.contains("--appearance")
            || CommandLine.arguments.contains("--snapshot")
    }

    static var initialPanel: SettingsSection? {
        guard let index = CommandLine.arguments.firstIndex(of: "--settings"),
              index + 1 < CommandLine.arguments.count else { return nil }
        return SettingsSection(rawValue: CommandLine.arguments[index + 1])
    }

    static var forcedAppearance: NSAppearance? {
        guard let index = CommandLine.arguments.firstIndex(of: "--appearance"),
              index + 1 < CommandLine.arguments.count else { return nil }
        switch CommandLine.arguments[index + 1] {
        case "light": return NSAppearance(named: .aqua)
        case "dark":  return NSAppearance(named: .darkAqua)
        default:      return nil
        }
    }
}

// MARK: - App delegate

final class AppDelegate: NSObject, NSApplicationDelegate, @unchecked Sendable {
    private var overlayController: OverlayWindowController?
    private var wakeObserver: NSObjectProtocol?
    private var terminationSignal: DispatchSourceSignal?

    func applicationWillFinishLaunching(_ notification: Notification) {
        if LaunchFlags.removeLoginItem {
            // lw uninstall: only the app can take itself out of the login items.
            try? SMAppService.mainApp.unregister()
            exit(EXIT_SUCCESS)
        }
        PlexFont.register()
        // One menu bar app at a time: two would each run an engine. The copy
        // that was here first keeps running; this one leaves.
        // Debug and screenshot launches run beside the real app on purpose.
        if LaunchFlags.isDebugLaunch { return }
        if SingleInstance.olderInstanceIsRunning() {
            exit(EXIT_SUCCESS)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let state = sharedAppState
        // Notification permission is asked for only once the user turns
        // notifications on (see AppState.requestNotificationAuthorizationIfNeeded).

        Task { @MainActor in
            if let appearance = LaunchFlags.forcedAppearance {
                NSApp.appearance = appearance
            }

            state.setupIPC()
            state.ipcClient?.start()

            self.overlayController = OverlayWindowController(appState: state)

            self.installSleepWakeObservers(for: state)
            // Debug and screenshot launches run beside the real app and only
            // look at the engine it already runs.
            if !LaunchFlags.isDebugLaunch { self.takeOver(state) }

            if let folder = SnapshotRunner.outputFolder {
                await SnapshotRunner.run(state: state, into: folder)
            }
            // First-run onboarding is opened by MenuBarLabel.onAppear — the
            // only launch-time hook with openWindow access.
        }
    }

    /// What makes this the running Local Whisper: the engine, the permissions
    /// and the login item.
    @MainActor
    private func takeOver(_ state: AppState) {
        // `lw stop` and macOS end the app with SIGTERM. Leave the ordinary way,
        // so the engine finishes what it is doing.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            // From the run loop, not from this main queue block: quitting
            // waits for the engine, whose end is reported on the main queue.
            NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
        }
        source.resume()
        terminationSignal = source

        EngineHost.shared.onStarting = { state.engineIsStarting() }
        EngineHost.shared.onFailure = { state.engineFailed($0) }
        state.watchPermissions()
        state.startService()

        let folder = Bundle.main.bundleURL.deletingLastPathComponent().lastPathComponent
        if folder == "Applications" { LoginItem.registerOnce() }
        // A first run asks on the welcome window's permissions page instead.
        if OnboardingFlag.hasCompleted { state.askForMissingPermissions() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard EngineHost.shared.isRunning else { return .terminateNow }
            EngineHost.shared.shutDown { NSApp.reply(toApplicationShouldTerminate: true) }
            return .terminateLater
        }
    }

    /// Opened again from Applications or Spotlight: a menu bar app has no
    /// window of its own to bring forward, so show Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        MainActor.assumeIsolated { sharedAppState.openRequests += 1 }
        return true
    }

    @MainActor
    private func installSleepWakeObservers(for state: AppState) {
        let center = NSWorkspace.shared.notificationCenter
        wakeObserver = center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                state.ipcClient?.sendAction("resync_audio")
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let observer = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            wakeObserver = nil
        }
        sharedAppState.ipcClient?.stopSync()
    }
}

// MARK: - Single instance

enum SingleInstance {
    /// Another copy of this app that started earlier is still running.
    static func olderInstanceIsRunning() -> Bool {
        let me = NSRunningApplication.current
        let myExecutable = Bundle.main.executableURL?.lastPathComponent
        let myLaunch = me.launchDate ?? Date()
        return NSWorkspace.shared.runningApplications.contains { app in
            guard app.processIdentifier != me.processIdentifier, !app.isTerminated else { return false }
            let sameApp: Bool
            if let id = Bundle.main.bundleIdentifier {
                sameApp = app.bundleIdentifier == id
            } else {
                sameApp = myExecutable != nil && app.executableURL?.lastPathComponent == myExecutable
            }
            guard sameApp else { return false }
            let theirs = app.launchDate ?? .distantPast
            // Ties go to the lower pid so exactly one copy survives.
            return theirs < myLaunch || (theirs == myLaunch && app.processIdentifier < me.processIdentifier)
        }
    }
}

// MARK: - App entry point

@main
struct LocalWhisperUIApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private var appState: AppState { sharedAppState }

    var body: some Scene {
        MenuBarExtra {
            MenuBarPanel()
                .environment(appState)
                .themedRoot()
        } label: {
            MenuBarLabel(appState: appState)
        }
        .menuBarExtraStyle(.window)

        Window("Local Whisper Settings", id: AppWindowID.settings) {
            SettingsView()
                .environment(appState)
                .themedRoot()
        }
        .defaultSize(width: 960, height: 680)
        .windowResizability(.automatic)
        .windowStyle(.hiddenTitleBar)
        .defaultLaunchBehavior(LaunchFlags.openSettings ? .presented : .suppressed)
        .restorationBehavior(.disabled)

        Window("Welcome to Local Whisper", id: AppWindowID.onboarding) {
            OnboardingView()
                .environment(appState)
                .themedRoot()
        }
        .defaultSize(width: 640, height: 660)
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        // Debug-only: renders the menu bar panel content in a plain window so
        // screenshot tooling can capture it without clicking the status item.
        Window("Panel Preview", id: "panel-preview") {
            MenuBarPanel()
                .environment(appState)
                .themedRoot()
                .frame(width: 336)
                .background(WindowAccessor { $0.makeKeyAndOrderFront(nil) })
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(LaunchFlags.panelPreview ? .presented : .suppressed)
        .restorationBehavior(.disabled)
    }
}

/// The status item label doubles as the launch hook for the debug
/// panel-preview window: it is the one view guaranteed to appear at launch,
/// and `defaultLaunchBehavior(.presented)` is only honored for the first
/// Window scene.
private struct MenuBarLabel: View {
    let appState: AppState
    @Environment(\.openWindow) private var openWindow
    @State private var mark = MenuBarMark()

    var body: some View {
        Image(nsImage: mark.image)
            .accessibilityLabel(appState.menuBarAccessibilityLabel)
            .onChange(of: appState.menuBarLook, initial: true) { _, look in
                mark.rms = { [appState] in appState.rmsLevel }
                mark.show(look)
            }
            .onChange(of: appState.openRequests) { _, _ in
                openWindow(id: AppWindowID.settings)
                NSApp.activate()
            }
            .onAppear {
                if LaunchFlags.panelPreview {
                    openWindow(id: "panel-preview")
                }
                if !OnboardingFlag.hasCompleted || LaunchFlags.showOnboarding {
                    openWindow(id: AppWindowID.onboarding)
                }
            }
    }
}
