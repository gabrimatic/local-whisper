// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import SwiftUI
import AppKit

// MARK: - Theme
//
// Single source of truth for the app's visual language: colors, typography,
// spacing, radii, motion and semantic tones. Every surface (settings window,
// menu bar panel, pill, onboarding, About) reads from here.
//
// Identity: three colors. Ink is the ground, ice is the text, the accent
// marks the one thing that is active or happening now. Light appearance
// swaps the first two. Everything else is an alpha blend of the text color,
// and red appears for real errors only.

enum Palette {
    static let ink = rgb(0x1B262C)
    static let ice = rgb(0xBBE1FA)
    static let accent = rgb(0x3282B8)
    /// Ice blended into white: the light appearance's ground.
    static let paper = rgb(0xEBF6FE)
    static let redOnInk = rgb(0xFF6B5E)
    static let redOnPaper = rgb(0xB3261E)

    static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: 1
        )
    }
}

extension Color {
    /// Appearance-resolving color (light/dark decided at draw time).
    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }

    /// The text color at an alpha. `contrast` replaces the alpha while the
    /// system's Increase Contrast setting is on.
    static func tone(dark: CGFloat, light: CGFloat, contrast: CGFloat? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [
                .darkAqua, .aqua,
                .accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua,
            ])
            let isDark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
            let isStrong = match == .accessibilityHighContrastDarkAqua || match == .accessibilityHighContrastAqua
            let alpha = isDark ? dark : light
            return (isDark ? Palette.ice : Palette.ink)
                .withAlphaComponent(isStrong ? (contrast ?? alpha) : alpha)
        })
    }
}

enum Theme {

    // MARK: Brand

