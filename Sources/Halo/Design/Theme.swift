import AppKit
import SwiftUI

// Halo design system: "Studio Manuscript".
// The page is paper, the chrome is a console, and colour only ever means something:
//   cue gold  = where you are (the current word, the active script, the caret)
//   tally red = you are live (nothing else is ever red)
//   mint/amber = a talking point covered / skipped
// Everything else is warm ink on warm paper (light) or warm ink on near-black (dark).
// See docs/design/DESIGN.md for the reasoning and the screen specs.

// MARK: - Colour

/// Colour tokens. Each resolves for light or dark appearance at draw time (no asset catalog needed).
enum HaloColor {
    // Surfaces, back to front.
    /// Window background behind everything.
    static let canvas = dynamic(light: 0xF4F2ED, dark: 0x0F0E0C)
    /// The console: sidebar, transport bar, title strip. A step darker than canvas in both modes.
    static let chrome = dynamic(light: 0xEAE7E0, dark: 0x0A0908)
    /// The manuscript page you write on.
    static let page = dynamic(light: 0xFCFBF8, dark: 0x171613)
    /// Raised controls: segmented thumb, keycaps, secondary buttons, popovers.
    static let raised = dynamic(light: 0xFFFFFF, dark: 0x24221E)
    /// Recessed areas: segmented track, text fields, meter wells.
    static let well = dynamic(light: 0xE4E0D7, dark: 0x070706)

    // Ink.
    static let ink = dynamic(light: 0x1A1814, dark: 0xEFEBE3)
    static let inkSecondary = dynamic(light: 0x5E5950, dark: 0xA29C91)
    static let inkTertiary = dynamic(light: 0x8E887D, dark: 0x6D685F)
    /// Text drawn on top of an ink-filled control (inverted).
    static let inkInverse = dynamic(light: 0xFCFBF8, dark: 0x12110F)

    // Lines.
    static let hairline = dynamic(light: 0x1A1814, lightAlpha: 0.10, dark: 0xFFFFFF, darkAlpha: 0.075)
    static let hairlineStrong = dynamic(light: 0x1A1814, lightAlpha: 0.18, dark: 0xFFFFFF, darkAlpha: 0.14)
    /// 1px top highlight on raised/machined surfaces.
    static let bevel = dynamic(light: 0xFFFFFF, lightAlpha: 0.9, dark: 0xFFFFFF, darkAlpha: 0.07)

    // Meaning.
    /// Cue gold as a fill (current-word highlight, cue mark, meter). Same gold as the prompter's current word.
    static let cue = dynamic(light: 0xF5B83D, dark: 0xFFCC6B)
    /// Cue gold for text/strokes on the page (darkened in light mode for contrast).
    static let cueInk = dynamic(light: 0x8F5C00, dark: 0xFFCC6B)
    /// Faint cue wash: selected rundown row, text selection.
    static let cueWash = dynamic(light: 0xF5B83D, lightAlpha: 0.18, dark: 0xFFCC6B, darkAlpha: 0.12)
    /// Text on a cue-gold fill.
    static let onCue = dynamic(light: 0x1C1405, dark: 0x1C1405)
    /// Tally red: live / on air. Reserved. Never decorative, never for errors.
    static let tally = dynamic(light: 0xE0321C, dark: 0xFF4632)
    static let tallyGlow = dynamic(light: 0xFF5A3C, dark: 0xFF5A3C)
    /// Unlit tally lamp glass.
    static let tallyOff = dynamic(light: 0x5A231B, dark: 0x4D1C15)
    /// A covered talking point.
    static let covered = dynamic(light: 0x1E8650, dark: 0x73E09E)
    /// A skipped talking point / pace warning.
    static let skipped = dynamic(light: 0xB0630A, dark: 0xFF9E33)
    /// Destructive actions (delete). Deliberately not tally red.
    static let danger = dynamic(light: 0x9E2A1E, dark: 0xF08A7E)

