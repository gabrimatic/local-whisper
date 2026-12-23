// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import SwiftUI
import AppKit

// MARK: - The voice
//
// One drawing used by the pill, the menu, the Recording panel, the welcome
// window and the menu bar icon: a text cursor with sound flowing out of it.
// The bars and the cursor are the same objects in every state, so a state
// change is a morph, never a swap: bars fold into words, words are read, and
// the cursor bends into a check or an exclamation mark.

enum VoicePhase: Equatable {
    case idle, recording, transcribing, done, failed, speaking
}

private func clamp(_ value: Double, _ low: Double = 0, _ high: Double = 1) -> Double {
    min(high, max(low, value))
}

private func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

private func easeOut(_ t: Double) -> Double { 1 - pow(1 - t, 3) }

/// Ease out that runs a little past the end and settles.
private func overshoot(_ t: Double) -> Double {
    let c = 1.9
    return 1 + (c + 1) * pow(t - 1, 3) + c * pow(t - 1, 2)
}

/// Sizes of one place the voice is drawn in.
struct VoiceMetrics {
    var width: Double = 132
    var wordsWidth: Double = 118
    var height: Double = 32

    static let pill = VoiceMetrics()

    /// Letters in each word the bars fold into.
    var words: [Int] { width > 220 ? [5, 3, 6, 4, 2, 6, 4, 6, 3, 5, 2, 6] : [5, 3, 6, 4, 2, 6] }

    /// One bar per letter, so wide places get a voice as dense as the pill's.
    var count: Int { width > 220 ? 52 : 26 }

    /// Room the drawing takes in `phase`, cursor included.
    func extent(in phase: VoicePhase) -> Double {
        switch phase {
        case .recording, .speaking: return width
        case .transcribing: return wordsWidth
        case .idle, .done, .failed: return 16
        }
    }
}

/// Loudness over the last few seconds. Each bar shows the level from the
/// moment it left the cursor, so the wave is the real recording.
@MainActor
final class LevelTrail {
    private var samples: [(time: Double, level: Double)] = []

    /// Microphone loudness on the scale the bars use.
    static func normalize(_ rms: Double) -> Double {
        guard rms > 0.001 else { return 0 }
        return clamp(log10(rms / 0.001) / 2.5)
    }

    func push(_ level: Double, at time: Double) {
        samples.append((time, level))
        if samples.count > 90 { samples.removeFirst(samples.count - 90) }
    }

    func reset() { samples.removeAll() }

    var latest: Double { samples.last?.level ?? 0 }

    func level(at time: Double) -> Double {
        guard let last = samples.last else { return 0 }
        if time >= last.time { return last.level }
        for index in stride(from: samples.count - 1, to: 0, by: -1) where samples[index - 1].time <= time {
            let a = samples[index - 1], b = samples[index]
            let span = b.time - a.time
            return span > 0 ? mix(a.level, b.level, (time - a.time) / span) : b.level
        }
        return 0
    }

    /// The rhythm of a voice, for places with no microphone behind them.
    static func sample(_ t: Double) -> Double {
        let phrase = max(0, sin(t * 1.15) * 0.6 + 0.55)
        let syllable = abs(sin(t * 7.3) * 0.6 + sin(t * 11.9 + 1) * 0.4)
        return clamp(pow(phrase * syllable * 1.55, 0.85), 0.04, 1)
    }
}

@MainActor
final class VoiceDrawing {
    private struct Bar {
        var x = 0.0, width = 3.0, height = 0.0, alpha = 0.0, radius = 1.5
    }

    private typealias Stroke = [SIMD2<Double>]

    private static let speed = 44.0
    private static let line: Stroke = [[0, -9], [0, 0], [0, 9]]
    private static let check: Stroke = [[-6, 0.5], [-1.5, 5.5], [7.5, -6]]
    private static let bang: Stroke = [[0, -9], [0, -3], [0, 2.5]]

    let trail = LevelTrail()
    private(set) var phase: VoicePhase = .idle
    private var startedAt = 0.0
    private var bars: [Bar] = []
    private var previousBars: [Bar] = []
    private var stroke = line
    private var previousStroke = line
    private var cursor = 8.0
    private var previousCursor = 8.0
    private var dot = 0.0
    private var previousDot = 0.0

    /// Seconds after which an end state has finished drawing itself.
    static let settleTime = 0.75

