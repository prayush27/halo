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

/// Per-display placement of the prompter (for external webcams / Continuity Camera / no-notch screens).
struct Placement: Codable, Equatable {
    /// Horizontal center offset in points from the screen's horizontal center (or notch center).
    var dx: CGFloat = 0
    /// Vertical offset in points down from the top of the screen.
    var dy: CGFloat = 0
}

struct HaloSettings: Codable, Equatable {
    var followMode: FollowMode = .voice
    var fontSize: CGFloat = 22
    var width: CGFloat = 520
    var visibleLines: Int = 3
    var backgroundOpacity: Double = 1.0
    var mirror = false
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

    static let `default` = HaloSettings()
}
