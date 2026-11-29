import AppKit
import SwiftUI

// Halo design system v3: "Black Glass" (docs/design/DESIGN-v3.md).
//
// The notch is the app. One black shape, white light for the spoken word, red only while live. Everything
// else steps back: a near-black window, three greys of ink, system type. There is no brand colour.
// v1/v2 token names are kept so every surface still compiles; they resolve to v3 values (the gold is gone).

// MARK: - Colour

/// Colour tokens. Each resolves for light or dark appearance at draw time.
enum HaloColor {
    // MARK: v3 tokens

    /// The notch and every notch replica. Black in both appearances: it is hardware.
    static let glass = Color.black
    /// Window background.
    static let window = dynamic(light: 0xF4F3F0, dark: 0x0E0E10)
    /// The rare raised surface (sheet, popover, toast).
    static let raised = dynamic(light: 0xFFFFFF, dark: 0x18181B)
    /// Row hover.
    static let hover = dynamic(light: 0x000000, lightAlpha: 0.04, dark: 0xFFFFFF, darkAlpha: 0.05)
    /// Selected row.
    static let selected = dynamic(light: 0x000000, lightAlpha: 0.06, dark: 0xFFFFFF, darkAlpha: 0.08)
    /// Separators. Use sparingly; prefer spacing.
    static let hairline = dynamic(light: 0x000000, lightAlpha: 0.08, dark: 0xFFFFFF, darkAlpha: 0.08)

    // Ink.
    static let ink = dynamic(light: 0x1C1C1E, dark: 0xF5F5F2)
    static let ink2 = dynamic(light: 0x6E6E73, dark: 0x8C8C91)
    static let ink3 = dynamic(light: 0xA1A1A6, dark: 0x5A5A5F)

    /// The only accent: live state, the recording dot, destructive actions.
    static let tally = Color(nsColor: NSColor(hex: 0xFF3B2F))

    // Inside the notch (always on black).
    /// Words already said.
    static let wordRead = Color.white.opacity(0.28)
    /// Words coming up.
    static let wordAhead = Color.white.opacity(0.62)
    /// The current word: full white. Pair with `.haloBloom()` for its soft glow. No box, no underline.
    static let wordNow = Color.white
    /// Timer and small status inside the notch.
    static let notchInk2 = Color.white.opacity(0.45)

    // MARK: v2 names (compatibility), now resolving to v3 values

    static let canvas = window
    static let chrome = window
    /// The writing surface is the window itself in v3 (no paper card).
    static let page = window
    /// Recessed areas: fields, tracks.
    static let well = dynamic(light: 0x000000, lightAlpha: 0.05, dark: 0xFFFFFF, darkAlpha: 0.06)
    static let inkSecondary = ink2
    static let inkTertiary = ink3
    /// Text drawn on top of an ink-filled control (inverted).
    static let inkInverse = dynamic(light: 0xFFFFFF, dark: 0x0E0E10)
    static let hairlineStrong = dynamic(light: 0x000000, lightAlpha: 0.14, dark: 0xFFFFFF, darkAlpha: 0.14)
    static let bevel = dynamic(light: 0xFFFFFF, lightAlpha: 0.9, dark: 0xFFFFFF, darkAlpha: 0.08)

    static let notch = glass
    static let notchInk = Color.white
    static let notchInkSecondary = notchInk2
    /// Edge on the notch in dark mode so black still separates from a near-black window.
    static let notchEdge = dynamic(light: 0x000000, lightAlpha: 0, dark: 0xFFFFFF, darkAlpha: 0.09)

    // Retired gold. Everything that used to be lit gold is now plain ink (or white light on the notch).
    static let halo = ink
    static let haloInk = ink
    static let haloWash = selected
    /// Glow around lit things: white light, never yellow.
    static let haloGlow = Color.white

    // State.
    /// A covered talking point: ink with a check glyph, not green.
    static let covered = ink
    /// A skipped talking point / a quiet warning.
    static let skipped = ink2
    /// Destructive actions.
    static let danger = tally

