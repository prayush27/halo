import Foundation
import CoreGraphics

enum FollowMode: String, Codable, CaseIterable, Identifiable {
    /// Word-by-word voice follow (script mode) / semantic check-off (points mode).
    case voice
    /// Constant speed; pauses when you stop talking.
    case autoScroll
    /// Arrow keys / trackpad only.
    case manual
    var id: String { rawValue }
    var label: String {
        switch self {
        case .voice: "Follow my voice"
        case .autoScroll: "Steady scroll"
        case .manual: "Manual"
        }
    }
}

/// Typeface family for the prompter text.
enum PrompterFontStyle: String, Codable, CaseIterable, Identifiable {
    /// SF Pro Display, medium weight: the default.
    case standard
    /// SF Pro Rounded: friendlier, slightly heavier.
    case rounded
    /// New York: bookish, good for long-form reading.
    case serif
    /// Verdana with generous tracking: wide, open letterforms that help dyslexic readers.
    case legible
    var id: String { rawValue }
    var label: String {
        switch self {
        case .standard: "Standard"
        case .rounded: "Rounded"
        case .serif: "Serif"
        case .legible: "Legible"
        }
    }
}

/// Per-display placement of the prompter (for external webcams / Continuity Camera / no-notch screens).
struct Placement: Codable, Equatable {
    /// Horizontal center offset in points from the screen's horizontal center (or notch center).
    var dx: CGFloat = 0
    /// Vertical offset in points down from the top of the screen.
    var dy: CGFloat = 0
}

struct HaloSettings: Codable, Equatable {
    var followMode: FollowMode = .voice
    // Compact by default (v0.3): a short, narrow column keeps your eyes within ~2–3° of the lens, which is
    // where eye contact still reads on camera. Wider/taller is a choice, not the default.
    var fontSize: CGFloat = 20
    var width: CGFloat = 340
    var visibleLines: Int = 2
    var backgroundOpacity: Double = 1.0
    var mirror = false
    /// Legacy flag, kept in sync with `fontStyle == .legible`.
    var useDyslexiaFriendlyFont = false
    var hideFromScreenShare = true
    var showTimer = true
    var autoScrollWPM: Double = 140
    /// BCP-47 locale for recognition, nil = system.
    var localeIdentifier: String? = nil
    /// CGDirectDisplayID of the display to show the prompter on; nil = built-in (notch) display, else main.
    var displayID: UInt32? = nil
    /// Placement per display, keyed by display UUID string.
    var placements: [String: Placement] = [:]
    /// Pause tracking after this many seconds of silence (auto-scroll mode).
    var silenceHold: Double = 0.6
    /// Prompter typeface.
    var fontStyle: PrompterFontStyle = .standard
    /// Show live words-per-minute pace hint in the prompter.
    var showPace = true
    /// Show the rehearsal report window when a session ends.
    var showRehearsalReport = true
    /// Play the launch animation (the ring around the camera blooming into the window) on a cold launch.
    var playOpeningAnimation = true
    /// Which generation of prompter defaults this file was written with (1 = 520 pt / 22 pt / 3 lines).
    var layoutVersion = HaloSettings.currentLayoutVersion
    static let currentLayoutVersion = 2

    static let `default` = HaloSettings()
}

// Tolerant decoding: a key missing from settings.json (for example, a field added in a newer build) keeps
// its default instead of failing the whole decode and resetting every setting.
// NOTE for anyone adding a field above: add one matching `pick` line here.
extension HaloSettings {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var s = HaloSettings()
        func pick<T: Decodable>(_ key: CodingKeys, _ path: WritableKeyPath<HaloSettings, T>) {
            if let v = try? c.decodeIfPresent(T.self, forKey: key) { s[keyPath: path] = v }
        }
        pick(.followMode, \.followMode)
        pick(.fontSize, \.fontSize)
        pick(.width, \.width)
        pick(.visibleLines, \.visibleLines)
        pick(.backgroundOpacity, \.backgroundOpacity)
        pick(.mirror, \.mirror)
        pick(.useDyslexiaFriendlyFont, \.useDyslexiaFriendlyFont)
        pick(.hideFromScreenShare, \.hideFromScreenShare)
        pick(.showTimer, \.showTimer)
        pick(.autoScrollWPM, \.autoScrollWPM)
        if let v = try? c.decodeIfPresent(String.self, forKey: .localeIdentifier) { s.localeIdentifier = v }
        if let v = try? c.decodeIfPresent(UInt32.self, forKey: .displayID) { s.displayID = v }
        pick(.placements, \.placements)
        pick(.silenceHold, \.silenceHold)
        pick(.fontStyle, \.fontStyle)
        pick(.showPace, \.showPace)
        pick(.showRehearsalReport, \.showRehearsalReport)
        pick(.playOpeningAnimation, \.playOpeningAnimation)
        // Files from before the compact prompter: if the size was never changed from the old defaults, move it
        // to the new ones. Anything the user set by hand stays.
        let version = (try? c.decodeIfPresent(Int.self, forKey: .layoutVersion)) ?? 1
        if version < 2, s.width == 520, s.fontSize == 22, s.visibleLines == 3 {
            s.width = 340; s.fontSize = 20; s.visibleLines = 2
        }
        s.layoutVersion = Self.currentLayoutVersion
        if s.useDyslexiaFriendlyFont, (try? c.decodeIfPresent(PrompterFontStyle.self, forKey: .fontStyle)) == nil {
            s.fontStyle = .legible
        }
        self = s
    }
}
