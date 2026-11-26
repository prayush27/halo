import AppKit
import SwiftUI

// Halo design system v2: "Eyeline".
//
// Everything in Halo comes from one place: the camera at the top of your screen. The notch is black glass,
// and the only light in the app is the halo — a warm gold that means "your eyes go here" (the word you're
// reading, the script you left off in, the moment you're live). The rest is quiet, neutral, native macOS 26:
// system type (SF Pro, New York), true greys, Liquid Glass only on floating controls.
// See docs/design/DESIGN-v2.md. v1 ("Studio Manuscript") names are kept so existing screens still compile;
// they now resolve to v2 values.

// MARK: - Colour

/// Colour tokens. Each resolves for light or dark appearance at draw time.
enum HaloColor {
    // Surfaces, back to front. True neutral greys (no warm paper, no beige).
    /// Window background behind everything.
    static let canvas = dynamic(light: 0xF5F5F7, dark: 0x161618)
    /// Sidebar / secondary column when it isn't glass. A hair darker than canvas.
    static let chrome = dynamic(light: 0xEDEDF0, dark: 0x111113)
    /// The script page you write on.
    static let page = dynamic(light: 0xFFFFFF, dark: 0x1E1E21)
    /// Raised controls: segmented thumb, popovers, cards.
    static let raised = dynamic(light: 0xFFFFFF, dark: 0x2C2C30)
    /// Recessed areas: segmented track, fields, meter tracks.
    static let well = dynamic(light: 0x000000, lightAlpha: 0.055, dark: 0xFFFFFF, darkAlpha: 0.07)

    // Ink.
    static let ink = dynamic(light: 0x1D1D1F, dark: 0xF5F5F7)
    static let inkSecondary = dynamic(light: 0x6E6E73, dark: 0xA1A1A8)
    static let inkTertiary = dynamic(light: 0xA1A1A6, dark: 0x6C6C72)
    /// Text drawn on top of an ink-filled control (inverted).
    static let inkInverse = dynamic(light: 0xFFFFFF, dark: 0x111113)

    // Lines. Felt, not seen.
    static let hairline = dynamic(light: 0x000000, lightAlpha: 0.08, dark: 0xFFFFFF, darkAlpha: 0.08)
    static let hairlineStrong = dynamic(light: 0x000000, lightAlpha: 0.14, dark: 0xFFFFFF, darkAlpha: 0.14)
    /// Top-edge highlight on dark glass (the notch, the Go live button).
    static let bevel = dynamic(light: 0xFFFFFF, lightAlpha: 0.9, dark: 0xFFFFFF, darkAlpha: 0.10)

    // The notch. Black in both appearances: it is hardware.
    static let notch = Color.black
    static let notchInk = Color.white
    static let notchInkSecondary = Color.white.opacity(0.55)
    /// Edge on the notch in dark mode so black still separates from a near-black window.
    static let notchEdge = dynamic(light: 0x000000, lightAlpha: 0, dark: 0xFFFFFF, darkAlpha: 0.13)

    // The halo: the only light in the app.
    /// Halo gold as a fill: the reading word, the live ring, the "you left off here" mark.
    static let halo = dynamic(light: 0xFFB929, dark: 0xFFC94D)
    /// Halo gold for text/strokes on a light page (darkened for contrast in light mode).
    static let haloInk = dynamic(light: 0x9A6400, dark: 0xFFCC66)
    /// Faint halo wash: selected script, text selection, "you left off here" highlight.
    static let haloWash = dynamic(light: 0xFFB929, lightAlpha: 0.15, dark: 0xFFC94D, darkAlpha: 0.16)
    /// The glow around lit things.
    static let haloGlow = Color(red: 1.0, green: 0.78, blue: 0.33)

    // State.
    /// A covered talking point.
    static let covered = dynamic(light: 0x23883F, dark: 0x5FD37E)
    /// A skipped talking point / pace warning.
    static let skipped = dynamic(light: 0xB86A00, dark: 0xFFA23A)
    /// Destructive actions (delete, stop). System red.
    static let danger = dynamic(light: 0xD70015, dark: 0xFF453A)

