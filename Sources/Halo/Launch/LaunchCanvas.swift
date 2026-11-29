import AppKit
import SwiftUI

/// Real geometry of the launch, in the launch window's view coordinates (top-left origin, points).
struct LaunchGeometry {
    /// The screen.
    var size: CGSize
    /// The hardware notch, if the display has one.
    var notch: CGRect?
    /// Menu bar height (on a display without a notch, the shape starts as a notch this tall).
    var menuBar: CGFloat
    /// The Home window's frame.
    var window: CGRect
    var windowRadius: CGFloat = 16
    /// Traffic-light buttons, relative to the window's top-left.
    var buttons: [CGRect] = []

    /// Where the camera is (centre of the notch, or top-centre of a notch-less display).
    var cameraX: CGFloat { notch?.midX ?? size.width / 2 }
    /// The black shape at rest: the notch itself, or a notch-sized shape the height of the menu bar.
    var start: CGRect {
        notch ?? CGRect(x: size.width / 2 - NotchMetrics.collapsed.width / 2, y: 0,
                        width: NotchMetrics.collapsed.width, height: menuBar)
    }
}

/// The opening (DESIGN-v3 "Launch animation"), 1.12 s in all:
///   0.00–0.44  the notch grows (notch spring)
///   0.14–0.44  one white word blooms in it
///   0.44–0.76  the word goes and the shape folds back into the notch
///   0.54–0.96  the window rises into place, its own notch under the real one
///   0.96–1.12  the real window is underneath; this layer dissolves
/// Pure functions of `t`, so the live animation (`TimelineView`) and the renders are the same frames.
enum LaunchCurves {
    typealias L = LaunchTimeline
    static let total: Double = 1.12
    static let handoff: Double = 0.96
    static let keyFrames: [Double] = [0.08, 0.2, 0.32, 0.44, 0.56, 0.66, 0.76, 0.88, 1.0]

    /// Shape: 0 = the notch, 1 = grown. Springs out, eases back in.
    static func shape(_ t: Double) -> Double {
        let out = L.spring(L.phase(t, 0.0, 0.46))
        let back = L.easeInOut(L.phase(t, 0.46, 0.30))
        return out * (1 - back)
    }
    /// The word's light: 0…1 in, held, then out as the shape folds.
    static func word(_ t: Double) -> Double {
        L.easeOut(L.phase(t, 0.14, 0.2)) * (1 - L.easeInOut(L.phase(t, 0.44, 0.14)))
    }
    /// Bloom radius around the word: a swell as it lights, settling to the steady 6 pt.
    static func bloom(_ t: Double) -> Double {
        let x = L.phase(t, 0.14, 0.36)
        return x <= 0 ? 0 : 6 + 12 * (x < 0.3 ? x / 0.3 : pow(1 - (x - 0.3) / 0.7, 2))
    }
    /// The window rising in.
    static func window(_ t: Double) -> Double { L.spring(L.phase(t, 0.54, 0.44)) }
    static func windowAlpha(_ t: Double) -> Double { L.easeOut(L.phase(t, 0.54, 0.2)) }
    /// The launch layer's own opacity: it dissolves into the real window at the end.
    static func layer(_ t: Double) -> Double { 1 - L.easeInOut(L.phase(t, handoff + 0.02, total - handoff - 0.02)) }
}

/// One frame of the launch at time `t`. No wallpaper, no menu bar: it draws over the real desktop.
struct LaunchCanvas<Content: View>: View {
    var t: Double
    var geo: LaunchGeometry
    /// The one word that blooms in the notch.
    var word = "Hello."
    /// Home, drawn inside the window as it rises.
    @ViewBuilder var home: Content

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let C = LaunchCurves.self
        let g = CGFloat(C.shape(t)), w = C.word(t), rise = CGFloat(C.window(t)), alpha = C.windowAlpha(t)
        let S = geo.start, W = geo.window
        let hasNotch = geo.notch != nil
        let cx = geo.cameraX

        // The grown notch: wide enough for the word with room either side, a band of black under the camera.
        let grown = CGSize(width: S.width + 110, height: S.height + 60)
        // Without a notch the shape comes out of the top edge first.
        let base = hasNotch ? S.size : CGSize(width: S.width * 0.6, height: 0)
        let size = CGSize(width: base.width + (grown.width - base.width) * g,
                          height: base.height + (grown.height - base.height) * g)
        let shape = NotchShape(shoulder: NotchMetrics.shoulder, bottomRadius: NotchMetrics.radius(for: max(size.height, 1)))

        ZStack(alignment: .topLeading) {
            // The window, rising into its frame.
            window
                .frame(width: W.width, height: W.height)
                .scaleEffect(0.97 + 0.03 * rise, anchor: .top)
                .offset(y: 22 * (1 - rise))
                .opacity(alpha)
                .position(x: W.midX, y: W.midY)

            // The notch, grown, with its word inside it.
            if size.height > 0.5 {
                ZStack(alignment: .top) {
                    shape.fill(HaloColor.glass)
                    Text(word)
                        .font(HaloFont.prompter(26))
                        .tracking(HaloFont.prompterTracking)
                        .foregroundStyle(HaloColor.wordNow)
                        .fixedSize()
                        .shadow(color: .white.opacity(0.5), radius: C.bloom(t) * 0.45)
                        .shadow(color: .white.opacity(0.28), radius: C.bloom(t))
                        .blur(radius: 3 * (1 - w))
                        .opacity(w)
                        .padding(.top, S.height + 8 - 6 * (1 - g))
                        .frame(width: grown.width + 2 * NotchMetrics.shoulder)
                        .accessibilityHidden(true)
                }
                .frame(width: size.width + 2 * NotchMetrics.shoulder, height: size.height, alignment: .top)
                .clipShape(shape)
                .shadow(color: .black.opacity(0.35 * Double(g)), radius: 18, y: 6)
                .position(x: cx, y: size.height / 2)
            }
        }
        .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        .opacity(C.layer(t))
    }

    /// Home in the window's shape, with the traffic lights the real window will have.
    private var window: some View {
        let shape = RoundedRectangle(cornerRadius: geo.windowRadius, style: .continuous)
        return ZStack(alignment: .topLeading) {
            HaloColor.window
            home.frame(width: geo.window.width, height: geo.window.height).allowsHitTesting(false)
            ForEach(Array(geo.buttons.enumerated()), id: \.offset) { i, rect in
                Circle().fill([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18),
                               Color(red: 0.16, green: 0.79, blue: 0.25)][i % 3])
                    .frame(width: min(rect.width, rect.height), height: min(rect.width, rect.height))
                    .position(x: rect.midX, y: rect.midY)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(scheme == .dark ? 0.12 : 0), lineWidth: 1))
        .overlay(shape.strokeBorder(Color.black.opacity(scheme == .dark ? 0 : 0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.22), radius: 30, y: 16)
    }
}
