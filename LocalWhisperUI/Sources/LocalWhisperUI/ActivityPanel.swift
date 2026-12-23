// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import SwiftUI

// MARK: - Activity panel

struct ActivityPanel: View {
    @Environment(AppState.self) private var appState
    @State private var snapshot: ActivitySnapshot = .empty
    @State private var loading = false
    @State private var pointedDay: DailyBucket?

    var body: some View {
        PanelScaffold(
            title: "Activity",
            subtitle: "Your dictation usage at a glance."
        ) {
            statCards
            activityChart
            Grid(alignment: .top, horizontalSpacing: Theme.Spacing.l, verticalSpacing: Theme.Spacing.l) {
                GridRow {
                    topWordsCard
                    topRepsCard
                }
            }
            refreshFooter
        }
        .task { await refresh() }
        .onChange(of: appState.phase) { _, newPhase in
            // Refresh once a transcription lands so stats update in real time.
            if newPhase == .done {
                Task { await refresh() }
            }
        }
    }

    // MARK: - Stat cards

    private var statCards: some View {
        Grid(horizontalSpacing: Theme.Spacing.m, verticalSpacing: Theme.Spacing.m) {
            GridRow {
                statCard(title: "Sessions", value: snapshot.totalSessions, footnote: snapshot.firstSessionFootnote)
                statCard(title: "Words", value: snapshot.totalWords, footnote: snapshot.wordsPerSessionFootnote)
                statCard(title: "Today", value: snapshot.todaySessions, footnote: "\(snapshot.todayWords.formatted(.number)) words")
                statCard(title: "Last 7 days", value: snapshot.weekSessions, footnote: "\(snapshot.weekWords.formatted(.number)) words")
            }
        }
    }

    private func statCard(title: String, value: Int, footnote: String?) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(title)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.TextColor.secondary)
            RollingNumber(value: value)
                .font(Theme.Typography.display)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(footnote ?? " ")
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.TextColor.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(Theme.Spacing.l - 2)
        .cardSurface()
        .accessibilityElement(children: .combine)
    }

    // MARK: - 30-day chart

    @ViewBuilder
    private var activityChart: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(alignment: .firstTextBaseline) {
                Text("Last 30 days")
                    .font(Theme.Typography.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text(chartReadout)
                    .font(Theme.Typography.mono)
                    .foregroundStyle(pointedDay == nil ? Theme.TextColor.secondary : Theme.TextColor.primary)
            }
            if snapshot.monthSessions == 0 {
                emptyChart
            } else {
                DailyBars(buckets: snapshot.dailyBuckets, pointedDay: $pointedDay)
            }
        }
        .padding(Theme.Spacing.l)
        .cardSurface()
    }

    /// The month's total, or the day under the pointer.
    private var chartReadout: String {
        guard let day = pointedDay else {
            return "\(snapshot.monthWords.formatted(.number)) words · \(snapshot.monthSessions) sessions"
        }
        return day.summary
    }

    private var emptyChart: some View {
        EmptyStateView(
            icon: "chart.bar",
            title: "No activity yet",
            message: "Record something. The chart fills in as you go."
        )
        .frame(minHeight: 160)
    }

    // MARK: - Top word / replacement cards

    private var topWordsCard: some View {
        listCard(title: "Top words", items: snapshot.topWords, emptyText: "Words you say often will appear here.")
    }

    private var topRepsCard: some View {
        listCard(title: "Top replacements", items: snapshot.topReplacements, emptyText: "Replacement triggers you actually use will rank here.")
    }

    private func listCard(title: String, items: [ActivityCount], emptyText: String) -> some View {
        let most = items.first?.count ?? 1
        return VStack(alignment: .leading, spacing: Theme.Spacing.m - 2) {
            Text(title)
                .font(Theme.Typography.headline)
                .accessibilityAddTraits(.isHeader)
            if items.isEmpty {
                Text(emptyText)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
                    .multilineTextAlignment(.center)
            } else {
                VStack(spacing: 3) {
                    ForEach(items.prefix(10).enumerated().map({ ($0.offset, $0.element) }), id: \.0) { index, item in
                        RankedRow(item: item, share: Double(item.count) / Double(max(most, 1)), index: index)
                    }
                }
                .padding(.horizontal, -Theme.Spacing.s)
            }
        }
        .padding(Theme.Spacing.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardSurface()
    }

    // MARK: - Refresh footer

    private var refreshFooter: some View {
        HStack(spacing: Theme.Spacing.s) {
            if loading {
                InkSpinner()
                Text("Reading history…")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
            } else {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(Theme.TextColor.secondary)
                Text(snapshot.lastUpdatedFootnote)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.TextColor.secondary)
            }
            Spacer()
            Button("Refresh") {
                Task { await refresh() }
            }
            .buttonStyle(.ink)
            .controlSize(.small)
            .disabled(loading)
        }
    }

    // MARK: - Loading

    @MainActor
    private func refresh() async {
        loading = true
        defer { loading = false }
        // Resolve from the live config: with a custom backup directory the
        // hardcoded ~/.whisper/history would show permanently-zero stats.
        let historyDir = AppDirectories.historyDir(appState.config)
        let triggers = Set(appState.config.replacements.rules.keys.map { $0.lowercased() })
        let snap = await Task.detached(priority: .userInitiated) {
            ActivitySnapshot.compute(historyDir: historyDir, replacementTriggers: triggers)
        }.value
        snapshot = snap
    }
}