    func go(to next: VoicePhase, at now: Double) {
        guard next != phase else { return }
        if next == .recording { trail.reset() }
        previousBars = bars
        previousStroke = stroke
        previousCursor = cursor
        previousDot = dot
        phase = next
        startedAt = now
    }

    /// Starts from the cursor alone, for a surface that opens out of it.
    func collapse() {
        bars = []
        stroke = Self.line
        cursor = 8
        dot = 0
        phase = .idle
    }

    func draw(
        in context: inout GraphicsContext,
        size: CGSize,
        metrics: VoiceMetrics,
        now: Double,
        samples: Bool,
        still: Bool,
        calm: Bool,
        text: Color,
        accent: Color,
        error: Color
    ) {
        let t = still ? 9 : now - startedAt
        let isEnd = phase == .done || phase == .failed || phase == .idle
        context.translateBy(x: 0, y: size.height / 2)
        // Bars that were not there yet come out of the cursor.
        let missing = metrics.count - bars.count
        if missing > 0 { bars += Array(repeating: Bar(x: 8), count: missing) }
        if previousBars.count < metrics.count {
            previousBars += Array(repeating: Bar(x: 8), count: metrics.count - previousBars.count)
        }
        if calm, !still {
            drawCalm(in: &context, metrics: metrics, now: now, samples: samples, text: text, accent: accent, error: error)
            return
        }

        for index in 0..<metrics.count {
            let goal = target(index, metrics: metrics, now: now, samples: samples, still: still)
            let from = previousBars[index]
            let lag = isEnd
                ? (1 - from.x / metrics.width) * 0.05
                : Double(index) / Double(metrics.count) * 0.16
            let e = easeOut(clamp((t - lag) / (isEnd ? 0.22 : 0.34)))
            let bar = Bar(
                x: mix(from.x, goal.x, e),
                width: mix(from.width, goal.width, e),
                height: mix(from.height, goal.height, e),
                alpha: mix(from.alpha, goal.alpha, e),
                radius: mix(from.radius, goal.radius, e)
            )
            bars[index] = bar
            fill(bar, in: context, color: text)
        }

        cursor = mix(previousCursor, cursorTarget(metrics: metrics, now: now, still: still), easeOut(clamp(t / 0.3)))
        let shape = phase == .done ? Self.check : (phase == .failed ? Self.bang : Self.line)
        let formed: Double
        if still {
            formed = 1
        } else if phase == .done || phase == .failed {
            formed = t < 0.13 ? 0 : overshoot(clamp((t - 0.13) / 0.42))
        } else {
            formed = easeOut(clamp(t / 0.3))
        }
        stroke = zip(previousStroke, shape).map { from, to in from + (to - from) * formed }
        dot = mix(previousDot, phase == .failed ? 1 : 0, clamp(formed))

        drawCursor(in: context, stroke, at: cursor, dot: dot, color: phase == .failed ? error : accent)
    }

    /// Reduce Motion: a state fades into the next in place, and the bars stay
    /// where they are while the voice moves through their heights.
    private func drawCalm(
        in context: inout GraphicsContext,
        metrics: VoiceMetrics,
        now: Double,
        samples: Bool,
        text: Color,
        accent: Color,
        error: Color
    ) {
        let shown = clamp((now - startedAt) / 0.25)
        if shown < 1 {
            var leaving = context
            leaving.opacity = 1 - shown
            for bar in previousBars { fill(bar, in: leaving, color: text) }
            drawCursor(in: leaving, previousStroke, at: previousCursor, dot: previousDot, color: previousDot > 0 ? error : accent)
        }
        bars = (0..<metrics.count).map { index in
            var bar = target(index, metrics: metrics, now: now, samples: samples, still: true)
            if phase == .transcribing {
                // The light crosses the words; nothing travels.
                let wave = 0.5 + 0.5 * sin(now * 3.2 - bar.x / metrics.wordsWidth * 3.6)
                bar.alpha = 0.4 + 0.55 * wave
            }
            return bar
        }
        cursor = cursorTarget(metrics: metrics, now: now, still: true)
        stroke = phase == .done ? Self.check : (phase == .failed ? Self.bang : Self.line)
        dot = phase == .failed ? 1 : 0
        context.opacity = shown
        for bar in bars { fill(bar, in: context, color: text) }
        drawCursor(in: context, stroke, at: cursor, dot: dot, color: phase == .failed ? error : accent)
    }

