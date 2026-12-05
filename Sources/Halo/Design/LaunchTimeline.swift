import SwiftUI

// Shared by the launch animation (Launch/) and its renders.

/// The opening animation (DESIGN-v4 "Launch"), as pure functions of `t` (seconds), so the live animation and
/// the `--snapshot-launch` renders are the same frames.
///
/// Full (first launch, and after an update), 1.6 s:
///   0.00        the window is `void`; the lens is there, asleep
///   0.05–0.35   the lens wakes: specular up, the stage light blooms down from it (ease-out)
///   0.20–1.05   "Halo" assembles in the light, glyph by glyph (70 ms stagger): blur 8→0, opacity, rise 10 pt
///               on a snappy spring, weight settling Light→Semibold
///   1.00–1.20   one specular sweep crosses the word
///   1.15–1.60   hand-off: the word rises back toward the lens and goes; the window's content rises in,
///               blur-to-sharp, as the void lifts
/// Short (every other cold launch), 0.6 s: the lens wakes, no title, the content rises in.
/// Reduce Motion: a 0.25 s crossfade.
enum LaunchTimeline {
    enum Mode: String { case full, short, reduced }

    static func total(_ mode: Mode) -> Double {
        switch mode {
        case .full: 1.6
        case .short: 0.6
        case .reduced: 0.25
        }
    }

    /// The frames the review renders cover (`--snapshot-launch`).
    static let keyFrames: [Double] = [0, 0.15, 0.3, 0.45, 0.6, 0.75, 0.9, 1.05, 1.2, 1.4, 1.6]

    // MARK: Curves

    static func clamp(_ x: Double) -> Double { max(0, min(1, x)) }
    static func phase(_ t: Double, _ start: Double, _ dur: Double) -> Double { clamp((t - start) / dur) }
    static func easeOut(_ x: Double) -> Double { 1 - pow(1 - x, 3) }
    static func easeOutQuint(_ x: Double) -> Double { 1 - pow(1 - x, 5) }
    static func easeIn(_ x: Double) -> Double { x * x * x }
    static func easeInOut(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
    static func lerp(_ a: Double, _ b: Double, _ x: Double) -> Double { a + (b - a) * x }

    /// A real spring's step response at `seconds` after release (SwiftUI's response/damping parameters).
    static func spring(_ seconds: Double, response: Double = 0.42, damping: Double = 0.82) -> Double {
        guard seconds > 0 else { return 0 }
        let w = 2 * Double.pi / response
        let wd = w * sqrt(max(1e-6, 1 - damping * damping))
        return 1 - exp(-damping * w * seconds) * (cos(wd * seconds) + (damping * w / wd) * sin(wd * seconds))
    }

    // MARK: The lens and its light

    /// 0…1: how awake the lens is (the specular dot) and how far the stage light has bloomed.
    static func wake(_ t: Double, _ mode: Mode) -> Double {
        switch mode {
        case .full: easeOut(phase(t, 0.05, 0.30))
        case .short: easeOut(phase(t, 0.0, 0.28))
        case .reduced: 1
        }
    }

    /// The light lags the specular a little and swells to a touch over its resting level before it settles,
    /// the way a lamp warms (1 = Home's resting light).
    static func light(_ t: Double, _ mode: Mode) -> Double {
        switch mode {
        case .full:
            let up = easeOut(phase(t, 0.08, 0.34))
            let swell = 0.3 * sin(Double.pi * phase(t, 0.12, 0.9))
            return up * (1 + swell)
        case .short: return easeOut(phase(t, 0.02, 0.3))
        case .reduced: return 1
        }
    }

    // MARK: The title

    static let glyphStart = 0.20
    static let glyphStagger = 0.07

    struct Glyph {
        var opacity: Double
        var blur: Double
        var rise: Double
        /// CoreText `wght` (SF Pro: Light ≈ 290, Semibold = 590).
        var weight: Double
    }

    static let lightWeight = 290.0
    static let finalWeight = 590.0

    /// Glyph `i` of the title at `t`: it arrives from 10 pt below, blurred 8 pt and light, and settles sharp
    /// and Semibold on a snappy spring. The blur clears well before the motion ends so the word never reads as
    /// a smear; the weight settles last.
    static func glyph(_ i: Int, _ t: Double) -> Glyph {
        let s = t - glyphStart - Double(i) * glyphStagger
        guard s > 0 else { return Glyph(opacity: 0, blur: 8, rise: 10, weight: lightWeight) }
        let move = spring(s, response: 0.5, damping: 0.86)
        let sharpen = easeOut(clamp(s / 0.36))
        let appear = easeOut(clamp(s / 0.24))
        let settle = easeInOut(clamp((s - 0.04) / 0.5))
        return Glyph(opacity: appear, blur: 8 * (1 - sharpen), rise: 10 * (1 - move),
                     weight: lerp(lightWeight, finalWeight, settle))
    }

    /// 0…1 across the word, once (nil outside the sweep).
    static func sweep(_ t: Double) -> Double? {
        let x = phase(t, 1.00, 0.22)
        return x > 0 && x < 1 ? (1 - cos(Double.pi * x)) / 2 : nil
    }

    /// The word leaving: 0 at rest → 1 gone (rising back toward the lens, smaller, softer).
    static func titleOut(_ t: Double) -> Double { easeInOut(phase(t, 1.12, 0.26)) }

    // MARK: The hand-off

    /// Opacity of the launch's own `void` over the window's content (1 = covered).
    static func veil(_ t: Double, _ mode: Mode) -> Double {
        switch mode {
        case .full: 1 - easeInOut(phase(t, 1.18, 0.42))
        case .short: 1 - easeInOut(phase(t, 0.20, 0.40))
        case .reduced: 1 - easeInOut(phase(t, 0, 0.25))
        }
    }

    /// The content underneath: 0 = 6 pt low and blurred 6 pt → 1 = in place and sharp.
    static func reveal(_ t: Double, _ mode: Mode) -> Double {
        switch mode {
        case .full: easeOut(phase(t, 1.20, 0.40))
        case .short: easeOut(phase(t, 0.18, 0.42))
        case .reduced: 1
        }
    }

    /// The launch's lens (drawn over the window's own until the very end, then gone).
    static func lensOpacity(_ t: Double, _ mode: Mode) -> Double {
        let end = total(mode)
        return 1 - phase(t, end - 0.12, 0.12)
    }

    static let revealRise: CGFloat = 6
    static let revealBlur: CGFloat = 6
}