// MARK: - Pieces

/// A figure that counts up to its value.
private struct RollingNumber: View {
    let value: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.arrivesInstantly) private var instantly
    @State private var shown = 0.0

    var body: some View {
        Figure(value: reduceMotion || instantly ? Double(value) : shown)
            .accessibilityLabel(value.formatted(.number))
            .onChange(of: value, initial: true) { _, next in
                withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.9)) { shown = Double(next) }
            }
    }

    private struct Figure: View, @MainActor Animatable {
        var value: Double
        var animatableData: Double {
            get { value }
            set { value = newValue }
        }

        var body: some View { Text(Int(value.rounded()).formatted(.number)) }
    }
}

/// Thirty days of words. Bars grow in one after another, the best day wears
/// the accent, and the day under the pointer is read out above the chart.
private struct DailyBars: View {
    let buckets: [DailyBucket]
    @Binding var pointedDay: DailyBucket?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.arrivesInstantly) private var instantly
    @State private var grown = false

    private static let height: CGFloat = 150

    var body: some View {
        let most = max(buckets.map(\.words).max() ?? 0, 1)
        let best = buckets.last { $0.words == most }
        let isGrown = grown || instantly
        VStack(spacing: 6) {
            GeometryReader { geo in
                let slot = geo.size.width / CGFloat(max(buckets.count, 1))
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(Array(buckets.enumerated()), id: \.element.date) { index, bucket in
                        let share = CGFloat(bucket.words) / CGFloat(most)
                        Capsule(style: .circular)
                            .fill(fill(bucket, isBest: bucket == best))
                            .frame(width: max(3, slot * 0.58), height: isGrown ? max(3, Self.height * share) : 3)
                            .frame(width: slot, height: Self.height, alignment: .bottom)
                            .animation(
                                reduceMotion
                                    ? Theme.Motion.calm
                                    : .spring(response: 0.5, dampingFraction: 0.72).delay(Double(index) * 0.014),
                                value: isGrown
                            )
                            .animation(reduceMotion ? Theme.Motion.calm : Theme.Motion.page, value: bucket.words)
                            .animation(Theme.Motion.hover, value: pointedDay)
                            .accessibilityElement()
                            .accessibilityLabel(bucket.summary)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { hover in
                    switch hover {
                    case .active(let point):
                        let index = min(max(Int(point.x / slot), 0), buckets.count - 1)
                        pointedDay = buckets.indices.contains(index) ? buckets[index] : nil
                    case .ended:
                        pointedDay = nil
                    }
                }
            }
            .frame(height: Self.height)
            Rectangle().fill(Theme.Surface.divider).frame(height: 1)
            dates
        }
        .onAppear { grown = true }
    }

    /// The first day, the middle one and today are enough to place a bar.
    private var dates: some View {
        HStack {
            if let first = buckets.first, let last = buckets.last {
                Text(first.date.formatted(.dateTime.day().month(.abbreviated)))
                Spacer()
                Text(buckets[buckets.count / 2].date.formatted(.dateTime.day().month(.abbreviated)))
                Spacer()
                Text(Calendar.current.isDateInToday(last.date) ? "Today" : last.date.formatted(.dateTime.day().month(.abbreviated)))
            }
        }
        .font(Theme.Typography.captionSmall)
        .foregroundStyle(Theme.TextColor.tertiary)
        .accessibilityHidden(true)
    }

    private func fill(_ bucket: DailyBucket, isBest: Bool) -> Color {
        if bucket == pointedDay { return Theme.TextColor.primary }
        if isBest { return Theme.Brand.accent }
        return Theme.TextColor.primary.opacity(bucket.words == 0 ? 0.16 : 0.36)
    }
}

