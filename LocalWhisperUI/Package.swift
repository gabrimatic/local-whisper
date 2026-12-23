// swift-tools-version: 6.2
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import PackageDescription

let package = Package(
    name: "LocalWhisperUI",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .executable(name: "LocalWhisperUI", targets: ["LocalWhisperUI"]),
        .library(name: "AppleSpeechCore", targets: ["AppleSpeechCore"]),
        .executable(name: "LocalWhisperSpeech", targets: ["LocalWhisperSpeech"]),
        .executable(name: "LocalWhisperEngine", targets: ["LocalWhisperEngine"]),
    ],
    targets: [
        .executableTarget(
            name: "LocalWhisperUI",
            dependencies: ["AppleSpeechCore"],
            path: "Sources/LocalWhisperUI"
        ),
        .target(
            name: "AppleSpeechCore",
            path: "Sources/AppleSpeechCore"
        ),
        .executableTarget(
            name: "LocalWhisperSpeech",
            dependencies: ["AppleSpeechCore"],
            path: "Sources/LocalWhisperSpeech"
        ),
        .executableTarget(
            name: "LocalWhisperEngine",
            path: "Sources/LocalWhisperEngine"
        ),
        .testTarget(
            name: "AppleSpeechCoreTests",
            dependencies: ["AppleSpeechCore"],
            path: "Tests/AppleSpeechCoreTests"
        ),
    ]
)
