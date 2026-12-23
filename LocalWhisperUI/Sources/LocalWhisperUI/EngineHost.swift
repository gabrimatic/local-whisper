// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import AppKit
import ServiceManagement

// MARK: - Engine host
//
// The app runs the voice engine (the Python service) as its child. macOS gives
// a child the permissions of the app that started it and shows that app's name
// and icon, so Local Whisper is what asks for the microphone and what is listed
// in System Settings, whichever Python the engine uses.

@MainActor
final class EngineHost {
    static let shared = EngineHost()

    enum Failure: Error {
        case notInstalled
        case couldNotStart(String)

        var message: String {
            switch self {
            case .notInstalled:
                return "The voice engine is not installed. Run brew install gabrimatic/local-whisper/local-whisper in Terminal."
            case .couldNotStart(let reason):
                return "The voice engine could not start: \(reason)"
            }
        }
    }

    /// The engine leaves with this code to be started again.
    private static let restartCode: Int32 = 75
    private static let crashWindow: TimeInterval = 120
    private static let crashLimit = 4

    var onStarting: (() -> Void)?
    /// Called when the engine is down for good and only the user can go on.
    var onFailure: ((String) -> Void)?

    private var process: Process?
    private var restartsWhenStopped = false
    private var isShuttingDown = false
    private var crashes: [Date] = []
    private var whenStopped: [() -> Void] = []

    var isRunning: Bool { process != nil }

    func start() throws {
        guard process == nil, !isShuttingDown else { return }
        guard let runtime = EngineRuntime.find() else { throw Failure.notInstalled }

        let next = Process()
        let program = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/Local Whisper Engine")
        if let library = runtime.library, FileManager.default.isExecutableFile(atPath: program.path) {
            next.executableURL = program
            next.arguments = [library.path, runtime.python.path, runtime.command.path, "_run"]
        } else {
            next.executableURL = runtime.python
            next.arguments = [runtime.command.path, "_run"]
        }
        next.environment = Self.environment
        next.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        next.standardInput = FileHandle.nullDevice
        next.standardOutput = FileHandle.nullDevice
        // The engine writes its own log. This catches what it could not.
        FileManager.default.createFile(atPath: AppDirectories.engineErrors, contents: nil)
        next.standardError = FileHandle(forWritingAtPath: AppDirectories.engineErrors) ?? FileHandle.nullDevice
        next.terminationHandler = { finished in
            let status = finished.terminationStatus
            let crashed = finished.terminationReason == .uncaughtSignal || status != 0
            Task { @MainActor in EngineHost.shared.stopped(status: status, crashed: crashed) }
        }
        do {
            try next.run()
        } catch {
            throw Failure.couldNotStart(error.localizedDescription)
        }
        process = next
        onStarting?()
    }

    /// Starts the engine again, for example after macOS granted a permission.
    func restart() {
        guard let process else {
            try? start()
            return
        }
        restartsWhenStopped = true
        process.terminate()
    }

    /// Stops the engine and calls `done` once it is gone.
    func shutDown(then done: @escaping () -> Void) {
        isShuttingDown = true
        guard let process else { return done() }
        whenStopped.append(done)
        process.terminate()
        let pid = process.processIdentifier
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if self?.process != nil { kill(pid, SIGKILL) }
        }
    }

    private func stopped(status: Int32, crashed: Bool) {
        process = nil
        let waiting = whenStopped
        whenStopped = []
        waiting.forEach { $0() }
        guard !isShuttingDown else { return }

        if restartsWhenStopped || status == Self.restartCode {
            restartsWhenStopped = false
            startOrReport()
        } else if crashed {
            crashes = crashes.filter { $0.timeIntervalSinceNow > -Self.crashWindow } + [Date()]
            if crashes.count >= Self.crashLimit {
                crashes = []
                onFailure?("The voice engine keeps stopping. Run lw log in Terminal to see why.")
                return
            }
            let pause = Double(crashes.count)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(pause))
                self?.startOrReport()
            }
        }
        // A clean exit was asked for (lw stop, uninstall): stay stopped.
    }

    private func startOrReport() {
        do { try start() } catch {
            onFailure?((error as? Failure)?.message ?? error.localizedDescription)
        }
    }

    private static var environment: [String: String] {
        // Only what the engine needs. Settings such as PYTHONPATH would let
        // whoever opened the app run their code with its permissions.
        let passed = ["HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "LC_ALL", "LC_CTYPE", "__CF_USER_TEXT_ENCODING"]
        var values = ProcessInfo.processInfo.environment.filter { passed.contains($0.key) }
        values["LOCAL_WHISPER_APP"] = Bundle.main.bundlePath
        // Apps start with a bare PATH; the engine calls ffmpeg and brew.
        values["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        values["HF_HUB_CACHE"] = AppDirectories.models
        values["HF_HUB_DISABLE_TELEMETRY"] = "1"
        values["HOMEBREW_NO_INSTALL_CLEANUP"] = "1"
        return values
    }
}

// MARK: - Runtime

/// Where the installed engine lives.
struct EngineRuntime {
    let python: URL
    let command: URL
    /// The Python library, or nil when only its executable was found.
    let library: URL?

    /// `lw start` records the install it belongs to; Homebrew's is the default.
    static func find() -> EngineRuntime? {
        let recorded = (try? String(contentsOfFile: AppDirectories.runtime, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return [recorded, "/opt/homebrew/opt/local-whisper/libexec"]
            .filter { !$0.isEmpty }
            .lazy
            .compactMap { EngineRuntime(folder: URL(fileURLWithPath: $0)) }
            .first
    }

    private init?(folder: URL) {
        let files = FileManager.default
        python = folder.appendingPathComponent("bin/python")
        command = folder.appendingPathComponent("bin/lw")
        guard files.isExecutableFile(atPath: python.path), files.fileExists(atPath: command.path) else { return nil }

        // Framework builds (Homebrew, python.org) keep the library beside bin,
        // others in lib.
        let real = python.resolvingSymlinksInPath()
        let base = real.deletingLastPathComponent().deletingLastPathComponent()
        library = [
            base.appendingPathComponent("Python"),
            base.appendingPathComponent("lib/lib\(real.lastPathComponent).dylib"),
        ].first { files.fileExists(atPath: $0.path) }
    }
}

// MARK: - Login item

enum LoginItem {
    private static let askedKey = "loginItemRegistered"

    /// Opens Local Whisper at login. Done once: after that the switch in
    /// System Settings, General, Login Items belongs to the user.
    @MainActor
    static func registerOnce() {
        guard !UserDefaults.standard.bool(forKey: askedKey) else { return }
        do {
            try SMAppService.mainApp.register()
            UserDefaults.standard.set(true, forKey: askedKey)
        } catch {
            NSLog("Local Whisper could not be added to the login items: \(error.localizedDescription)")
        }
    }
}