/// A word with a bar behind it as long as its share of the top one.
private struct RankedRow: View {
    let item: ActivityCount
    let share: Double
    let index: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.arrivesInstantly) private var instantly
    @State private var grown = false

    var body: some View {
        HStack {
            Text(item.label)
                .font(Theme.Typography.body)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            Text("\(item.count)")
                .font(Theme.Typography.mono)
                .foregroundStyle(Theme.TextColor.secondary)
        }
        .padding(.horizontal, Theme.Spacing.s)
        .frame(height: 24)
        .background(alignment: .leading) {
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(index == 0 ? Theme.Surface.selection : Theme.Surface.hover)
                    .frame(width: grown || reduceMotion || instantly ? max(6, geo.size.width * share) : 0)
            }
        }
        .accessibilityElement(children: .combine)
        .onAppear {
            withAnimation(Theme.Motion.page.delay(Double(index) * 0.03)) { grown = true }
        }
    }
}

// MARK: - Snapshot model

struct ActivityCount: Hashable, Sendable {
    let label: String
    let count: Int
}

struct DailyBucket: Hashable, Sendable {
    let date: Date
    let words: Int
    let sessions: Int

    /// "Tue 3 Dec · 420 words · 6 sessions"
    var summary: String {
        let day = date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return "\(day) · \(words.formatted(.number)) words · \(sessions) \(sessions == 1 ? "session" : "sessions")"
    }
}

struct ActivitySnapshot: Sendable {
    var totalSessions: Int
    var totalWords: Int
    var todaySessions: Int
    var todayWords: Int
    var weekSessions: Int
    var weekWords: Int
    var monthSessions: Int
    var monthWords: Int
    var dailyBuckets: [DailyBucket]
    var topWords: [ActivityCount]
    var topReplacements: [ActivityCount]
    var firstSession: Date?
    var lastSession: Date?
    var generatedAt: Date

    static let empty = ActivitySnapshot(
        totalSessions: 0, totalWords: 0,
        todaySessions: 0, todayWords: 0,
        weekSessions: 0, weekWords: 0,
        monthSessions: 0, monthWords: 0,
        dailyBuckets: [],
        topWords: [], topReplacements: [],
        firstSession: nil, lastSession: nil,
        generatedAt: .distantPast
    )

    var firstSessionFootnote: String? {
        guard let first = firstSession else { return nil }
        return "Since \(first.formatted(date: .abbreviated, time: .omitted))"
    }

    var wordsPerSessionFootnote: String? {
        guard totalSessions > 0 else { return nil }
        return "≈ \(totalWords / max(totalSessions, 1)) per session"
    }

    var lastUpdatedFootnote: String {
        if generatedAt == .distantPast { return "Not loaded yet." }
        return "Updated \(generatedAt.formatted(date: .omitted, time: .shortened))."
    }

    static func compute(historyDir: String, replacementTriggers: Set<String>) -> ActivitySnapshot {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: historyDir)
        guard let files = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            .filter({ $0.pathExtension == "txt" }) else {
            return .empty
        }

        let calendar = Calendar.current
        let now = Date()
        let stemFormatter = DateFormatter()
        stemFormatter.dateFormat = "yyyyMMdd_HHmmss_SSSSSS"
        stemFormatter.locale = Locale(identifier: "en_US_POSIX")
        let todayStart = calendar.startOfDay(for: now)
        let weekStart = calendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart
        let monthStart = calendar.date(byAdding: .day, value: -29, to: todayStart) ?? todayStart

        var totalSessions = 0
        var totalWords = 0
        var todaySessions = 0
        var todayWords = 0
        var weekSessions = 0
        var weekWords = 0
        var monthSessions = 0
        var monthWords = 0
        var firstSession: Date?
        var lastSession: Date?
        var wordCounts: [String: Int] = [:]
        var triggerCounts: [String: Int] = [:]
        var bucketByDate: [Date: (words: Int, sessions: Int)] = [:]
        // Built once per refresh, not once per file.
        let triggerPatterns: [(String, NSRegularExpression)] = replacementTriggers.compactMap { trigger in
            guard !trigger.isEmpty,
                  let regex = try? NSRegularExpression(pattern: "\\b" + NSRegularExpression.escapedPattern(for: trigger) + "\\b")
            else { return nil }
            return (trigger, regex)
        }

        // Pre-seed 30-day buckets so empty days appear in the chart.
        for offset in 0..<30 {
            if let day = calendar.date(byAdding: .day, value: -offset, to: todayStart) {
                bucketByDate[day] = (0, 0)
            }
        }

