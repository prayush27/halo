import AppKit
import SwiftUI

/// Inside the notch (DESIGN-v3 "Black Glass"). The notch is always black, so these are fixed values: white
/// light for the spoken word, red only while live. No gold, no green, no amber.
enum NotchInk {
    /// Words already said.
    static let wordRead = Color.white.opacity(0.28)
    static let wordReadNS = NSColor(white: 1, alpha: 0.28)
    /// Words coming up.
    static let wordAhead = Color.white.opacity(0.62)
    static let wordAheadNS = NSColor(white: 1, alpha: 0.62)
    /// The current word: full white plus a soft bloom.
    static let wordNowNS = NSColor.white
    /// Bloom around the current word (points, alpha).
    static let bloomRadius: CGFloat = 6
    static let bloomAlpha: CGFloat = 0.55
    /// Stage directions: quieter than words ahead, a touch above words read.
    static let directionNS = NSColor(white: 1, alpha: 0.36)
    /// Timer and small status.
    static let ink2 = Color.white.opacity(0.45)
    /// The only accent: live.
    static let tally = Color(red: 1, green: 0x3B / 255.0, blue: 0x2F / 255.0)
    /// Progress hairline.
    static let hairline = Color.white.opacity(0.20)
}

/// Motion for the notch (DESIGN-v3 "Motion"). Every notch shape change uses `notch`; content lags it.
enum NotchMotion {
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Every notch shape change. Reduce Motion: a 0.2 s ease.
    static var notch: Animation { reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: openResponse, dampingFraction: openDamping) }
    /// Critically damped for retracting: it tucks back into the hardware without a wobble.
    static var retract: Animation { reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: closeResponse, dampingFraction: closeDamping) }
    /// Open: quick with a hint of give (≈1.5% overshoot), the Dynamic Island's feel rather than a bounce.
    static let openResponse = 0.42, openDamping = 0.8
    /// Close: no overshoot, so the shape never pokes back out of the notch.
    static let closeResponse = 0.4, closeDamping = 1.0
    /// UI spring for small chrome.
    static var ui: Animation { reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.82) }
    /// Content enters this long after its container starts moving.
    static let contentLag: TimeInterval = 0.08
    /// ... rising this far as it fades in.
    static let rise: CGFloat = 5
    /// Count-in: three ticks this far apart, after the shape has grown.
    static let tickInterval: TimeInterval = 0.35
    static let tickCount = 3
    /// How far each tick pushes the lower edge down.
    static let tickPulse: CGFloat = 3
    /// Silence: the shape breathes this much over this period, after this much quiet.
    static let breathScale: CGFloat = 0.01
    static let breathPeriod: TimeInterval = 3
    static let breathAfter: TimeInterval = 1.2
    /// End summary pill stays this long.
    static let summaryHold: TimeInterval = 3
}

/// Retired v2 palette. Kept only for code outside the prompter that still references it (onboarding brand);
/// nothing in the notch uses it.
enum HaloPalette {
    static let accent = Color(red: 1.0, green: 0.80, blue: 0.42)
    static let accentNS = NSColor(srgbRed: 1.0, green: 0.80, blue: 0.42, alpha: 1)
    static let ink = Color.white
    static let inkSecondary = Color.white.opacity(0.62)
    static let inkTertiary = Color.white.opacity(0.38)
    static let hairline = Color.white.opacity(0.10)
}

extension PrompterFontStyle {
    /// Font for spoken text at `size`.
    func nsFont(size: CGFloat) -> NSFont {
        switch self {
        case .standard:
            return NSFont.systemFont(ofSize: size, weight: .medium)
        case .rounded:
            let base = NSFont.systemFont(ofSize: size, weight: .semibold)
            return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
        case .serif:
            // New York, the face Halo sets your words in everywhere else.
            return HaloType.nsManuscript(size, weight: 500)
        case .legible:
            return NSFont(name: "Verdana", size: size * 0.94) ?? NSFont.systemFont(ofSize: size, weight: .medium)
        }
    }

