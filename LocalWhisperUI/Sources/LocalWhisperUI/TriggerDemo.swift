// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import SwiftUI

// MARK: - Trigger demonstration
//
// The trigger key being used, at the speed the user has set: two taps, the
// voice, one tap to stop, words, done. It plays once when it appears and
// again after a timing changes or the key is clicked, then rests.

struct TriggerDemo: View {
    enum Gesture: Equatable { case doubleTap, hold }

    let triggerKey: String
    let doubleTapWindow: Double
    let holdTime: Double
    var gesture: Gesture = .doubleTap
    /// Changes replay the demonstration.
    var replay = 0

    @Environment(\.arrivesInstantly) private var instantly
    @State private var isDown = false
    @State private var fill = 0.0
    @State private var phase: VoicePhase = .idle
    @State private var clicks = 0

    private struct Run: Equatable {
        let gesture: Gesture
        let count: Int
        let key: String
    }

    var body: some View {
        HStack(spacing: 28) {
            Button { clicks += 1 } label: {
                DemoKey(tokens: KeyboardGlyph.triggerTokens(for: triggerKey), isDown: isDown, fill: fill)
            }
            .buttonStyle(.plain)
            .help("Play again")
            .accessibilityLabel("Show how \(KeyboardGlyph.triggerName(for: triggerKey)) starts dictation")

            VoiceView(
                phase: phase,
                metrics: VoiceMetrics(width: 168, wordsWidth: 150, height: 40),
                samples: true
            )
            .frame(width: 172, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 124)
        .task(id: Run(gesture: gesture, count: replay + clicks, key: triggerKey)) { await play() }
    }

    private func play() async {
        isDown = false
        fill = 0
        phase = .idle
        if instantly {
            phase = .recording
            return
        }
        do {
            try await wait(0.55)
            switch gesture {
            case .doubleTap:
                try await tap()
                // The longest gap that still counts as a double-tap.
                try await wait(max(0.04, doubleTapWindow - 0.09))
                isDown = true
                phase = .recording
                try await wait(0.09)
                isDown = false
                try await wait(2.6)
                try await tap()
            case .hold:
                isDown = true
                let time = holdTime > 0 ? holdTime : doubleTapWindow
                withAnimation(.linear(duration: time)) { fill = 1 }
                try await wait(time)
                phase = .recording
                try await wait(2.6)
                isDown = false
                withAnimation(.easeOut(duration: 0.2)) { fill = 0 }
            }
            phase = .transcribing
            try await wait(1.5)
            phase = .done
            try await wait(1.6)
            phase = .idle
        } catch {
            // Replaced by a newer run, or the view went away.
        }
    }

    private func tap() async throws {
        isDown = true
        try await wait(0.09)
        isDown = false
    }

    private func wait(_ seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }
}

/// A key with travel: it sinks into its own edge when pressed.
private struct DemoKey: View {
    let tokens: [String]
    let isDown: Bool
    let fill: Double

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        VStack(spacing: 2) {
            Text(tokens.first ?? "")
                .font(Theme.Typography.plex(22, .regular, .title2))
            if tokens.count > 1 {
                Text(tokens[1])
                    .font(Theme.Typography.captionSmall)
                    .foregroundStyle(Theme.TextColor.secondary)
            }
        }
        .frame(width: 74, height: 64)
        .background {
            shape.fill(Theme.Surface.window)
            shape.fill(isDown ? Theme.Surface.selection : Theme.Surface.well)
            // Held: the key fills until recording starts.
            Rectangle()
                .fill(Theme.Brand.accent.opacity(0.75))
                .scaleEffect(y: fill, anchor: .bottom)
                .clipShape(shape)
        }
        .overlay(shape.strokeBorder(Theme.TextColor.primary.opacity(isDown ? 0.5 : 0.28), lineWidth: 1))
        .offset(y: isDown ? 4 : 0)
        .background(
            shape.fill(Theme.TextColor.primary.opacity(0.18)).offset(y: 6)
        )
        .animation(.spring(response: 0.16, dampingFraction: 0.7), value: isDown)
    }
}
