// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import AppKit
import SwiftUI

// MARK: - Snapshot launch flag
//
// `--snapshot <folder>` renders every Settings panel, the menu bar panel, the
// recording pill, the menu bar icon and every welcome page into PNG files and
// quits. The views are the real ones, bound to the live service state, drawn
// off screen so they can be reviewed without clicking through the app (or with
// the display locked). Combine with
// `--appearance light|dark`.

enum SnapshotRunner {
    static var outputFolder: URL? {
        guard let index = CommandLine.arguments.firstIndex(of: "--snapshot"),
              index + 1 < CommandLine.arguments.count else { return nil }
        return URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
    }

    @MainActor
    static func run(state: AppState, into folder: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Wait for the service's first config and engine status so the
        // panels show real data, not launch defaults.
        for _ in 0..<40 {
            if state.connectionState == .connected, !state.engines.isEmpty { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        try? await Task.sleep(for: .milliseconds(500))

        let suffix = (LaunchFlags.forcedAppearance?.name == .aqua) ? "light" : "dark"
        let openPill = PillPresence()
        openPill.isMounted = true
        openPill.isOpen = true
        let panels: [(String, AnyView, CGSize)] = [
            ("settings-recording", AnyView(RecordingPanel()), CGSize(width: 760, height: 1100)),
            ("settings-transcription", AnyView(TranscriptionPanel()), CGSize(width: 760, height: 2300)),
            ("settings-grammar", AnyView(GrammarPanel()), CGSize(width: 760, height: 1500)),
            ("settings-vocabulary", AnyView(VocabularyPanel()), CGSize(width: 760, height: 1100)),
            ("settings-voice", AnyView(VoicePanel()), CGSize(width: 760, height: 1500)),
            ("settings-shortcuts", AnyView(ShortcutsPanel()), CGSize(width: 760, height: 1100)),
            ("settings-output", AnyView(OutputPanel()), CGSize(width: 760, height: 1200)),
            ("settings-activity", AnyView(ActivityPanel()), CGSize(width: 760, height: 1200)),
            ("settings-advanced", AnyView(AdvancedPanel()), CGSize(width: 760, height: 1500)),
            ("settings-about", AnyView(AboutView()), CGSize(width: 760, height: 1000)),
            ("settings-window", AnyView(SettingsView()), CGSize(width: 960, height: 680)),
            ("menu-panel", AnyView(MenuBarPanel().frame(width: 336)), CGSize(width: 336, height: 760)),
            ("pill", AnyView(OverlayView(appState: state, presence: openPill)), CGSize(width: 460, height: 150)),
            ("menu-bar-icon", AnyView(MenuBarLooks()), CGSize(width: 600, height: 140)),
        ] + OnboardingView.Step.allCases.map { step in
            ("onboarding-\(step)", AnyView(OnboardingView(startingAt: step)), CGSize(width: 640, height: 660))
        }
        for (name, view, size) in panels {
            let content = view
                .environment(state)
                .themedRoot()
                .environment(\.arrivesInstantly, name != "pill")
                .frame(width: size.width, height: size.height)
                .background(Theme.Surface.window)
            await write(content, size: size, to: folder.appendingPathComponent("\(name)-\(suffix).png"))
        }
        NSApp.terminate(nil)
    }

    @MainActor
    private static func write<V: View>(_ view: V, size: CGSize, to url: URL) async {
        let host = NSHostingView(rootView: view)
        host.appearance = LaunchFlags.forcedAppearance ?? NSApp.effectiveAppearance
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: host.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = LaunchFlags.forcedAppearance ?? NSApp.effectiveAppearance
        window.backgroundColor = .windowBackgroundColor
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // Let SwiftUI finish its first passes (lazy stacks, async tasks) and
        // the entrances that follow them.
        try? await Task.sleep(for: .milliseconds(900))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: url)
        }
        window.contentView = nil
    }
}

/// Every look of the menu bar icon, at its real size and enlarged.
private struct MenuBarLooks: View {
    private static let looks: [MenuBarMark.Look] = [
        .idle, .recording, .transcribing, .done, .failed, .speaking, .working, .problem, .offline,
    ]

    @State private var marks = looks.map { _ in MenuBarMark() }

    var body: some View {
        HStack(spacing: 14) {
            ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
                VStack(spacing: 16) {
                    Image(nsImage: mark.image).renderingMode(.template).resizable().frame(width: 46, height: 36)
                    Image(nsImage: mark.image).renderingMode(.template)
                }
            }
        }
        .onAppear {
            for (mark, look) in zip(marks, Self.looks) {
                mark.rms = { 0.05 }
                mark.show(look)
            }
        }
    }
}
