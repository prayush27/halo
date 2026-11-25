import AppKit
import CoreText
import SwiftUI

// MARK: - Bundled fonts

/// Registers Halo's bundled, open-licence (SIL OFL 1.1) fonts for this process.
///
/// The fonts live in `Resources/Fonts`, which SwiftPM copies into the `Halo_Halo.bundle` resource bundle.
/// `scripts/bundle.sh` copies that bundle to `Halo.app/Contents/Resources/`. We locate it ourselves rather
/// than through `Bundle.module`, whose generated accessor looks next to the .app (not inside it) and
/// traps when the bundle is missing.
@MainActor
enum HaloFonts {
    private(set) static var registered: [String] = []
    private(set) static var sourceDirectory: URL?
    private static var didRegister = false

    static let resourceBundleName = "Halo_Halo.bundle"

    /// Where the SwiftPM resource bundle can be: inside the .app, next to the .app, or next to the binary
    /// (`swift run` / `.build/debug`).
    static var fontDirectoryCandidates: [URL] {
        var bases: [URL] = []
        if let r = Bundle.main.resourceURL { bases.append(r) }
        bases.append(Bundle.main.bundleURL)
        if let exe = Bundle.main.executableURL { bases.append(exe.deletingLastPathComponent()) }
        return bases.map { $0.appendingPathComponent(resourceBundleName).appendingPathComponent("Fonts") }
    }

    /// Idempotent. Call once at launch, before any window is built.
    static func register() {
        guard !didRegister else { return }
        didRegister = true
        let fm = FileManager.default
        guard let dir = fontDirectoryCandidates.first(where: { fm.fileExists(atPath: $0.path) }),
              let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            NSLog("[Halo] Bundled fonts not found; falling back to system fonts.")
            return
        }
        sourceDirectory = dir
        for url in files where ["ttf", "otf"].contains(url.pathExtension.lowercased()) {
            var error: Unmanaged<CFError>?
            if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                registered.append(url.lastPathComponent)
            } else if let e = error?.takeRetainedValue(),
                      CFErrorGetCode(e) == CTFontManagerError.alreadyRegistered.rawValue {
                registered.append(url.lastPathComponent)
            } else {
                NSLog("[Halo] Could not register font %@", url.lastPathComponent)
            }
        }
    }

    /// True when every family Halo designs with resolved to the real font (not a fallback).
    static var allFamiliesAvailable: Bool {
        HaloFace.allCases.allSatisfy { NSFont(name: $0.postScriptName, size: 12) != nil }
    }

    /// One line per face, for verification logs.
    static func report() -> String {
        var lines = ["fonts from: \(sourceDirectory?.path ?? "NOT FOUND")"]
        for face in HaloFace.allCases {
            let f = NSFont(name: face.postScriptName, size: 12)
            lines.append("  \(face.postScriptName): \(f.map { "OK (\($0.familyName ?? "?"))" } ?? "MISSING")")
        }
        return lines.joined(separator: "\n")
    }
}

/// The four families (and their files). All SIL Open Font License 1.1, licences in Resources/Fonts/licenses.
enum HaloFace: CaseIterable {
    /// Instrument Serif: display voice. Titles, onboarding lines, empty states, report headline. ≥ 20 pt only.
    case display, displayItalic
    /// Instrument Sans (variable wght 400–700, wdth 75–100): all interface text.
    case ui
    /// Newsreader (variable wght 200–800, opsz 6–72): the manuscript you write and read.
    case manuscript, manuscriptItalic
    /// IBM Plex Mono: slate labels, numerals, timecode, keycaps.
    case mono, monoMedium, monoSemibold

    var postScriptName: String {
        switch self {
        case .display: "InstrumentSerif-Regular"
        case .displayItalic: "InstrumentSerif-Italic"
        case .ui: "InstrumentSans-Regular"
        case .manuscript: "Newsreader16pt-Regular"
        case .manuscriptItalic: "Newsreader16pt-Italic"
        case .mono: "IBMPlexMono-Regular"
        case .monoMedium: "IBMPlexMono-Medium"
        case .monoSemibold: "IBMPlexMono-SemiBold"
        }
    }
}

// MARK: - Type helpers

/// Font builders. Every builder falls back to a matching system font if the bundled face is missing,
/// so nothing ever renders as Helvetica-by-accident.
enum HaloType {
    enum Weight: CGFloat {
        case regular = 400, medium = 500, semibold = 600, bold = 700
        var system: NSFont.Weight {
            switch self { case .regular: .regular; case .medium: .medium; case .semibold: .semibold; case .bold: .bold }
        }
    }

    private static let wght = 0x77676874 as NSNumber // 'wght'
    private static let wdth = 0x77647468 as NSNumber // 'wdth'
    private static let opsz = 0x6F70737A as NSNumber // 'opsz'

    private static func variable(_ ps: String, size: CGFloat, axes: [NSNumber: CGFloat]) -> NSFont? {
        guard NSFont(name: ps, size: size) != nil else { return nil }
        let d = NSFontDescriptor(fontAttributes: [.name: ps, .variation: axes.mapValues { $0 as NSNumber }])
        return NSFont(descriptor: d, size: size)
    }

