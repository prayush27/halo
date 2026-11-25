import AppKit
import CoreText
import SwiftUI

// Typography v2: Apple's own faces, used with care. Nothing is bundled.
//
//   SF Pro (system)          the interface. Text/Display optical sizes switch automatically at 20 pt.
//   SF Pro Expanded          the voice: wordmark, home title, big numbers. Sparingly (≤ 1 per screen).
//   New York (system serif)  the words you will say out loud: the script page, page thumbnails, quotes.
//   Monospaced digits        every number that changes (`.monospacedDigit()`), never a mono font.
//
// Why: the "AI look" is a handful of free web fonts (Inter, Instrument, Geist, Newsreader, Fraunces, Plex,
// Space Grotesk…). SF's width axis and New York only exist natively on Apple platforms, so a page generated
// for the web can't have them; used with tight display tracking and real hierarchy they read as a Mac app
// made by people who know the platform. Licensing: system fonts via system APIs, so nothing to embed.

// MARK: - Fonts (bundling removed)

/// v1 registered bundled OFL fonts. v2 uses system fonts only, so this is a no-op kept for call sites.
@MainActor
enum HaloFonts {
    static func register() {}
    static var allFamiliesAvailable: Bool { true }
    static func report() -> String {
        HaloFace.allCases.map { face in
            let f = face.nsFont(14)
            return "  \(face): \(f.fontName) (\(f.familyName ?? "?"))"
        }.joined(separator: "\n")
    }
}

/// The faces Halo designs with. All are system faces resolved through AppKit's system-font APIs.
enum HaloFace: CaseIterable {
    case text, display, expanded, compressed, serif, serifItalic, rounded

    func nsFont(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        switch self {
        case .text, .display: NSFont.systemFont(ofSize: size, weight: weight)
        case .expanded: NSFont.systemFont(ofSize: size, weight: weight, width: .expanded)
        case .compressed: NSFont.systemFont(ofSize: size, weight: weight, width: .compressed)
        case .serif: HaloType.nsSerif(size, weight)
        case .serifItalic: HaloType.nsSerif(size, weight, italic: true)
        case .rounded: HaloType.nsDesign(.rounded, size, weight)
        }
    }
}

// MARK: - Type helpers

enum HaloType {
    enum Weight: CGFloat {
        case light = 300, regular = 400, medium = 500, semibold = 600, bold = 700, heavy = 800, black = 900
        var system: NSFont.Weight {
            switch self {
            case .light: .light; case .regular: .regular; case .medium: .medium; case .semibold: .semibold
            case .bold: .bold; case .heavy: .heavy; case .black: .black
            }
        }
        var swiftUI: Font.Weight {
            switch self {
            case .light: .light; case .regular: .regular; case .medium: .medium; case .semibold: .semibold
            case .bold: .bold; case .heavy: .heavy; case .black: .black
            }
        }
    }

    enum Width {
        case standard, condensed, compressed, expanded
        var ns: NSFont.Width {
            switch self { case .standard: .standard; case .condensed: .condensed; case .compressed: .compressed; case .expanded: .expanded }
        }
    }

    // AppKit fonts (NSTextView editors, attributed strings, menus).

    /// SF Pro at any width.
    static func nsSF(_ size: CGFloat, _ weight: Weight = .regular, width: Width = .standard) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: weight.system, width: width.ns)
    }

    /// New York. Optical size is chosen by the system from the point size.
    static func nsSerif(_ size: CGFloat, _ weight: NSFont.Weight = .regular, italic: Bool = false) -> NSFont {
        var d = NSFont.systemFont(ofSize: size, weight: weight).fontDescriptor
        d = d.withDesign(.serif) ?? d
        if italic { d = d.withSymbolicTraits(.italic) }
        return NSFont(descriptor: d, size: size) ?? NSFont.systemFont(ofSize: size, weight: weight)
    }

    static func nsDesign(_ design: NSFontDescriptor.SystemDesign, _ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        return base.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    }

    /// SF Pro with tabular (monospaced) digits — the v2 replacement for every mono font.
    static func nsNumeric(_ size: CGFloat, _ weight: Weight = .regular, width: Width = .standard) -> NSFont {
        let f = nsSF(size, weight, width: width)
        let d = f.fontDescriptor.addingAttributes([.featureSettings: [[
            NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
            NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
        ]]])
        return NSFont(descriptor: d, size: size) ?? f
    }

    // v1 AppKit names → v2 faces.
    /// v1 Instrument Serif display → SF Pro Bold.
    static func nsDisplay(_ size: CGFloat, italic: Bool = false) -> NSFont { nsSF(size, .bold) }
    /// v1 Instrument Sans → SF Pro. `width` < 88 maps to Condensed.
    static func nsUI(_ size: CGFloat, _ weight: Weight = .regular, width: CGFloat = 100) -> NSFont {
        nsSF(size, weight, width: width < 88 ? .condensed : .standard)
    }
    /// v1 Newsreader → New York.
    static func nsManuscript(_ size: CGFloat, weight: CGFloat = 400, italic: Bool = false) -> NSFont {
        nsSerif(size, (Weight(rawValue: (weight / 100).rounded() * 100) ?? .regular).system, italic: italic)
    }
    /// v1 IBM Plex Mono → SF Pro with tabular digits. (No mono font anywhere in v2.)
    static func nsMono(_ size: CGFloat, _ weight: Weight = .regular) -> NSFont { nsNumeric(size, weight) }

    // SwiftUI fonts.

    static func sf(_ size: CGFloat, _ weight: Weight = .regular, width: Width = .standard) -> Font {
        Font(nsSF(size, weight, width: width))
    }
    static func expanded(_ size: CGFloat, _ weight: Weight = .semibold) -> Font { sf(size, weight, width: .expanded) }
    static func compressed(_ size: CGFloat, _ weight: Weight = .semibold) -> Font { sf(size, weight, width: .compressed) }
    static func serif(_ size: CGFloat, _ weight: Weight = .regular, italic: Bool = false) -> Font {
        Font(nsSerif(size, weight.system, italic: italic))
    }
    static func numeric(_ size: CGFloat, _ weight: Weight = .regular, width: Width = .standard) -> Font {
        Font(nsNumeric(size, weight, width: width))
    }

    // v1 SwiftUI names → v2.
    static func display(_ size: CGFloat, italic: Bool = false) -> Font { Font(nsDisplay(size, italic: italic)) }
    static func ui(_ size: CGFloat, _ weight: Weight = .regular, width: CGFloat = 100) -> Font {
        Font(nsUI(size, weight, width: width))
    }
    static func manuscript(_ size: CGFloat, weight: CGFloat = 400, italic: Bool = false) -> Font {
        Font(nsManuscript(size, weight: weight, italic: italic))
    }
    static func mono(_ size: CGFloat, _ weight: Weight = .regular) -> Font { Font(nsMono(size, weight)) }
}

