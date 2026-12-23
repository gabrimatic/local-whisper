// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import Foundation

// MARK: - Engine switch gate
//
// One rule for every surface that can switch engines (Settings cards, the
// menu bar picker, onboarding): what has to happen before the switch is sent.

enum EngineSwitchGate: Equatable {
    /// Send the switch now.
    case proceed
    /// Already the engine in use and working; nothing to do.
    case alreadyActive
    /// The remote server needs an address and a model first.
    case needsSetup
    /// This Mac cannot run it. The message says why.
    case unavailable(String)
    /// Recordings would leave this Mac: ask first.
    case confirmRemote(RemoteConsent)
    /// A large or unknown-size download: show size and free space first.
    case confirmDownload(DownloadConsent)
}

struct RemoteConsent: Equatable {
    let engineID: String
    let host: String
    let location: String

    var title: String { "Send recordings to \(host)?" }

    var message: String {
        location == "lan"
            ? "While this engine is in use, each recording is sent to that server on your local network for transcription. You can switch back to a model on this Mac at any time."
            : "While this engine is in use, each recording is uploaded to that service for transcription. Its own terms decide how audio is handled. You can switch back to a model on this Mac at any time."
    }

    var confirmLabel: String { "Use remote server" }
}

struct DownloadConsent: Equatable {
    let engineID: String
    let name: String
    let sizeBytes: Int64?
    let freeBytes: Int64?

    var title: String { "Download \(name)?" }

    /// Known to be too big for the free space. The service refuses it anyway.
    var notEnoughSpace: Bool {
        guard let sizeBytes, let freeBytes else { return false }
        return sizeBytes > freeBytes
    }

    var message: String {
        var parts: [String] = []
        if let sizeBytes {
            parts.append("The model needs \(Format.bytes(sizeBytes)).")
        } else {
            parts.append("The download size is not known yet.")
        }
        if let freeBytes {
            parts.append("\(Format.bytes(freeBytes)) is free on this Mac.")
        }
        if notEnoughSpace {
            parts.append("Free up space first.")
        } else {
            parts.append("You can keep dictating with the current engine until it is ready, and cancel while it downloads.")
        }
        return parts.joined(separator: " ")
    }

    var confirmLabel: String { "Download" }
}

extension AppState {
    func gate(for id: String) -> EngineSwitchGate {
        guard let engine = engine(id) else { return .proceed }
        if engine.active && engine.isReadyToUse { return .alreadyActive }
        if engine.isRemote {
            guard engine.isConfiguredRemote else { return .needsSetup }
            if engine.sendsAudioOffDevice {
                return .confirmRemote(RemoteConsent(
                    engineID: id,
                    host: engine.host ?? engine.locationLabel ?? "this server",
                    location: engine.location ?? "internet"
                ))
            }
            return .proceed
        }
        if engine.available == false {
            return .unavailable(engine.message ?? "\(engine.name) is not available on this Mac.")
        }
        if engine.hasUnusableModel {
            return .unavailable(engine.message ?? "The model set for \(engine.name) cannot be used. Check it in Settings, Transcription.")
        }
        if !engine.downloaded && engine.serviceDownloads,
           let consent = downloadConsent(engineID: id, name: engine.modelLabel.map { "\(engine.name) (\($0))" } ?? engine.name,
                                         sizeBytes: engine.downloadSizeBytes) {
            return .confirmDownload(consent)
        }
        return .proceed
    }

    /// A confirmation for a download larger than about 500 MB, of unknown
    /// size, or bigger than the free space. Nil when it can just start.
    func downloadConsent(engineID: String, name: String, sizeBytes: Int64?) -> DownloadConsent? {
        // Unknown size counts as large: it could be gigabytes.
        let large = sizeBytes.map { $0 > Self.confirmDownloadBytes } ?? true
        let tooBig = sizeBytes.flatMap { needed in freeDiskBytes.map { needed > $0 } } ?? false
        guard large || tooBig else { return nil }
        return DownloadConsent(engineID: engineID, name: name, sizeBytes: sizeBytes, freeBytes: freeDiskBytes)
    }
}

// MARK: - Server address rules
//
// The same rules the service applies, checked when a field is committed so a
// refused address is explained right there instead of failing later.

enum HostRule {
    enum Place { case thisMac, localNetwork, internet }

    /// Where a host lives, judged only by what the name itself proves.
    static func place(of host: String) -> Place {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h == "localhost" || h == "127.0.0.1" || h == "::1" || h.hasPrefix("127.") { return .thisMac }
        if h.hasSuffix(".local") || !h.contains(".") && !h.contains(":") { return .localNetwork }
        let octets = h.split(separator: ".").compactMap { Int($0) }
        if octets.count == 4, h.split(separator: ".").count == 4 {
            switch (octets[0], octets[1]) {
            case (10, _), (192, 168), (169, 254): return .localNetwork
            case (172, 16...31): return .localNetwork
            default: return .internet
            }
        }
        if h.contains(":") {
            if h.hasPrefix("fc") || h.hasPrefix("fd") || h.hasPrefix("fe80") { return .localNetwork }
        }
        return .internet
    }

    private static func parts(_ raw: String) -> (scheme: String, host: String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              let host = url.host(percentEncoded: false), !host.isEmpty else { return nil }
        return (scheme, host)
    }

    /// Ollama and LM Studio: this Mac or the local network over http, any
    /// host over https. Nil means the address is accepted.
    static func grammarServerError(_ raw: String) -> String? {
        guard let (scheme, host) = parts(raw), scheme == "http" || scheme == "https" else {
            return "Enter a full address that starts with http:// or https://."
        }
        if scheme == "https" || place(of: host) != .internet { return nil }
        return "\(host) is on the internet, so it needs https://. Plain http:// works only for this Mac or your local network."
    }

    /// WhisperKit runs on this Mac only.
    static func thisMacError(_ raw: String) -> String? {
        guard let (scheme, host) = parts(raw), scheme == "http" || scheme == "https" else {
            return "Enter a full address that starts with http://."
        }
        // Exactly the names the service accepts for WhisperKit.
        if ["localhost", "127.0.0.1", "::1"].contains(host.lowercased()) { return nil }
        return "WhisperKit runs on this Mac, so the address must use localhost or 127.0.0.1. For a server elsewhere, use the Remote server engine."
    }

    /// Scheme, host and port of an address, for probing the same server.
    static func origin(of raw: String) -> URL? {
        guard var components = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.host != nil else { return nil }
        components.path = ""
        components.query = nil
        components.fragment = nil
        return components.url
    }
}

// MARK: - Formatting

enum Format {
    /// "2.51 GB", with a no-break space so a size never wraps apart.
    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, count), countStyle: .file)
            .replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    static func megabytes(_ mb: Int) -> String {
        bytes(Int64(mb) * 1_048_576)
    }

    static func speed(_ bytesPerSecond: Double) -> String {
        "\(bytes(Int64(bytesPerSecond)))/s"
    }

    /// "About 3 min left". Rounded up so it never reads "0 sec left".
    static func timeLeft(_ seconds: Int) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .short
        formatter.maximumUnitCount = 1
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : seconds >= 60 ? [.minute] : [.second]
        let rounded = seconds >= 60 ? ((seconds + 59) / 60) * 60 : max(1, seconds)
        let text = formatter.string(from: TimeInterval(rounded)) ?? "\(rounded) s"
        return "About \(text) left"
    }

    /// Path with the home folder shortened to ~.
    static func path(_ raw: String) -> String {
        (raw as NSString).abbreviatingWithTildeInPath
    }
}
