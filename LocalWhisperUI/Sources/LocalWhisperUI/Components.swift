// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import SwiftUI

// MARK: - Settings component library
//
// The building blocks all settings panels are made of. A panel is a
// `PanelScaffold` containing `SettingsCard`s; each card stacks `SettingRow`s
// (label + control) and `WideRow`s (full-width content). Dividers between
// rows are inserted automatically. Descriptions live inline under titles so
// nothing important hides in hover tooltips.

// MARK: - Panel scaffold

struct PanelScaffold<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(Theme.Typography.pageTitle)
                        .accessibilityAddTraits(.isHeader)
                    if let subtitle {
                        Text(subtitle)
                            .font(Theme.Typography.body)
                            .foregroundStyle(Theme.TextColor.secondary)
                    }
                }
                .padding(.bottom, Theme.Spacing.xs)
                .arrives(0)

                Group(subviews: content()) { cards in
                    ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                        card.arrives(index + 1, every: 0.06)
                    }
                }
            }
            .padding(.horizontal, Theme.Spacing.xxxl)
            .padding(.top, Theme.Spacing.xxl)
            .padding(.bottom, Theme.Spacing.xxxl)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .scrollIndicators(.automatic)
    }
}

// MARK: - Card

struct SettingsCard<Content: View>: View {
    var icon: String? = nil
    var title: String? = nil
    var description: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s + 2) {
            if title != nil || icon != nil {
                header
            }
            VStack(spacing: 0) {
                Group(subviews: content()) { subviews in
                    let lastID = subviews.last?.id
                    ForEach(Array(subviews.enumerated()), id: \.element.id) { index, subview in
                        subview.arrives(index)
                        if subview.id != lastID {
                            RowDivider()
                        }
                    }
                }
            }
            .cardSurface()
        }
    }

    @ViewBuilder
    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.TextColor.secondary)
                    .frame(width: 16)
            }
            VStack(alignment: .leading, spacing: 2) {
                if let title {
                    Text(title)
                        .font(Theme.Typography.sectionHeader)
                        .accessibilityAddTraits(.isHeader)
                }
                if let description {
                    Text(description)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 2)
    }
}

// MARK: - Rows

/// Divider between card rows, inset like the row content.
struct RowDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.Surface.divider)
            .frame(height: 1)
            .padding(.leading, Theme.Spacing.l)
    }
}

/// Label (+ optional inline description) on the left, control on the right.
struct SettingRow<Control: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.l) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.Typography.bodyEmphasized)
                if let subtitle {
                    Text(subtitle)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Theme.Spacing.l)
            control()
                .labelsHidden()
                // Controls with hidden labels take the row title as their
                // VoiceOver name.
                .environment(\.settingRowTitle, title)
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, 11)
    }
}

extension EnvironmentValues {
    /// Title of the SettingRow a control sits in.
    @Entry var settingRowTitle: String? = nil
}

/// Toggle row: switch on the right, label + description on the left.
struct ToggleRow: View {
    let title: String
    var subtitle: String? = nil
    let isOn: Bool
    let onChange: @MainActor @Sendable (Bool) -> Void

    var body: some View {
        SettingRow(title: title, subtitle: subtitle) {
            Toggle(title, isOn: Binding(get: { isOn }, set: { onChange($0) }))
                .toggleStyle(.inkSwitch)
                .labelsHidden()
        }
    }
}

/// Full-width row for editors, notices, progress bars, and charts.
struct WideRow<Content: View>: View {
    var verticalPadding: CGFloat = 11
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, verticalPadding)
    }
}

// MARK: - Empty state

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: Theme.Spacing.xs + 2) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Theme.TextColor.tertiary)
                .accessibilityHidden(true)
            Text(title)
                .font(Theme.Typography.bodyEmphasized)
            Text(message)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.TextColor.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Spacing.xl)
    }
}

// MARK: - Selection card (radio-style choice used by Grammar / Onboarding)

struct ChoiceCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let isSelected: Bool
    var badge: String? = nil
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.m) {
                SectionIcon(symbol: icon, isActive: isSelected)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Theme.Spacing.xs + 2) {
                        Text(title).font(Theme.Typography.bodyEmphasized)
                        if let badge {
                            StatusPill(text: badge, tone: .accent)
                        }
                    }
                    Text(subtitle)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                ChoiceMark(isOn: isSelected)
            }
            .padding(Theme.Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                    .fill(isSelected
                          ? Theme.Surface.on
                          : (hovering ? Theme.Surface.hover : Theme.Surface.card))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                    .strokeBorder(isSelected ? Theme.Brand.accent : Theme.Surface.stroke, lineWidth: 1)
            )
        }
        .buttonStyle(.pressable)
        .onHover { hovering = $0 }
        .animation(Theme.Motion.hover, value: hovering)
        .animation(Theme.Motion.state, value: isSelected)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// A ring that fills and draws its check when chosen.
struct ChoiceMark: View {
    let isOn: Bool

    var body: some View {
        ZStack {
            Circle().strokeBorder(isOn ? Theme.Brand.accent : Theme.TextColor.tertiary, lineWidth: 1.5)
            Circle().fill(Theme.Brand.accent).scaleEffect(isOn ? 1 : 0.2).opacity(isOn ? 1 : 0)
            CheckShape()
                .trim(from: 0, to: isOn ? 1 : 0)
                .stroke(Theme.Brand.onAccent, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                .frame(width: 8, height: 7)
        }
        .frame(width: 18, height: 18)
        .motion(Theme.Motion.spring, value: isOn)
        .accessibilityHidden(true)
    }
}

/// The voice cursor's check, as a shape that can be drawn in.
struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.565))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.333, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}

// MARK: - Quick toggle (menu bar panel)

/// A cursor bar stands up when the feature is on and shrinks when it is off.
struct QuickToggleChip: View {
    let icon: String
    let title: String
    let isOn: Bool
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 14)
                Text(title)
                    .font(Theme.Typography.captionEmphasized)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Capsule(style: .circular)
                    .fill(isOn ? Theme.Brand.accent : Theme.TextColor.tertiary)
                    .frame(width: 3, height: 14)
                    .scaleEffect(y: isOn ? 1 : 0.3)
                    .motion(.spring(response: 0.4, dampingFraction: 0.55), value: isOn)
            }
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .fill(isOn
                          ? (hovering ? Theme.Surface.selection : Theme.Surface.on)
                          : (hovering ? Theme.Surface.well : Theme.Surface.card))
            )
            .foregroundStyle(isOn ? Theme.TextColor.primary : Theme.TextColor.secondary)
            .opacity(isEnabled ? 1 : 0.5)
        }
        .buttonStyle(PressableStyle(scale: 0.97))
        .onHover { hovering = $0 }
        .animation(Theme.Motion.hover, value: hovering)
        .animation(Theme.Motion.state, value: isOn)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}
