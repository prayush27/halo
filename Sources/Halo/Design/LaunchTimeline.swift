import SwiftUI

// Shared by the launch animation (Launch/) and its renders. Moved out of the retired v2 mockups.

/// Key times (seconds) and curves for the opening animation (DESIGN-v2 §7.1). Pure functions of `t`, so the
/// real thing is a `TimelineView(.animation)` driving `LaunchFrame(t:)` and the renders are exact frames.
enum LaunchTimeline {
    static let total: Double = 1.75
    static let keyFrames: [Double] = [0.26, 0.46, 0.72, 0.94, 1.12, 1.75]

    static func clamp(_ x: Double) -> Double { max(0, min(1, x)) }
    static func phase(_ t: Double, _ start: Double, _ dur: Double) -> Double { clamp((t - start) / dur) }
    static func easeOut(_ x: Double) -> Double { 1 - pow(1 - x, 3) }
    static func easeInOut(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
    /// Under-damped spring step response normalised to settle at 1 (bounce ≈ 0.12).
    static func spring(_ x: Double) -> Double {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        let z = 0.66, w = 7.0
        let wd = w * sqrt(1 - z * z)
        return 1 - exp(-z * w * x) * (cos(wd * x) + (z * w / wd) * sin(wd * x))
    }

    // Phases.
    static func ring(_ t: Double) -> Double { easeInOut(phase(t, 0.06, 0.40)) }        // ring draws around the camera
    static func notch(_ t: Double) -> Double { spring(phase(t, 0.44, 0.42)) }          // notch grows into the prompter
    static func bloom(_ t: Double) -> Double { spring(phase(t, 0.80, 0.62)) }          // prompter blooms into the window
    static func paper(_ t: Double) -> Double { easeInOut(phase(t, 0.94, 0.34)) }       // light spreads from the ring
    static func content(_ t: Double) -> Double { easeOut(phase(t, 1.16, 0.45)) }       // home content settles in
}

/// A stand-in desktop wallpaper (deep blue dusk), for launch renders only.
struct Wallpaper: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.10, green: 0.16, blue: 0.32), Color(red: 0.20, green: 0.30, blue: 0.52),
                                    Color(red: 0.55, green: 0.48, blue: 0.62)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 0.36, green: 0.60, blue: 0.86).opacity(0.65), .clear], center: UnitPoint(x: 0.18, y: 0.85), startRadius: 0, endRadius: 620)
            RadialGradient(colors: [Color(red: 0.92, green: 0.62, blue: 0.64).opacity(0.55), .clear], center: UnitPoint(x: 0.86, y: 0.92), startRadius: 0, endRadius: 560)
        }
    }
}