    private func fill(_ bar: Bar, in context: GraphicsContext, color: Color) {
        guard bar.alpha > 0.01, bar.height > 0.4 else { return }
        let rect = CGRect(x: bar.x - bar.width / 2, y: -bar.height / 2, width: bar.width, height: bar.height)
        context.fill(
            Path(roundedRect: rect, cornerRadius: min(bar.radius, bar.height / 2)),
            with: .color(color.opacity(bar.alpha))
        )
    }

    private func drawCursor(in context: GraphicsContext, _ stroke: Stroke, at cursor: Double, dot: Double, color: Color) {
        var path = Path()
        for (index, point) in stroke.enumerated() {
            let position = CGPoint(x: cursor + point.x, y: point.y)
            if index == 0 { path.move(to: position) } else { path.addLine(to: position) }
        }
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        if dot > 0.02 {
            let radius = 1.9 * dot
            context.fill(
                Path(ellipseIn: CGRect(x: cursor - radius, y: 8.5 - radius, width: radius * 2, height: radius * 2)),
                with: .color(color)
            )
        }
    }

    private func cursorTarget(metrics: VoiceMetrics, now: Double, still: Bool) -> Double {
        switch phase {
        case .recording: return metrics.width - 2
        case .speaking: return 2
        case .transcribing:
            if still { return metrics.wordsWidth }
            let cycle = (now - startedAt).truncatingRemainder(dividingBy: 1.65)
            let position = cycle < 1.2
                ? 0.5 - 0.5 * cos(cycle / 1.2 * .pi)
                : 1 - easeOut((cycle - 1.2) / 0.45)
            return 2 + (metrics.wordsWidth - 2) * position
        case .idle, .done, .failed: return 8
        }
    }

    private func target(_ index: Int, metrics: VoiceMetrics, now: Double, samples: Bool, still: Bool) -> Bar {
        switch phase {
        case .recording, .speaking:
            let travel = metrics.width - 8
            let spacing = travel / Double(metrics.count)
            var distance = (Double(index) * spacing + (still ? 0 : now * Self.speed)).truncatingRemainder(dividingBy: travel)
            if distance < 0 { distance += travel }
            let age = distance / Self.speed
            // Levels arrive ten times a second; reading them a tenth of a
            // second late keeps the newest bars smooth.
            let level = samples || phase == .speaking ? LevelTrail.sample(now - age) : trail.level(at: now - age - 0.1)
            let grow = clamp(distance / 9)
            let fade = pow(clamp((travel - distance) / 34), 1.6)
            return Bar(
                x: phase == .recording ? metrics.width - 8 - distance : 8 + distance,
                width: 3,
                height: 3 + (metrics.height - 9) * level * grow,
                alpha: fade * mix(0.95, 0.55, distance / travel),
                radius: 1.5
            )
        case .transcribing:
            let gap = 5.0
            let words = metrics.words
            let step = (metrics.wordsWidth - Double(words.count) * gap) / Double(metrics.count) + 0.15
            var remaining = index, x = 0.0, word = 0
            while remaining >= words[word] {
                x += Double(words[word]) * step + gap
                remaining -= words[word]
                word += 1
            }
            let center = x + Double(remaining) * step + step / 2
            let isRead = center < cursorTarget(metrics: metrics, now: now, still: still)
            return Bar(x: center, width: step + 0.35, height: 4, alpha: isRead ? 0.95 : 0.36, radius: 0)
        case .idle, .done, .failed:
            return Bar(x: 8, width: 2, height: 2, alpha: 0, radius: 1)
        }
    }
}

// MARK: - View

struct VoiceView: View {
    let phase: VoicePhase
    /// Microphone loudness (RMS) as the service reports it.
    var rms: Double = 0
    var metrics: VoiceMetrics = .pill
    /// Draws a sample voice instead of the microphone.
    var samples = false
    /// Opens out of a lone cursor instead of starting drawn.
    var opensFromCursor = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.arrivesInstantly) private var instantly
    @State private var drawing = VoiceDrawing()
    @State private var settled = true

    var body: some View {
        // Frames are drawn only while something moves. Reduce Motion keeps
        // the bars in place and lets their heights follow the voice.
        TimelineView(.animation(minimumInterval: reduceMotion ? 1 / 20 : 1 / 60, paused: settled || instantly)) { context in
            let now = (instantly ? Date.now : context.date).timeIntervalSinceReferenceDate
            Canvas { graphics, size in
                drawing.draw(
                    in: &graphics,
                    size: size,
                    metrics: metrics,
                    now: now,
                    samples: samples,
                    still: instantly,
                    calm: reduceMotion,
                    text: Theme.TextColor.primary,
                    accent: Theme.Brand.accent,
                    error: Theme.Tone.danger.color
                )
            }
        }
        .frame(height: metrics.height)
        .onAppear {
            if opensFromCursor { drawing.collapse() }
            advance(to: phase)
        }
        .onChange(of: phase) { _, next in advance(to: next) }
        .onChange(of: rms) { _, value in
            guard phase == .recording else { return }
            drawing.trail.push(LevelTrail.normalize(value), at: Date.timeIntervalSinceReferenceDate)
        }
        .task(id: phase) {
            switch phase {
            case .recording, .transcribing, .speaking:
                settled = false
            case .idle, .done, .failed:
                settled = false
                try? await Task.sleep(for: .seconds(VoiceDrawing.settleTime))
                if !Task.isCancelled { settled = true }
            }
        }
        .accessibilityHidden(true)
    }

    private func advance(to next: VoicePhase) {
        drawing.go(to: next, at: Date.timeIntervalSinceReferenceDate)
    }
}

