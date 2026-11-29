import AppKit
import CoreText
import SwiftUI

// Typography v3: system faces only (SF Pro Text/Display/Rounded; New York only as an optional editor face).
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

// MARK: - v3 type roles

/// DESIGN-v3 type roles. All system faces; the scale has big jumps (96 / 22 / 15 / 13) and nothing between.
///
///   HaloFont.prompter(26)   SF Pro Display Medium, tracking −0.4, line height 1.18. The script in the notch.
///   HaloFont.title          SF Pro Display Semibold 22, tracking −0.3. Window / script title.
///   HaloFont.rowTitle       SF Pro Semibold 15. List row title.
///   HaloFont.body           SF Pro Text 13. Body / UI.
///   HaloFont.secondary      SF Pro Text 12 (colour it `ink2`).
///   HaloFont.editor         SF Pro Text 17, line height 1.5. The writing surface.
///   HaloFont.hero(96)       SF Pro Rounded Semibold, tabular digits. One per screen at most.
///   HaloFont.duration       SF Pro Text 13, tabular digits (colour it `ink2`).
enum HaloFont {
    static let titleTracking: CGFloat = -0.3
    static let prompterTracking: CGFloat = -0.4
    static let prompterLineHeight: CGFloat = 1.18
    static let editorLineHeight: CGFloat = 1.5

    static func nsPrompter(_ size: CGFloat = 26) -> NSFont { NSFont.systemFont(ofSize: size, weight: .medium) }
    static func prompter(_ size: CGFloat = 26) -> Font { Font(nsPrompter(size)) }
    /// Extra space between lines so a line of `size` pt text is `prompterLineHeight × size` tall.
    static func prompterLineSpacing(_ size: CGFloat = 26) -> CGFloat {
        let f = nsPrompter(size)
        return max(0, size * prompterLineHeight - (f.ascender - f.descender + f.leading))
    }

    static let nsTitle = NSFont.systemFont(ofSize: 22, weight: .semibold)
    static let title = Font(nsTitle)
    static let rowTitle = Font(NSFont.systemFont(ofSize: 15, weight: .semibold))
    static let body = Font(NSFont.systemFont(ofSize: 13))
    static let bodyStrong = Font(NSFont.systemFont(ofSize: 13, weight: .semibold))
    static let secondary = Font(NSFont.systemFont(ofSize: 12))
    static let nsEditor = NSFont.systemFont(ofSize: 17)
    static let editor = Font(nsEditor)
    static let duration = Font(HaloType.nsNumeric(13))

    static func hero(_ size: CGFloat = 96) -> Font {
        Font(HaloType.nsDesign(.rounded, size, .semibold)).monospacedDigit()
    }
}

/// The type scale for older call sites. Apply with `.haloText(.title)`; it sets font, tracking and leading.
/// v3 folds the v2 styles onto the four v3 sizes (22 / 15 / 13 / 12) plus the editor's 17 and the hero number.
/// Every label is sentence case. Nothing is uppercased, nothing is letter-spaced open.
enum HaloTextStyle {
    /// v3: the title role (SF Pro Display Semibold 22).
    case voice
    /// v3: the title role (SF Pro Display Semibold 22).
    case hero
    /// v3: the title role (SF Pro Display Semibold 22).
    case headline
    /// v3: row title (SF Pro Semibold 15). Section titles, empty-state line.
    case title
    /// v3: the script's title (SF Pro Display Semibold 22).
    case pageTitle
    /// SF Pro Semibold 15.
    case heading
    /// SF Pro 13. Default interface text.
    case body
    /// SF Pro Semibold 13. Row titles, button labels.
    case bodyStrong
    /// SF Pro 12. Captions, metadata, help.
    case caption
    /// v1 "slate" is retired: a plain sentence-case SF Pro 12 caption.
    case slate
    /// SF Pro Semibold 15, tabular digits.
    case readout
    /// SF Pro Rounded Semibold 64, tabular digits. One big number.
    case bigNumber
    /// SF Pro 12, tabular digits.
    case numeric
    /// SF Pro Text 17, 1.5 line height. The script.
    case manuscript
    /// Same face as the script (colour it `ink3`). Never italic serif.
    case direction
    /// SF Pro 13. First lines of a script.
    case excerpt

    var font: Font {
        switch self {
        case .voice, .hero, .headline, .pageTitle: HaloFont.title
        case .title, .heading: HaloFont.rowTitle
        case .body, .excerpt: HaloFont.body
        case .bodyStrong: HaloFont.bodyStrong
        case .caption, .slate: HaloFont.secondary
        case .readout: HaloType.numeric(15, .semibold)
        case .bigNumber: HaloFont.hero(64)
        case .numeric: HaloType.numeric(12)
        case .manuscript, .direction: HaloFont.editor
        }
    }

    var tracking: CGFloat {
        switch self {
        case .voice, .hero, .headline, .pageTitle: HaloFont.titleTracking
        case .bigNumber: -1.2
        default: 0
        }
    }

    var lineSpacing: CGFloat {
        switch self {
        case .manuscript, .direction: 5   // 17 pt at 1.5
        case .body, .bodyStrong, .caption, .excerpt: 2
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
