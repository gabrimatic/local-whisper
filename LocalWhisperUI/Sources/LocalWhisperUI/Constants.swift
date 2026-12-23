// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import Foundation

// MARK: - App directory paths

// Fixed paths must match the Python layout in src/whisper_voice/backup.py.
// History and audio live under the user-configurable backup directory, so
// panels resolve them from the live config instead of hardcoding ~/.whisper.
enum AppDirectories {
    static let whisper: String = (NSHomeDirectory() as NSString).appendingPathComponent(".whisper")
    /// The IPC socket and config never move with backup.directory.
    static let ipcSocket: String = (NSHomeDirectory() as NSString).appendingPathComponent(".whisper/ipc.sock")
    /// Folder of the engine this app runs, written by `lw start`.
    static let runtime: String = (NSHomeDirectory() as NSString).appendingPathComponent(".whisper/runtime")
    /// What the engine printed when it could not write its own log.
    static let engineErrors: String = (NSHomeDirectory() as NSString).appendingPathComponent(".whisper/service.err.log")
    static let config: String = (NSHomeDirectory() as NSString).appendingPathComponent(".whisper/config.toml")
    /// Hugging Face cache the service downloads MLX models and Kokoro into.
    static let models: String = (NSHomeDirectory() as NSString).appendingPathComponent(".whisper/models")

    static func backupRoot(_ config: AppConfig) -> String {
        let raw = config.backup.directory.isEmpty ? "~/.whisper" : config.backup.directory
        return (raw as NSString).expandingTildeInPath
    }

    static func historyDir(_ config: AppConfig) -> String {
        (backupRoot(config) as NSString).appendingPathComponent("history")
    }

    static func audioDir(_ config: AppConfig) -> String {
        (backupRoot(config) as NSString).appendingPathComponent("audio_history")
    }
}