    // v1 names.
    static let cue = halo
    static let cueInk = haloInk
    static let cueWash = haloWash
    static let onCue = inkInverse
    static let tallyGlow = tally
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
    static let canvasNS = dynamicNS(light: 0xF4F3F0, dark: 0x0E0E10)
    static let windowNS = canvasNS
    // AppKit twins of the ink tokens (NSTextView, menus).
    static let inkNS = dynamicNS(light: 0x1C1C1E, dark: 0xF5F5F2)
    static let ink2NS = dynamicNS(light: 0x6E6E73, dark: 0x8C8C91)
    static let ink3NS = dynamicNS(light: 0xA1A1A6, dark: 0x5A5A5F)
    static let selectedNS = dynamicNS(light: 0x000000, lightAlpha: 0.10, dark: 0xFFFFFF, darkAlpha: 0.14)
    static let tallyNS = NSColor(hex: 0xFF3B2F)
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
    static let row: CGFloat = 8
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

/// Motion vocabulary (DESIGN-v3 "Motion"): two springs. `ui` for everything that isn't the notch, `notch` for
/// every notch shape change. Content enters `contentLag` after its container, rising a few points.
/// Both springs become a 0.2 s ease under Reduce Motion.
enum HaloMotion {
    /// v3 UI spring: response 0.42, damping 0.82. Rows, panels, the list ↔ editor slide.
    static var ui: Animation { reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.82) }
    /// v3 notch spring: response 0.55, damping 0.72 (≈3% overshoot). Every notch shape change.
    static var notch: Animation { reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.72) }
    /// How long content waits for its container before entering (60–80 ms).
    static let contentLag: Double = 0.07
    /// How far content rises as it enters.
    static let contentRise: CGFloat = 5
    /// `ui`, delayed by `contentLag`: content arriving inside a container that is itself animating.
    static var content: Animation { ui.delay(reduceMotion ? 0 : contentLag) }

    // v2 names, now mapped onto the two v3 springs.
    static var snap: Animation { ui }
    static var settle: Animation { ui }
    static var stage: Animation { ui }
    static var bloom: Animation { notch }
    /// Light coming on and going off (tally, bloom): quick on, slower off.
    static let ignite = Animation.easeOut(duration: 0.12)
    static let cool = Animation.easeIn(duration: 0.3)
    /// Level meters.
    static let ballistics = Animation.easeOut(duration: 0.18)
    /// Hover feedback.
    static let hover = Animation.easeOut(duration: 0.12)

    /// True when the user turned on Reduce Motion (System Settings › Accessibility › Display).
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Honour Reduce Motion for decorative animation: nil (no animation) when the user asked for less motion.
    /// The v3 springs already degrade to an ease, so they can go straight to `withAnimation`.
    static func respecting(_ a: Animation) -> Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : a
    }
}

extension AnyTransition {
    /// v3 arrival: rises `contentRise` points as it fades in, `contentLag` after its container. Never a bare fade.
    static var haloRise: AnyTransition {
        .asymmetric(insertion: AnyTransition.modifier(active: HaloRiseModifier(p: 0), identity: HaloRiseModifier(p: 1))
                        .animation(HaloMotion.content),
                    removal: AnyTransition.modifier(active: HaloRiseModifier(p: 0), identity: HaloRiseModifier(p: 1))
                        .animation(HaloMotion.ui.speed(1.6)))
    }
}

struct HaloRiseModifier: ViewModifier {
    var p: Double
    func body(content: Content) -> some View {
        content.opacity(p).offset(y: (1 - p) * HaloMotion.contentRise)
    }
}

extension View {
    /// Content that lags its container: shown → rises in after `contentLag`; hidden → sinks and fades quickly.
    func haloArrive(_ shown: Bool) -> some View {
        self.opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : HaloMotion.contentRise)
            .animation(shown ? HaloMotion.content : HaloMotion.ui.speed(1.6), value: shown)
    }

    /// The soft white bloom (≈6 pt) around the word being spoken (`wordNow`). No box, no underline, no colour.
    func haloBloom(_ radius: CGFloat = 6, on: Bool = true) -> some View {
        self.shadow(color: .white.opacity(on ? 0.5 : 0), radius: on ? radius * 0.45 : 0)
            .shadow(color: .white.opacity(on ? 0.28 : 0), radius: on ? radius : 0)
    }
}

// MARK: - Haptics and sound

/// Trackpad haptics (DESIGN-v3 "Sound and haptics").
@MainActor
enum HaloHaptics {
    /// Count-in ticks and speed-dial detents.
    static func levelChange() { perform(.levelChange) }
    /// A dragged prompter snapping under the camera.
    static func alignment() { perform(.alignment) }
    /// Anything else that deserves a tap.
    static func generic() { perform(.generic) }

    static func perform(_ p: NSHapticFeedbackManager.FeedbackPattern) {
        NSHapticFeedbackManager.defaultPerformer.perform(p, performanceTime: .now)
    }
}

/// Four soft, short sounds at most, all system sounds (nothing bundled). Off when the user turned off
/// "Play user interface sound effects", or with `HaloSound.enabled = false` (one switch for all of them).
@MainActor
enum HaloSound {
    enum Cue {
        case select, goLive, tick, end
        var systemName: String {
            switch self {
            case .select: "Tink"
            case .goLive: "Blow"
            case .tick: "Pop"
            case .end: "Bottle"
            }
        }
        var volume: Float {
            switch self {
            case .select: 0.15
            case .goLive: 0.2
            case .tick: 0.14
            case .end: 0.18
            }
        }
    }

    private static let key = "halo.sounds"

    /// The one switch. Defaults to the system's "Play user interface sound effects".
    static var enabled: Bool {
        get {
            if let v = UserDefaults.standard.object(forKey: key) as? Bool { return v }
            let g = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)
            return (g?["com.apple.sound.uiaudio.enabled"] as? Int ?? 1) != 0
        }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    private static var cache: [Cue: NSSound] = [:]

    static func play(_ cue: Cue) {
        guard enabled else { return }
        guard let s = cache[cue] ?? (NSSound(named: NSSound.Name(cue.systemName))?.copy() as? NSSound) else { return }
        cache[cue] = s
        s.volume = cue.volume
        s.stop()
        s.play()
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