/// The type scale. Apply with `.haloText(.title)`; it sets font, tracking and leading together.
/// Every label is sentence case. Nothing is uppercased, nothing is letter-spaced open.
enum HaloTextStyle {
    /// SF Pro Expanded Semibold 30. The single "voice" line on a screen: wordmark, onboarding scene line.
    case voice
    /// SF Pro Bold 34. Window-level headline (onboarding, report verdict).
    case hero
    /// SF Pro Bold 26. Screen title ("Scripts" on Home, settings pane title).
    case headline
    /// SF Pro Bold 20. Section titles, empty-state line.
    case title
    /// New York Bold 30. The script's title, on its own page.
    case pageTitle
    /// SF Pro Semibold 15. Group headings in settings/report.
    case heading
    /// SF Pro 13. Default interface text.
    case body
    /// SF Pro Semibold 13. Row titles, button labels.
    case bodyStrong
    /// SF Pro 11.5. Captions, metadata, help.
    case caption
    /// v1 "slate" (uppercase mono micro-label) is retired: now a sentence-case SF Pro Medium 11.5 caption.
    case slate
    /// SF Pro Semibold 15, tabular digits. A number that matters (run time, words, pace).
    case readout
    /// SF Pro Expanded Semibold 34, tabular digits. One big number (report, countdown).
    case bigNumber
    /// SF Pro 11.5, tabular digits. Small numbers inline with text.
    case numeric
    /// New York 19, 1.5 leading. The script.
    case manuscript
    /// New York Italic 19. [Directions] inside a script.
    case direction
    /// New York 13.5. First lines of a script on a page thumbnail.
    case excerpt

    var font: Font {
        switch self {
        case .voice: HaloType.expanded(30, .semibold)
        case .hero: HaloType.sf(34, .bold)
        case .headline: HaloType.sf(26, .bold)
        case .title: HaloType.sf(20, .bold)
        case .pageTitle: HaloType.serif(30, .bold)
        case .heading: HaloType.sf(15, .semibold)
        case .body: HaloType.sf(13)
        case .bodyStrong: HaloType.sf(13, .semibold)
        case .caption: HaloType.sf(11.5)
        case .slate: HaloType.sf(11.5, .medium)
        case .readout: HaloType.numeric(15, .semibold)
        case .bigNumber: HaloType.numeric(34, .semibold, width: .expanded)
        case .numeric: HaloType.numeric(11.5)
        case .manuscript: HaloType.serif(19)
        case .direction: HaloType.serif(19, italic: true)
        case .excerpt: HaloType.serif(13.5)
        }
    }

    /// Extra tracking on top of SF's built-in per-size tracking. Display sizes run tight.
    var tracking: CGFloat {
        switch self {
        case .voice: -0.6
        case .hero: -0.9
        case .headline: -0.6
        case .title: -0.3
        case .pageTitle: -0.5
        case .bigNumber: -0.8
        default: 0
        }
    }

    var lineSpacing: CGFloat {
        switch self {
        case .manuscript, .direction: 9.5   // ≈ 1.5 line height
        case .excerpt: 3
        case .hero, .headline, .voice: -2
        case .body, .bodyStrong, .caption: 2
        default: 0
        }
    }
}

extension View {
    /// Applies a Halo text style (font + tracking + leading + tabular digits). Never changes case.
    func haloText(_ style: HaloTextStyle) -> some View {
        self.font(style.font)
            .tracking(style.tracking)
            .lineSpacing(style.lineSpacing)
            .monospacedDigit()
    }
}