// MARK: - Menu bar mark

/// The voice at menu bar size: four bars and the cursor in a 22 x 18 box.
/// Frames are produced only while the mark is moving.
@MainActor
@Observable
final class MenuBarMark {
    enum Look: Equatable {
        case idle, recording, transcribing, done, failed, speaking
        /// The service is not connected.
        case offline
        /// A model download or an engine switch is running.
        case working
        /// The engine cannot dictate until something is fixed.
        case problem
    }

    private(set) var image: NSImage

    @ObservationIgnored private var look: Look = .idle
    @ObservationIgnored private var renderer = MenuBarMarkRenderer()
    @ObservationIgnored private var frames: Task<Void, Never>?
    /// Read when a frame is drawn, so a new level alone never touches the
    /// status item.
    @ObservationIgnored var rms: @MainActor () -> Double = { 0 }

    init() {
        image = renderer.frame(at: 0, level: 0, still: true, calm: false) ?? NSImage()
    }

    func show(_ next: Look) {
        guard next != look else { return }
        look = next
        renderer.go(to: next, at: Date.timeIntervalSinceReferenceDate)
        frames?.cancel()
        let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        draw(calm: calm)
        if calm, !next.moves { return }
        frames = Task { [weak self] in
            let started = Date.timeIntervalSinceReferenceDate
            while !Task.isCancelled {
                guard let self else { return }
                self.draw(calm: calm)
                let morphing = !calm && Date.timeIntervalSinceReferenceDate - started < 0.6
                if !morphing, !self.look.moves { return }
                try? await Task.sleep(for: .milliseconds(morphing ? 33 : (calm ? 200 : 120)))
            }
        }
    }

    /// macOS redraws the whole status item for every new image, on every
    /// display, so an unchanged frame is never handed over.
    private func draw(calm: Bool) {
        let now = Date.timeIntervalSinceReferenceDate
        let level = LevelTrail.normalize(rms())
        guard let next = renderer.frame(at: now, level: level, still: false, calm: calm) else { return }
        image = next
    }
}

private extension MenuBarMark.Look {
    var moves: Bool {
        switch self {
        case .recording, .transcribing, .speaking, .working: return true
        case .idle, .done, .failed, .offline, .problem: return false
        }
    }
}

@MainActor
private struct MenuBarMarkRenderer {
    private struct Bar: Equatable { var x = 0.0, width = 2.0, height = 0.0, alpha = 1.0 }

    private struct Drawing: Equatable {
        let look: MenuBarMark.Look
        let bars: [Bar]
        let stroke: [SIMD2<Double>]
        let cursor: Double
        let arms: Double
    }

    private static let size = CGSize(width: 23, height: 18)
    /// Two bars on each side of the cursor in the middle, as in the logo.
    private static let places = [2.5, 6.75, 15.25, 19.5]
    private static let heights = [4.0, 8, 8, 4]
    private static let middle = 11.0
    private static let line: [SIMD2<Double>] = [[0, -7], [0, 0], [0, 7]]
    private static let check: [SIMD2<Double>] = [[-5, 0.5], [-1.4, 4.2], [5.6, -4.8]]
    private static let bang: [SIMD2<Double>] = [[0, -7], [0, -3], [0, 1.4]]
    private static let shortBang: [SIMD2<Double>] = [[0, -6], [0, -3], [0, 1]]