    /// Italic variant for stage directions.
    func nsItalicFont(size: CGFloat) -> NSFont {
        let f = nsFont(size: size)
        let d = f.fontDescriptor.withSymbolicTraits(.italic)
        return NSFont(descriptor: d, size: size) ?? f
    }

    /// Extra letter spacing (points per glyph).
    func tracking(size: CGFloat) -> CGFloat {
        switch self {
        case .standard: -0.015 * size
        case .rounded: 0.1
        case .serif: 0.15
        case .legible: size * 0.035
        }
    }

    /// SwiftUI font for points mode and labels.
    func swiftUIFont(size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        switch self {
        case .standard: .system(size: size, weight: weight == .semibold ? .medium : weight)
        case .rounded: .system(size: size, weight: weight, design: .rounded)
        case .serif: Font(HaloType.nsManuscript(size, weight: weight == .semibold ? 500 : 400))
        case .legible: .custom("Verdana", size: size * 0.94)
        }
    }
}

/// All prompter geometry in one place, so the panel frame and the SwiftUI layout always agree.
struct PrompterMetrics: Equatable {
    var settings: HaloSettings
    /// Notch size on the target screen (zero if none).
    var notch: CGSize
    /// True when the prompter floats below the top edge (calibrated down), so it gets all-round corners.
    var floating: Bool

    /// Concave "shoulder" radius where the shape meets the top edge (like the hardware notch's own flare).
    var shoulder: CGFloat { floating ? 0 : 8 }
    /// Continuous bottom corners: concentric with the text inset, like the Dynamic Island.
    var bottomRadius: CGFloat { min(26, 14 + settings.fontSize * 0.4) }
    /// Transparent margin around the shape for its shadow.
    static let shadowPad: CGFloat = 16

    /// The band level with the notch where status "ears" live.
    var topBand: CGFloat { notch.height > 0 ? notch.height : 26 }
    /// DESIGN-v3: line height 1.18. Luminance carries the reading line now (no highlight box needs room).
    var lineAdvance: CGFloat { (settings.fontSize * 1.18).rounded() }
    /// The visible lines plus a sliver of the next one, so you can see what's coming without a third line.
    var textHeight: CGFloat { (lineAdvance * (CGFloat(max(1, settings.visibleLines)) + 0.3)).rounded() }
    var bottomInset: CGFloat { 12 }
    var horizontalInset: CGFloat { max(18, bottomRadius * 0.85) }

    /// Wide enough for the tally and the clock either side of the camera, and no wider than asked.
    var shapeWidth: CGFloat { max(settings.width, notch.width + 150) }
    var shapeHeight: CGFloat { topBand + 2 + textHeight + bottomInset }

    /// Full panel size including shoulders and shadow margin.
    var panelSize: CGSize {
        CGSize(width: shapeWidth + 2 * shoulder + 2 * Self.shadowPad,
               height: shapeHeight + Self.shadowPad + (floating ? Self.shadowPad : 0))
    }

    /// The end summary ("3:42 · 138 wpm"): the notch grows a short chin under the camera.
    func summarySize(textWidth: CGFloat) -> CGSize {
        let chin: CGFloat = 30
        let w = max(notch.width, textWidth + 36)
        return CGSize(width: w, height: (notch.height > 0 ? notch.height : 0) + chin)
    }

    /// Collapsed size of the shape (it grows out of the notch).
    var collapsedSize: CGSize {
        notch.width > 0 ? CGSize(width: notch.width, height: notch.height) : CGSize(width: 140, height: 0)
    }
}

/// Type inside the notch: system faces only, defined here so the prompter doesn't drift with window type.
enum NotchType {
    /// Small status ("Manual", "Paused").
    static let status = Font.system(size: 11, weight: .medium)
    /// Elapsed time: tabular so it doesn't jitter.
    static let time = Font.system(size: 11.5, weight: .medium).monospacedDigit()
    /// End summary in the chin.
    static let summary = Font.system(size: 13, weight: .semibold).monospacedDigit()
    static let summaryNS = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)

    /// m:ss (h:mm:ss past an hour).
    static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t.rounded(.down)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}
