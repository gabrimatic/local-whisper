// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import AppKit
import AVFoundation

// MARK: - Permissions
//
// Asked for by the app itself, so the macOS prompt carries its name and icon.
// The engine runs as the app's child and shares what is granted here.

enum Permission: String, CaseIterable {
    case microphone
    case accessibility

    var title: String {
        switch self {
        case .microphone: return "Microphone"
        case .accessibility: return "Accessibility"
        }
    }

    /// What does not work without it.
    var need: String {
        switch self {
        case .microphone: return "Without it there is no voice to write down."
        case .accessibility: return "Without it the trigger key and pasting do not work."
        }
    }

    /// "granted", "denied" or "unknown" while macOS has not asked yet.
    var state: String {
        switch self {
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return "granted"
            case .notDetermined: return "unknown"
            default: return "denied"
            }
        case .accessibility:
            if AXIsProcessTrusted() { return "granted" }
            return UserDefaults.standard.bool(forKey: "askedForAccessibility") ? "denied" : "unknown"
        }
    }

    /// Shows the macOS prompt, also after an earlier No and also when an old
    /// entry is still switched on in System Settings but no longer counts.
    /// macOS asks only once per entry, so an entry that grants nothing is
    /// removed first.
    @MainActor
    func ask(then done: @escaping @MainActor () -> Void) {
        guard state != "granted" else { return done() }
        switch self {
        case .microphone:
            if state == "denied" { forgetAnswer() }
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else {
                openSettings()
                return done()
            }
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                Task { @MainActor in done() }
            }
        case .accessibility:
            forgetAnswer()
            UserDefaults.standard.set(true, forKey: "askedForAccessibility")
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            done()
        }
    }

    private func forgetAnswer() {
        guard let app = Bundle.main.bundleIdentifier else { return }
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", title, app]
        reset.standardOutput = FileHandle.nullDevice
        reset.standardError = FileHandle.nullDevice
        guard (try? reset.run()) != nil else { return }
        reset.waitUntilExit()
    }

    private func openSettings() {
        guard let page = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(title)") else { return }
        NSWorkspace.shared.open(page)
    }
}

// MARK: - App state

extension AppState {
    /// The first permission that is still missing.
    var missingPermission: Permission? {
        guard permissions != nil else { return nil }
        return Permission.allCases.first { permissionState($0.rawValue) != "granted" }
    }

    /// Reads both permissions now and keeps watching until they are granted.
    func watchPermissions() {
        refreshPermissions()
        // Sent when any app's Accessibility switch changes.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                // The switch moves a moment before macOS answers with it.
                try? await Task.sleep(for: .milliseconds(400))
                self?.refreshPermissions()
            }
        }
    }

    /// Asks for whatever is missing, one prompt after the other.
    func askForMissingPermissions() {
        Permission.microphone.ask { [weak self] in
            self?.refreshPermissions()
            Permission.accessibility.ask { self?.refreshPermissions() }
        }
    }
}