    enum Brand {
        /// Fills and glyphs. Text stays in the text colors: the accent on
        /// the ground is under 4.5:1.
        static let accent = Color(nsColor: Palette.accent)
        /// The cursor in the logo. On ink one step brighter than the accent,
        /// which gets lost there at small sizes.
        static let logo = Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? Palette.rgb(0x459FDC) : Palette.accent
        })
        /// Text and glyphs on an accent fill.
        static let onAccent = Color.white
    }

    // MARK: Surfaces

    enum Surface {
        /// The one ground every window and panel sits on.
        static let window = Color.dynamic(light: Palette.paper, dark: Palette.ink)
        static let windowNS = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? Palette.ink : Palette.paper
        }
        /// Card fill sitting on `window`.
        static let card = Color.tone(dark: 0.045, light: 0.04)
        /// Chips, fields and key caps.
        static let well = Color.tone(dark: 0.09, light: 0.06)
        /// Hairline around cards and fields.
        static let stroke = Color.tone(dark: 0.14, light: 0.14, contrast: 0.7)
        /// Hairline around controls you can press.
        static let controlStroke = Color.tone(dark: 0.20, light: 0.20, contrast: 0.8)
        /// Divider between card rows.
        static let divider = Color.tone(dark: 0.08, light: 0.09, contrast: 0.4)
        /// Hover wash over interactive rows.
        static let hover = Color.tone(dark: 0.07, light: 0.06)
        /// The off side of a switch, the empty part of a track.
        static let track = Color.tone(dark: 0.22, light: 0.20, contrast: 0.5)
        /// The selected row or card.
        static let selection = Color(nsColor: Palette.accent).opacity(0.34)
        /// A chip that is on.
        static let on = Color(nsColor: Palette.accent).opacity(0.24)
    }

    // MARK: Text

    /// Alphas keep small text at 4.5:1 or better on the ground and on cards
    /// in both appearances.
    enum TextColor {
        static let primary = Color.dynamic(light: Palette.ink, dark: Palette.ice)
        static let secondary = Color.tone(dark: 0.72, light: 0.74, contrast: 0.92)
        static let tertiary = Color.tone(dark: 0.63, light: 0.66, contrast: 0.85)
    }

    // MARK: Typography
    //
    // IBM Plex Sans, bundled with the app. Sizes are tied to text styles so
    // they follow the system's text size settings.

    enum Typography {
        /// Hero numbers (Activity stat cards).
        static let display = plex(28, .light, .largeTitle).monospacedDigit()
        /// Panel page titles.
        static let pageTitle = plex(24, .light, .title)
        /// Window-level titles (About heading, onboarding steps).
        static let title = plex(20, .light, .title2)
        /// Section headers above cards.
        static let sectionHeader = plex(13, .medium, .body)
        /// Card titles inside panels.
        static let headline = plex(15, .medium, .title3)
        /// Default body text.
        static let body = plex(13, .regular, .body)
        static let bodyEmphasized = plex(13, .medium, .body)
        /// Supporting text under a label.
        static let caption = plex(12, .regular, .callout)
        static let captionEmphasized = plex(12, .medium, .callout)
        static let captionSmall = plex(11, .regular, .subheadline)
        /// Figures of equal width for stats, times and key glyphs.
        static let mono = plex(12, .regular, .callout).monospacedDigit()
        static let monoLarge = plex(15, .medium, .title3).monospacedDigit()
        static let monoSmall = plex(11, .medium, .subheadline).monospacedDigit()

        static func plex(_ size: CGFloat, _ weight: PlexFont.Weight, _ style: Font.TextStyle) -> Font {
            .custom(weight.rawValue, size: size, relativeTo: style)
        }
    }

    // MARK: Spacing (multiples of 4)

    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 24
        static let xxxl: CGFloat = 32
    }

    // MARK: Corner radius

    enum Radius {
        static let small: CGFloat = 7
        static let medium: CGFloat = 10
        static let large: CGFloat = 12
    }

    // MARK: Motion
    //
    // Springs for things that move, ease out for things that fade. At most
    // one thing loops on a surface, and nothing runs while it is hidden.

    enum Motion {
        static let hover = Animation.easeOut(duration: 0.15)
        static let state = Animation.easeOut(duration: 0.30)
        /// Selection, switches, disclosure: quick with a soft landing.
        static let spring = Animation.spring(response: 0.36, dampingFraction: 0.74)
        /// Press feedback.
        static let press = Animation.spring(response: 0.22, dampingFraction: 0.62)
        /// Pages and panels settling into place.
        static let page = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.46)
        /// Stands in for all of the above moves when Reduce Motion is on.
        static let calm = Animation.easeOut(duration: 0.2)
    }

    // MARK: Status tones (semantic colors used by StatusPill, notices, dots)

    enum Tone {
        case neutral
        case success
        case warning
        case danger
        case info
        case accent

        /// Glyphs, dots and washes.
        var color: Color {
            switch self {
            case .neutral: return TextColor.secondary
            case .warning: return TextColor.primary
            case .danger:  return Color.dynamic(light: Palette.redOnPaper, dark: Palette.redOnInk)
            case .success, .info, .accent: return Brand.accent
            }
        }

        /// Words in this tone, readable at small sizes.
        var text: Color {
            switch self {
            case .neutral: return TextColor.secondary
            case .danger:  return color
            case .success, .warning, .info, .accent: return TextColor.primary
            }
        }
    }
}

// MARK: - Bundled typeface

/// IBM Plex Sans (SIL Open Font License, text beside the font file), one
/// variable file registered with this process at launch. Without it the
/// system font is used.
enum PlexFont {
    enum Weight: String {
        case light = "IBMPlexSans-Light"
        case regular = "IBMPlexSans-Regular"
        case medium = "IBMPlexSans-Medium"
    }

    static func register() {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("Fonts/IBMPlexSans-Variable.ttf"),
              FileManager.default.fileExists(atPath: url.path) else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}

// MARK: - View helpers built on Theme

extension View {

    /// Ground, text color, typeface and accent for the root of a window.
    func themedRoot() -> some View {
        font(Theme.Typography.body)
            .foregroundStyle(Theme.TextColor.primary)
            .tint(Theme.Brand.accent)
            .buttonStyle(.ink)
            .disclosureGroupStyle(.ink)
            .progressViewStyle(.inkBars)
    }

    /// Card surface used for grouped content blocks.
    func cardSurface(radius: CGFloat = Theme.Radius.large) -> some View {
        background(Theme.Surface.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Theme.Surface.stroke, lineWidth: 1)
            )
    }

    /// Tinted card surface (highlighted action cards).
    func tintedCard(_ color: Color, radius: CGFloat = Theme.Radius.large) -> some View {
        background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(color.opacity(0.45), lineWidth: 1)
            )
    }
}