        for file in files {
            guard let content = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let timestamp = parseTimestamp(file: file, formatter: stemFormatter)
            let parsed = splitRawAndFinal(content)
            let text = parsed.fixed.isEmpty ? parsed.raw : parsed.fixed

            let words = wordTokens(in: text)
            let wordCount = words.count
            totalSessions += 1
            totalWords += wordCount
            firstSession = min(firstSession ?? timestamp, timestamp)
            lastSession = max(lastSession ?? timestamp, timestamp)

            if calendar.isDate(timestamp, inSameDayAs: now) {
                todaySessions += 1
                todayWords += wordCount
            }
            if timestamp >= weekStart {
                weekSessions += 1
                weekWords += wordCount
            }
            if timestamp >= monthStart {
                monthSessions += 1
                monthWords += wordCount
                let day = calendar.startOfDay(for: timestamp)
                let prev = bucketByDate[day] ?? (0, 0)
                bucketByDate[day] = (prev.words + wordCount, prev.sessions + 1)
            }

            for w in words where !stopwords.contains(w) && w.count > 2 {
                wordCounts[w, default: 0] += 1
            }

            // Replacement-trigger detection: count occurrences of each trigger
            // in the raw text (pre-substitution). Match word-bounded, case-insensitive.
            if !triggerPatterns.isEmpty {
                let raw = parsed.raw.lowercased()
                let range = NSRange(raw.startIndex..., in: raw)
                for (trigger, regex) in triggerPatterns {
                    let count = regex.numberOfMatches(in: raw, range: range)
                    if count > 0 {
                        triggerCounts[trigger, default: 0] += count
                    }
                }
            }
        }

        let topWords = wordCounts
            .sorted { $0.value > $1.value }
            .prefix(10)
            .map { ActivityCount(label: $0.key, count: $0.value) }

        let topReplacements = triggerCounts
            .sorted { $0.value > $1.value }
            .prefix(10)
            .map { ActivityCount(label: $0.key, count: $0.value) }

        let buckets = bucketByDate
            .map { DailyBucket(date: $0.key, words: $0.value.words, sessions: $0.value.sessions) }
            .sorted { $0.date < $1.date }

        return ActivitySnapshot(
            totalSessions: totalSessions,
            totalWords: totalWords,
            todaySessions: todaySessions,
            todayWords: todayWords,
            weekSessions: weekSessions,
            weekWords: weekWords,
            monthSessions: monthSessions,
            monthWords: monthWords,
            dailyBuckets: buckets,
            topWords: topWords,
            topReplacements: topReplacements,
            firstSession: firstSession,
            lastSession: lastSession,
            generatedAt: Date()
        )
    }

    private static func parseTimestamp(file: URL, formatter: DateFormatter) -> Date {
        let stem = file.deletingPathExtension().lastPathComponent
        let parts = stem.split(separator: "_")
        if parts.count >= 3 {
            let candidate = "\(parts[0])_\(parts[1])_\(parts[2])"
            if let date = formatter.date(from: candidate) {
                return date
            }
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
           let mtime = attrs[.modificationDate] as? Date {
            return mtime
        }
        return Date()
    }

    private static func splitRawAndFinal(_ content: String) -> (raw: String, fixed: String) {
        guard let rawRange = content.range(of: "RAW:\n"),
              let fixedRange = content.range(of: "\n\nFIXED:\n") else {
            return (content, content)
        }
        let raw = String(content[rawRange.upperBound..<fixedRange.lowerBound])
        let fixed = String(content[fixedRange.upperBound...])
        return (raw, fixed)
    }

    /// Same rule as `lw stats`: letters and apostrophes make a word, so
    /// "don't" is one word and both places show the same totals. It works on
    /// code points, as the service does, so text with joiners or combining
    /// marks (Persian, Arabic) also counts the same in both places.
    private static func wordTokens(in text: String) -> [String] {
        var words: [String] = []
        var current = String.UnicodeScalarView()
        for scalar in text.lowercased().unicodeScalars {
            if isLetter(scalar) || scalar == "'" {
                current.append(scalar)
            } else if !current.isEmpty {
                words.append(String(current))
                current = String.UnicodeScalarView()
            }
        }
        if !current.isEmpty { words.append(String(current)) }
        return words
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
            return true
        default:
            return false
        }
    }

    static let stopwords: Set<String> = [
        "the","and","for","that","this","with","you","are","was","but","not","have","had","has","were",
        "from","they","what","when","your","just","can","one","all","get","got","like","its","into","out",
        "about","because","there","then","than","them","their","over","also","more","some","other","such",
        "would","could","should","will","been","being","does","did","doing","done","make","made","very",
        "really","right","know","think","thing","things","stuff","yeah","okay","ok","actually","basically"
    ]
}