    // The console key (Go live). Dark in both modes: one piece of hardware on the paper.
    static let keyTop = dynamic(light: 0x2A2723, dark: 0x3A3631)
    static let keyBottom = dynamic(light: 0x1B1916, dark: 0x2A2723)
    static let keyInk = dynamic(light: 0xF2EEE6, dark: 0xF2EEE6)
    static let liveKeyTop = dynamic(light: 0x3D1410, dark: 0x3A1310)
    static let liveKeyBottom = dynamic(light: 0x260B08, dark: 0x240B08)

    /// Builds a dynamic colour from 0xRRGGBB values.
    static func dynamic(light: UInt32, lightAlpha: CGFloat = 1, dark: UInt32, darkAlpha: CGFloat = 1) -> Color {
        Color(nsColor: dynamicNS(light: light, lightAlpha: lightAlpha, dark: dark, darkAlpha: darkAlpha))
    }

    static func dynamicNS(light: UInt32, lightAlpha: CGFloat = 1, dark: UInt32, darkAlpha: CGFloat = 1) -> NSColor {
        let l = NSColor(hex: light, alpha: lightAlpha), d = NSColor(hex: dark, alpha: darkAlpha)
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? d : l
        }
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

// MARK: - Space, shape, depth

/// 4-pt grid. Use these instead of literals.
enum HaloSpace {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 48
    /// Manuscript measure: the page text column never exceeds this (≈ 66 characters at 17 pt Newsreader).
    static let measure: CGFloat = 620
}

/// Radii are deliberately not one-size-fits-all. Small things are squarer (hardware), big things softer (paper).
enum HaloRadius {
    /// Keycaps, chips, tags.
    static let chip: CGFloat = 4
    /// Buttons, segmented control, toggles, fields.
    static let control: CGFloat = 7
    /// Rundown rows, inline panels.
    static let row: CGFloat = 8
    /// Floating panels, popovers, report sections.
    static let panel: CGFloat = 12
    /// The manuscript page.
    static let page: CGFloat = 14
}

/// Depth comes from hairlines and a 1px bevel, not drop shadows. Only things that float above other
/// windows (prompter, popovers) get a real shadow.
enum HaloElevation {
    static func floatingShadow(_ scheme: ColorScheme) -> (color: Color, radius: CGFloat, y: CGFloat) {
        (Color.black.opacity(scheme == .dark ? 0.55 : 0.18), 18, 8)
    }
}

// MARK: - Motion

/// Motion vocabulary. Physical, short, interruptible. High-frequency actions (selecting a row, opening a
/// menu, typing) get no animation at all.
enum HaloMotion {
    /// Toggles, segmented thumb, key press release. Fast and firm.
    static let snap = Animation.spring(response: 0.26, dampingFraction: 0.86)
    /// Panels, sheets, the prompter dropping from the notch.
    static let settle = Animation.spring(response: 0.42, dampingFraction: 0.82)
    /// Onboarding scene changes and other once-per-session moments. Allowed a hint of overshoot.
    static let stage = Animation.spring(response: 0.55, dampingFraction: 0.78)
    /// A lamp switching on: near-instant, then the bloom catches up.
    static let ignite = Animation.easeOut(duration: 0.09)
    static let bloom = Animation.easeOut(duration: 0.42)
    /// A lamp switching off: incandescent cool-down, slower than on.
    static let cool = Animation.easeIn(duration: 0.28)
    /// VU meter ballistics (99% in ~300 ms, per the VU standard).
    static let ballistics = Animation.easeOut(duration: 0.30)
    /// Hover feedback.
    static let hover = Animation.easeOut(duration: 0.12)

    /// Honour Reduce Motion: returns nil (no animation) when the user asked for less motion.
    static func respecting(_ a: Animation) -> Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : a
    }
}

// MARK: - Formatting

enum HaloFormat {
    /// "4:07" under an hour, "1:04:07" over. Always tabular (use with HaloType.mono).
    static func runTime(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Broadcast-style timecode for live counters: "00:41", "12:03".
    static func timecode(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
                         : String(format: "%02d:%02d", s / 60, s % 60)
    }

    /// Estimated run time for a script at a natural pace (140 wpm).
    static func estimatedRunTime(words: Int, wpm: Double = 140) -> String {
        runTime(Double(words) / wpm * 60)
    }
}