    private var look: MenuBarMark.Look = .idle
    private var startedAt = 0.0
    private var bars: [Bar] = zip(places, heights).map { Bar(x: $0, height: $1) }
    private var previousBars: [Bar] = zip(places, heights).map { Bar(x: $0, height: $1) }
    private var cursor = middle
    private var previousCursor = middle
    /// How far the cursor's arms are out: 1 on the cursor, 0 on a check or mark.
    private var arms = 1.0
    private var previousArms = 1.0
    private var stroke = line
    private var previousStroke = line
    private var lastDrawing: Drawing?

    mutating func go(to next: MenuBarMark.Look, at now: Double) {
        previousBars = bars
        previousCursor = cursor
        previousStroke = stroke
        previousArms = arms
        look = next
        startedAt = now
    }

    /// `calm` is Reduce Motion: a state is there at once, the voice still
    /// moves the heights, and waiting is shown by light instead of travel.
    /// Nil when the picture is the one drawn last.
    mutating func frame(at now: Double, level: Double, still: Bool, calm: Bool) -> NSImage? {
        let t = still || calm ? 9 : now - startedAt
        let e = easeOut(clamp(t / 0.3))
        let sweep = still ? 1 : 0.5 - 0.5 * cos((now - startedAt) * 4.2)

        let goalCursor: Double
        switch look {
        case .transcribing: goalCursor = calm ? Self.middle : 2.5 + sweep * 17
        default: goalCursor = Self.middle
        }
        for index in 0..<4 {
            var goal = Bar(x: Self.places[index], height: Self.heights[index])
            // 0 beside the cursor, 1 outside: a voice spreads from the middle.
            let outward = index == 0 || index == 3 ? 1.0 : 0.0
            // Each bar hears the voice a moment later than the one before.
            let ripple = 0.72 + 0.28 * sin(now * 9 - outward * 1.8 - Double(index) * 0.5)
            switch look {
            case .recording:
                goal.height = 2.5 + 11.5 * clamp(level * (still || calm ? 1 : ripple) * (1 - outward * 0.45))
            case .speaking:
                goal.height = 2.5 + 11.5 * (still ? 0.6 : LevelTrail.sample(now * 0.9 - outward * 0.16)) * (1 - outward * 0.3)
            case .transcribing:
                goal = Bar(x: Self.places[index], width: 3.2, height: 2.4)
                goal.alpha = calm
                    ? 0.7 + 0.3 * sin(now * 4 - Double(index) * 0.9)
                    : (goal.x > goalCursor ? 0.45 : 1)
            case .working:
                let wave = 0.5 + 0.5 * sin(now * 4 - Double(index) * 0.9)
                goal.height = still || calm ? 8 : 4 + 8 * wave
                if calm { goal.alpha = 0.4 + 0.6 * wave }
            case .offline:
                goal.height = 2
                goal.alpha = 0.55
            case .problem:
                goal.height = 2
            case .done, .failed:
                goal = Bar(x: Self.middle, width: 2, height: 0)
            case .idle:
                break
            }
            // Half points and tenths are all this size can show.
            goal.height = (goal.height * 2).rounded() / 2
            goal.alpha = (goal.alpha * 10).rounded() / 10
            let from = previousBars[index]
            bars[index] = Bar(
                x: mix(from.x, goal.x, e),
                width: mix(from.width, goal.width, e),
                height: mix(from.height, goal.height, e),
                alpha: mix(from.alpha, goal.alpha, e)
            )
        }
        cursor = mix(previousCursor, goalCursor, e)

        let shape: [SIMD2<Double>]
        var dotY: Double?
        switch look {
        case .done: shape = Self.check
        case .failed:
            shape = Self.bang
            dotY = 6.2
        case .problem:
            shape = Self.shortBang
            dotY = 5.6
        default: shape = Self.line
        }
        let formed = still || calm ? 1 : (t < 0.1 ? 0 : overshoot(clamp((t - 0.1) / 0.4)))
        stroke = zip(previousStroke, shape).map { from, to in from + (to - from) * formed }
        // The arms fold in before the cursor becomes a check, and come out last.
        let isCursor = shape == Self.line
        arms = mix(previousArms, isCursor ? 1 : 0, clamp(isCursor ? formed : (still || calm ? 1 : t / 0.12)))

        let drawing = Drawing(look: look, bars: bars, stroke: stroke, cursor: cursor, arms: arms)
        guard drawing != lastDrawing else { return nil }
        lastDrawing = drawing

        let bars = bars, stroke = stroke, cursor = cursor, arms = arms
        let strokeAlpha = look == .offline ? 0.55 : 1
        let dotRadius = dotY == nil ? 0 : 1.4 * clamp(formed)
        let image = NSImage(size: Self.size, flipped: true) { _ in
            let middle = Self.size.height / 2
            for bar in bars where bar.height > 0.3 {
                NSColor.black.withAlphaComponent(bar.alpha).setFill()
                let rect = CGRect(
                    x: bar.x + 0.5 - bar.width / 2, y: middle - bar.height / 2,
                    width: bar.width, height: bar.height
                )
                let radius = min(1, bar.height / 2)
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            }
            let path = NSBezierPath()
            path.lineWidth = 2
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            for (index, point) in stroke.enumerated() {
                let position = CGPoint(x: cursor + 0.5 + point.x, y: middle + point.y)
                if index == 0 { path.move(to: position) } else { path.line(to: position) }
            }
            // Stem and arms as one shape, so a faded cursor has no darker joints.
            let context = NSGraphicsContext.current?.cgContext
            context?.saveGState()
            context?.setAlpha(strokeAlpha)
            context?.beginTransparencyLayer(auxiliaryInfo: nil)
            NSColor.black.setStroke()
            path.stroke()
            if arms > 0.05 {
                let ends = NSBezierPath()
                ends.lineWidth = 1.5
                ends.lineCapStyle = .round
                for end in [-1.0, 1.0] {
                    for side in [-1.0, 1.0] {
                        ends.move(to: CGPoint(x: cursor + 0.5, y: middle + end * 6.6))
                        ends.curve(
                            to: CGPoint(x: cursor + 0.5 + side * 2.9 * arms, y: middle + end * 7.25),
                            controlPoint1: CGPoint(x: cursor + 0.5 + side * 0.6 * arms, y: middle + end * 7.1),
                            controlPoint2: CGPoint(x: cursor + 0.5 + side * 1.4 * arms, y: middle + end * 7.25)
                        )
                    }
                }
                ends.stroke()
            }
            context?.endTransparencyLayer()
            context?.restoreGState()
            if let dotY, dotRadius > 0.05 {
                NSColor.black.setFill()
                NSBezierPath(ovalIn: CGRect(
                    x: cursor + 0.5 - dotRadius, y: middle + dotY - dotRadius,
                    width: dotRadius * 2, height: dotRadius * 2
                )).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

// MARK: - App mark

/// The logo as a still picture.
struct VoiceMark: View {
    var height: CGFloat = 18

    var body: some View {
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: size.height / LogoShape.height, y: size.height / LogoShape.height)
            context.fill(LogoShape.bars, with: .color(Theme.TextColor.primary))
            context.fill(LogoShape.cursor, with: .color(Theme.Brand.logo))
        }
        .frame(width: height * LogoShape.width / LogoShape.height, height: height)
        .accessibilityHidden(true)
    }
}

/// The Local Whisper logo: your voice on both sides of the text cursor it
/// becomes. The same measures as scripts/make-icon.swift, around (0, 0).
enum LogoShape {
    static let height: CGFloat = 68
    static let width: CGFloat = 80.8

    static let bars: Path = {
        var path = Path()
        for (offset, height) in [(19.2, 33.0), (35.2, 16.5)] as [(CGFloat, CGFloat)] {
            for side in [-1.0, 1.0] as [CGFloat] {
                path.addRoundedRect(
                    in: CGRect(x: side * offset - 5.2, y: -height / 2, width: 10.4, height: height),
                    cornerSize: CGSize(width: 5.2, height: 5.2), style: .circular
                )
            }
        }
        return path
    }()

    static let cursor: Path = {
        var arms = Path()
        for end in [-1.0, 1.0] as [CGFloat] {
            let y = end * 30.1
            for side in [-1.0, 1.0] as [CGFloat] {
                arms.move(to: CGPoint(x: 0, y: y - end * 4))
                arms.addCurve(
                    to: CGPoint(x: side * 13, y: y),
                    control1: CGPoint(x: side * 2.34, y: y - end * 0.6), control2: CGPoint(x: side * 6.5, y: y)
                )
            }
        }
        var path = arms.strokedPath(StrokeStyle(lineWidth: 7.8, lineCap: .round, lineJoin: .round))
        path.addRoundedRect(
            in: CGRect(x: -5.3, y: -30, width: 10.6, height: 60), cornerSize: CGSize(width: 5.3, height: 5.3), style: .circular
        )
        return path
    }()
}