    // MARK: v1 names (compatibility). New code should use the v2 names above.
    static let cue = halo
    static let cueInk = haloInk
    static let cueWash = haloWash
    static let onCue = dynamic(light: 0x1D1400, dark: 0x1D1400)
    /// v2: "live" is the halo lit, not a red tally lamp.
    static let tally = halo
    static let tallyGlow = haloGlow
    static let tallyOff = dynamic(light: 0x000000, lightAlpha: 0.18, dark: 0xFFFFFF, darkAlpha: 0.22)
    static let keyTop = Color(white: 0.10)
    static let keyBottom = Color.black
    static let keyInk = Color.white
    static let liveKeyTop = Color(white: 0.10)
    static let liveKeyBottom = Color.black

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

    /// Window background for AppKit (`NSWindow.backgroundColor`).
    static let canvasNS = dynamicNS(light: 0xF5F5F7, dark: 0x161618)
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
    /// Script measure: the page text column never exceeds this (≈ 64 characters of New York 19).
    static let measure: CGFloat = 640
}

/// Radii follow macOS 26: small controls are rounded rectangles, large controls are capsules, and nested
/// shapes are concentric (inner radius = outer radius − padding). Prefer `ConcentricRectangle` when nested.
enum HaloRadius {
    /// Tags, small chips.
    static let chip: CGFloat = 5
    /// Small/medium controls, fields.
    static let control: CGFloat = 8
    /// List rows, inline panels.
    static let row: CGFloat = 10
    /// Cards, grouped sections, popovers.
    static let panel: CGFloat = 14
    /// Script page thumbnails and the page itself.
    static let page: CGFloat = 12
    /// Windows with a toolbar on macOS 26 (match the system so inner shapes stay concentric).
    static let window: CGFloat = 16
}

/// Depth: documents (pages) get a soft, real shadow like a sheet of paper on a desk; controls get none;
/// only the notch and floating glass get a heavy shadow.
enum HaloElevation {
    static func floatingShadow(_ scheme: ColorScheme) -> (color: Color, radius: CGFloat, y: CGFloat) {
        (Color.black.opacity(scheme == .dark ? 0.55 : 0.16), 24, 10)
    }
    static func pageShadow(_ scheme: ColorScheme) -> (color: Color, radius: CGFloat, y: CGFloat) {
        (Color.black.opacity(scheme == .dark ? 0.45 : 0.07), 10, 3)
    }
}

// MARK: - Motion

/// Motion vocabulary: springs only (duration + bounce, per WWDC23 "Animate with springs"), interruptible,
/// and nothing that happens a hundred times a day is animated.
enum HaloMotion {
    /// Toggles, segmented thumb, hover lifts. Fast, no bounce.
    static let snap = Animation.spring(duration: 0.24, bounce: 0)
    /// Panels, popovers, the prompter dropping from the notch, sidebar items moving.
    static let settle = Animation.spring(duration: 0.38, bounce: 0.08)
    /// Once-per-session moments: home → editor zoom, onboarding scenes, the launch bloom.
    static let stage = Animation.spring(duration: 0.55, bounce: 0.14)
    /// The notch growing into a window (launch) and the editor flying up into the notch (go live).
    static let bloom = Animation.spring(duration: 0.62, bounce: 0.12)
    /// The halo lighting up: quick on, slow off (like a lamp).
    static let ignite = Animation.easeOut(duration: 0.12)
    static let cool = Animation.easeIn(duration: 0.35)
    /// Level meters.
    static let ballistics = Animation.easeOut(duration: 0.18)
    /// Hover feedback.
    static let hover = Animation.easeOut(duration: 0.12)

    /// True when the user turned on Reduce Motion (System Settings › Accessibility › Display).
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Honour Reduce Motion: returns nil (no animation) when the user asked for less motion.
    static func respecting(_ a: Animation) -> Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : a
    }
}

// MARK: - Formatting

enum HaloFormat {
    /// "4:07" under an hour, "1:04:07" over. Use with `.monospacedDigit()`.
    static func runTime(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Live elapsed time: "0:41", "12:03". (v1 zero-padded "00:41" broadcast timecode is gone.)
    static func timecode(_ seconds: TimeInterval) -> String { runTime(seconds.rounded(.down)) }

    /// Estimated run time for a script at a natural pace (140 wpm).
    static func estimatedRunTime(words: Int, wpm: Double = 140) -> String {
        runTime(Double(words) / wpm * 60)
    }

    /// Human length: "About 4 min", "Under a minute".
    static func aboutLength(words: Int, wpm: Double = 140) -> String {
        let minutes = Double(words) / wpm
        if words == 0 { return "Empty" }
        if minutes < 1 { return "Under a minute" }
        return "About \(Int(minutes.rounded())) min"
    }
}