// MARK: - Section icon chip

struct SectionIcon: View {
    let symbol: String
    var isActive = false
    var diameter: CGFloat = 32
    var fontSize: CGFloat = 14

    var body: some View {
        RoundedRectangle(cornerRadius: diameter * 0.28, style: .continuous)
            .fill(isActive ? Theme.Brand.accent : Theme.Surface.well)
            .frame(width: diameter, height: diameter)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: fontSize, weight: .medium))
                    .foregroundStyle(isActive ? Theme.Brand.onAccent : Theme.TextColor.primary)
                    .contentTransition(.symbolEffect(.replace))
            )
            .animation(Theme.Motion.state, value: isActive)
            .accessibilityHidden(true)
    }
}

// MARK: - Keyboard-glyph rendering

enum KeyboardGlyph {
    /// Convert "ctrl+shift+g" / "alt+t" / "cmd+,"  into ["⌃","⇧","G"] / ["⌥","T"] / ["⌘",","]
    static func tokens(for raw: String) -> [String] {
        raw.split(separator: "+").map { piece -> String in
            let token = piece.trimmingCharacters(in: .whitespaces)
            switch token.lowercased() {
            case "cmd", "command":     return "⌘"
            case "ctrl", "control":    return "⌃"
            case "alt", "option", "opt": return "⌥"
            case "shift":              return "⇧"
            case "tab":                return "⇥"
            case "return", "enter":    return "↩"
            case "esc", "escape":      return "⎋"
            case "space":              return "␣"
            case "delete", "backspace": return "⌫"
            case "left":  return "←"
            case "right": return "→"
            case "up":    return "↑"
            case "down":  return "↓"
            default:
                return token.count == 1 ? token.uppercased() : token.capitalized
            }
        }
    }

    /// Joined display, e.g. "⌃⇧G".
    static func display(_ raw: String) -> String {
        tokens(for: raw).joined()
    }

    /// Spoken name of a trigger key, e.g. "Right Option (⌥)".
    static func triggerName(for key: String) -> String {
        switch key {
        case "alt_r":     return "Right Option (⌥)"
        case "alt_l":     return "Left Option (⌥)"
        case "ctrl_r":    return "Right Control (⌃)"
        case "ctrl_l":    return "Left Control (⌃)"
        case "cmd_r":     return "Right Command (⌘)"
        case "cmd_l":     return "Left Command (⌘)"
        case "shift_r":   return "Right Shift (⇧)"
        case "shift_l":   return "Left Shift (⇧)"
        case "caps_lock": return "Caps Lock"
        default:          return key.uppercased()
        }
    }

    /// Trigger keys are physical key sides ("alt_r"), not modifier combos:
    /// render them with the side qualifier next to the symbol.
    static func triggerTokens(for key: String) -> [String] {
        switch key {
        case "alt_r":   return ["⌥", "Right"]
        case "alt_l":   return ["⌥", "Left"]
        case "ctrl_r":  return ["⌃", "Right"]
        case "ctrl_l":  return ["⌃", "Left"]
        case "cmd_r":   return ["⌘", "Right"]
        case "cmd_l":   return ["⌘", "Left"]
        case "shift_r": return ["⇧", "Right"]
        case "shift_l": return ["⇧", "Left"]
        case "caps_lock": return ["⇪"]
        default:        return [key.uppercased()]
        }
    }
}

// MARK: - Key cap

/// A key with an edge: the bottom line is thicker, like the real thing.
struct KeyCap: View {
    let label: String
    var emphasis: Bool = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Text(label)
            .font(emphasis ? Theme.Typography.captionEmphasized : Theme.Typography.monoSmall)
            .foregroundStyle(Theme.TextColor.primary)
            .padding(.horizontal, emphasis ? 8 : 6)
            .padding(.vertical, emphasis ? 3 : 2)
            .background(Theme.Surface.well, in: shape)
            .overlay(shape.strokeBorder(Theme.Surface.controlStroke, lineWidth: 1))
            .background(shape.fill(Theme.Surface.controlStroke).offset(y: 1.5))
            .padding(.bottom, 1.5)
    }
}