    // AppKit fonts (for NSTextView-based editors, menus, attributed strings).

    /// Instrument Serif. Use at 20 pt and up.
    static func nsDisplay(_ size: CGFloat, italic: Bool = false) -> NSFont {
        NSFont(name: (italic ? HaloFace.displayItalic : .display).postScriptName, size: size)
            ?? NSFont(descriptor: NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif)!, size: size)!
    }

    /// Instrument Sans. `width` 75 (condensed) … 100 (normal).
    static func nsUI(_ size: CGFloat, _ weight: Weight = .regular, width: CGFloat = 100) -> NSFont {
        variable(HaloFace.ui.postScriptName, size: size, axes: [wght: weight.rawValue, wdth: width])
            ?? NSFont.systemFont(ofSize: size, weight: weight.system)
    }

    /// Newsreader with optical size matched to the point size (clamped to the font's 6–72 range).
    static func nsManuscript(_ size: CGFloat, weight: CGFloat = 400, italic: Bool = false) -> NSFont {
        let face: HaloFace = italic ? .manuscriptItalic : .manuscript
        return variable(face.postScriptName, size: size, axes: [wght: weight, opsz: min(72, max(6, size))])
            ?? NSFont(descriptor: NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif)!, size: size)!
    }

    /// IBM Plex Mono.
    static func nsMono(_ size: CGFloat, _ weight: Weight = .regular) -> NSFont {
        let face: HaloFace = switch weight {
        case .regular: .mono
        case .medium: .monoMedium
        case .semibold, .bold: .monoSemibold
        }
        return NSFont(name: face.postScriptName, size: size)
            ?? NSFont.monospacedSystemFont(ofSize: size, weight: weight.system)
    }

    // SwiftUI fonts.

    static func display(_ size: CGFloat, italic: Bool = false) -> Font { Font(nsDisplay(size, italic: italic)) }
    static func ui(_ size: CGFloat, _ weight: Weight = .regular, width: CGFloat = 100) -> Font {
        Font(nsUI(size, weight, width: width))
    }
    static func manuscript(_ size: CGFloat, weight: CGFloat = 400, italic: Bool = false) -> Font {
        Font(nsManuscript(size, weight: weight, italic: italic))
    }
    static func mono(_ size: CGFloat, _ weight: Weight = .regular) -> Font { Font(nsMono(size, weight)) }
}

/// The type scale. Apply with `.haloText(.title)`; it sets font, tracking and line spacing together.
enum HaloTextStyle {
    /// Onboarding hero lines. Instrument Serif 46.
    case hero
    /// Window-level headline: report title, onboarding scene title. Instrument Serif 32.
    case headline
    /// Script title in the editor, empty-state line. Instrument Serif 28.
    case title
    /// Section title in settings/report. Instrument Sans SemiBold 15.
    case heading
    /// Default interface text. Instrument Sans 13.
    case body
    /// Emphasised interface text (row titles, button labels). Instrument Sans Medium 13.
    case bodyStrong
    /// Captions, footers, help. Instrument Sans 11.5.
    case caption
    /// Silkscreen label: IBM Plex Mono Medium 10, UPPERCASE, tracked. Use `.textCase(.uppercase)` is applied.
    case slate
    /// Numerals and readouts: IBM Plex Mono Medium 15.
    case readout
    /// Small numerals inline with text: IBM Plex Mono 11.5.
    case numeric
    /// The manuscript: Newsreader 17 with generous leading.
    case manuscript
    /// Stage directions / [notes] and empty-state asides: Newsreader Italic 17.
    case direction

    var font: Font {
        switch self {
        case .hero: HaloType.display(46)
        case .headline: HaloType.display(32)
        case .title: HaloType.display(28)
        case .heading: HaloType.ui(15, .semibold)
        case .body: HaloType.ui(13)
        case .bodyStrong: HaloType.ui(13, .medium)
        case .caption: HaloType.ui(11.5)
        case .slate: HaloType.mono(10, .medium)
        case .readout: HaloType.mono(15, .medium)
        case .numeric: HaloType.mono(11.5)
        case .manuscript: HaloType.manuscript(17)
        case .direction: HaloType.manuscript(17, italic: true)
        }
    }

    var tracking: CGFloat {
        switch self {
        case .hero: -0.6
        case .headline: -0.3
        case .title: -0.2
        case .slate: 1.1
        case .heading: -0.1
        default: 0
        }
    }

    var lineSpacing: CGFloat {
        switch self {
        case .manuscript, .direction: 17 * 0.5   // ≈ 1.5 line height
        case .hero: -4
        case .headline: -2
        case .body, .bodyStrong, .caption: 2
        default: 0
        }
    }
}

extension View {
    /// Applies a Halo text style (font + tracking + leading, and uppercase for `.slate`).
    func haloText(_ style: HaloTextStyle) -> some View {
        self.font(style.font)
            .tracking(style.tracking)
            .lineSpacing(style.lineSpacing)
            .textCase(style == .slate ? .uppercase : nil)
            .monospacedDigit()
    }
}
