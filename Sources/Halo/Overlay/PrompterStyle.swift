import AppKit
import SwiftUI

/// Halo's visual language. One warm accent (the "halo" glow), everything else is white on true black.
enum HaloPalette {
    /// Warm halo gold, used for the current word, the live dot and the progress bar.
    static let accent = Color(red: 1.0, green: 0.80, blue: 0.42)
    static let accentNS = NSColor(srgbRed: 1.0, green: 0.80, blue: 0.42, alpha: 1)
    /// Skipped talking points / pace warnings.
    static let amber = Color(red: 1.0, green: 0.62, blue: 0.20)
    /// Covered talking points.
    static let mint = Color(red: 0.45, green: 0.88, blue: 0.62)
    static let ink = Color.white
    static let inkSecondary = Color.white.opacity(0.62)
    static let inkTertiary = Color.white.opacity(0.38)
    static let hairline = Color.white.opacity(0.10)
}

extension PrompterFontStyle {
    /// Font for spoken text at `size`.
    func nsFont(size: CGFloat) -> NSFont {
        switch self {
        case .rounded:
            let base = NSFont.systemFont(ofSize: size, weight: .semibold)
            return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
        case .serif:
            let base = NSFont.systemFont(ofSize: size, weight: .medium)
            return base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? base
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
        case .rounded: 0.1
        case .serif: 0.15
        case .legible: size * 0.035
        }
    }

    /// SwiftUI font for points mode and labels.
    func swiftUIFont(size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        switch self {
        case .rounded: .system(size: size, weight: weight, design: .rounded)
        case .serif: .system(size: size, weight: weight == .semibold ? .medium : weight, design: .serif)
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

    /// Concave "shoulder" radius where the shape meets the top edge.
    var shoulder: CGFloat { floating ? 0 : 10 }
    var bottomRadius: CGFloat { min(26, 14 + settings.fontSize * 0.3) }
    /// Transparent margin around the shape for its shadow.
    static let shadowPad: CGFloat = 22

    /// The band level with the notch where status "ears" live.
    var topBand: CGFloat { notch.height > 0 ? notch.height : 26 }
    var lineAdvance: CGFloat { (settings.fontSize * 1.42).rounded() }
    var textHeight: CGFloat { lineAdvance * (CGFloat(max(1, settings.visibleLines)) + 0.5) }
    var bottomInset: CGFloat { 14 }
    var horizontalInset: CGFloat { max(20, bottomRadius * 0.9) }

    var shapeWidth: CGFloat { max(settings.width, notch.width + 160) }
    var shapeHeight: CGFloat { topBand + 4 + textHeight + bottomInset }

    /// Full panel size including shoulders and shadow margin.
    var panelSize: CGSize {
        CGSize(width: shapeWidth + 2 * shoulder + 2 * Self.shadowPad,
               height: shapeHeight + Self.shadowPad + (floating ? Self.shadowPad : 0))
    }

    /// Collapsed size of the shape (it grows out of the notch).
    var collapsedSize: CGSize {
        notch.width > 0 ? CGSize(width: notch.width, height: notch.height) : CGSize(width: 140, height: 0)
    }
}
