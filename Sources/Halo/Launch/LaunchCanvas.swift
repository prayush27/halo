import AppKit
import SwiftUI

/// Real geometry of the launch, in the launch window's view coordinates (top-left origin, points).
struct LaunchGeometry {
    /// The screen.
    var size: CGSize
    /// The hardware notch, if the display has one. Its pixels don't exist, so the light is drawn *around* it.
    var notch: CGRect?
    /// Menu bar height (the "notch" on a display without one is a pill this tall).
    var menuBar: CGFloat
    /// The Home window's frame.
    var window: CGRect
    var windowRadius: CGFloat = 16
    /// Traffic-light buttons, relative to the window's top-left.
    var buttons: [CGRect] = []

    /// Where the camera is (centre of the notch, or top-centre of a notch-less display).
    var cameraX: CGFloat { notch?.midX ?? size.width / 2 }
    /// The black shape we start from: the notch itself, or a pill the height of the menu bar.
    var start: CGRect {
        notch ?? CGRect(x: size.width / 2 - 98, y: 0, width: 196, height: menuBar)
    }
}

/// Curves for the launch (DESIGN-v2 §7.1). Phases come from `LaunchTimeline`; only the hand-off is added.
enum LaunchCurves {
    typealias L = LaunchTimeline
    static let handoff: Double = 1.42      // the real window is ordered in behind the launch layer
    static let fadeOut: (Double, Double) = (1.58, 1.75)
    static func ring(_ t: Double) -> Double { L.ring(t) }
    static func grow(_ t: Double) -> Double { L.notch(t) }
    static func bloom(_ t: Double) -> Double { L.bloom(t) }
    static func paper(_ t: Double) -> Double { L.paper(t) }
    static func content(_ t: Double) -> Double { L.content(t) }
    /// The launch layer's own opacity: it dissolves into the real window at the end.
    static func layer(_ t: Double) -> Double { 1 - L.easeInOut(L.phase(t, fadeOut.0, fadeOut.1 - fadeOut.0)) }
    /// A short swell of light when the ring closes.
    static func flare(_ t: Double) -> Double {
        let x = (t - 0.46) / 0.22
        return x < -0.35 || x > 1 ? 0 : (x < 0 ? (x + 0.35) / 0.35 : pow(1 - x, 2))
    }
}

/// One frame of the launch at time `t`. No wallpaper, no menu bar: it draws over the real desktop.
struct LaunchCanvas<Content: View>: View {
    var t: Double
    var geo: LaunchGeometry
    /// The first words of the last script ("Good morning, everyone."); the first word is lit.
    var words: String
    /// Home, drawn inside the window shape as the light reaches it.
    @ViewBuilder var home: Content

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let C = LaunchCurves.self, L = LaunchTimeline.self
        let ring = C.ring(t), grow = C.grow(t), bloom = C.bloom(t), paper = C.paper(t), content = C.content(t)
        let flare = C.flare(t)
        let S = geo.start, W = geo.window
        let hasNotch = geo.notch != nil
        let cx = geo.cameraX

        // Without a notch the pill grows out of nothing first (while the ring draws in it).
        let appear = hasNotch ? 1 : L.easeOut(L.phase(t, 0.0, 0.22))
        let startW = S.width * CGFloat(appear)

        // The prompter: the notch, grown.
        let pW: CGFloat = max(480, S.width + 260), pH: CGFloat = S.height + 84
        let g = CGFloat(grow)
        let prompter = CGRect(x: cx - (startW + (pW - startW) * g) / 2, y: 0,
                              width: startW + (pW - startW) * g, height: S.height + (pH - S.height) * g)

        // Bloom: prompter → window.
        let b = CGFloat(bloom)
        let r = CGRect(x: prompter.minX + (W.minX - prompter.minX) * b, y: prompter.minY + (W.minY - prompter.minY) * b,
                       width: prompter.width + (W.width - prompter.width) * b,
                       height: prompter.height + (W.height - prompter.height) * b)
        // Shoulders melt away as it leaves the top edge, then the top corners round to the window's.
        let shoulderK = L.clamp(1 - Double(b) / 0.14)
        let shoulder = (hasNotch ? 8 : 9) * CGFloat(shoulderK)
        let bottomR = (hasNotch ? 9 : 10) + 13 * g + (geo.windowRadius - 22) * b
        let topR = geo.windowRadius * CGFloat(L.clamp((Double(b) - 0.12) / 0.25))

        // The ring: at the camera (no notch) or just under the notch (its pixels don't exist), then down to
        // the window's own notch.
        let ring0 = CGPoint(x: cx, y: hasNotch ? S.maxY + 17 : S.midY)
        let ring1 = CGPoint(x: W.midX, y: W.minY + 13)
        let ringPos = CGPoint(x: ring0.x + (ring1.x - ring0.x) * b, y: ring0.y + (ring1.y - ring0.y) * b)
        let ringSize = (hasNotch ? 18 : max(12, min(20, S.height - 8))) - (hasNotch ? 7 : (max(12, min(20, S.height - 8)) - 11)) * b
        // On a notched display the ring is born below the notch as it grows (it can't be drawn inside it).
        let ringAlpha = hasNotch ? L.clamp((Double(g) - 0.05) / 0.35) : 1
        let ringProgress = hasNotch ? L.easeInOut(L.phase(t, 0.40, 0.30)) : ring
        let cool = L.clamp((paper - 0.55) / 0.45)        // gold hands off to the idle (white) ring

        let shape = NotchShape(shoulder: shoulder, bottomRadius: bottomR, topRadius: topR)

        ZStack(alignment: .topLeading) {
            // Warm light spilling from the camera while the ring draws.
            RadialGradient(colors: [HaloColor.haloGlow.opacity((0.42 * ring + 0.25 * flare) * (1 - Double(b))), .clear],
                           center: .center, startRadius: 0, endRadius: 170)
                .frame(width: 680, height: 420)
                .position(x: cx, y: S.maxY + 4)
                .blendMode(.plusLighter)

            // The black shape: notch → prompter → window.
            shape
                .fill(Color.black)
                .overlay {
                    // Light spreads from the ring: gold leading edge, paper behind it.
                    if paper > 0 {
                        let reach = 1.2 * hypot(r.width / 2, r.height) * CGFloat(paper)
                        let c = UnitPoint(x: (ring1.x - r.minX) / max(1, r.width), y: 13 / max(1, r.height))
                        RadialGradient(stops: [.init(color: HaloColor.canvas, location: 0),
                                               .init(color: HaloColor.canvas, location: 0.74),
                                               .init(color: HaloColor.haloGlow, location: 0.86),
                                               .init(color: HaloColor.haloGlow.opacity(0.35), location: 0.93),
                                               .init(color: .clear, location: 1)],
                                       center: c, startRadius: 0, endRadius: max(1, reach))
                    }
                }
                .overlay(alignment: .top) {
                    // Home itself, rising into the light.
                    home
                        .frame(width: W.width, height: W.height)
                        .opacity(content)
                        .offset(y: 10 * (1 - content))
                        .frame(width: r.width, height: r.height, alignment: .top)
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .top) {
                    // The window's notch stays black while the light goes round it (the ring's new home).
                    if b > 0.3 {
                        NotchShape(shoulder: 7, bottomRadius: 26 * 0.42).fill(Color.black)
                            .frame(width: 132, height: 26)
                            .offset(x: ring1.x - r.midX)
                            .opacity(1 - content)
                    }
                }
                .clipShape(shape)
                // A rim of halo light rides the edge while the shape is black.
                .overlay(shape.stroke(HaloColor.haloGlow.opacity((0.75 * Double(b > 0 ? 1 : 0) * L.clamp(Double(b) * 4)) * (1 - paper)), lineWidth: 1.5))
                .shadow(color: HaloColor.haloGlow.opacity(0.45 * L.clamp(Double(b) * 3) * (1 - paper)), radius: 34)
                .shadow(color: .black.opacity((scheme == .dark ? 0.55 : 0.30) * paper), radius: 38, y: 18)
                .frame(width: r.width + 2 * shoulder, height: r.height)
                .position(x: r.midX, y: r.midY)

            // A notched display: the light traces the notch's own edge (the ring around the camera).
            if hasNotch {
                // Drawn from the bottom-centre (under the camera) outward both ways, so it closes at the top.
                let outline = NotchShape(shoulder: 8, bottomRadius: 9 + 13 * g)
                outline
                    .trim(from: outlineMid(prompter) * (1 - ring),
                          to: outlineMid(prompter) + (outlineOpen(prompter) - outlineMid(prompter)) * ring + 0.0001)
                    .stroke(HaloRing.gold, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .frame(width: prompter.width + 16 + 3, height: prompter.height + 1.5)
                    .position(x: cx, y: (prompter.height + 1.5) / 2)
                    .shadow(color: HaloColor.haloGlow.opacity(0.9), radius: 3)
                    .shadow(color: HaloColor.haloGlow.opacity(0.55 + 0.4 * flare), radius: 12)
                    .opacity(1 - L.clamp(Double(g) * 1.6))
                    .blendMode(.plusLighter)
                    .accessibilityHidden(true)
            }

            // The first words, in the grown notch.
            let wordsAlpha = L.clamp((Double(g) - 0.5) / 0.4) * (1 - L.clamp(Double(b) * 2.4))
            Text(promptLine).font(HaloType.sf(19, .semibold))
                .lineLimit(1)
                .fixedSize()
                .position(x: r.midX, y: r.minY + S.height + 52 + (r.height - prompter.height) * 0.4)
                .opacity(wordsAlpha)
                .blur(radius: 6 * (1 - L.clamp((Double(g) - 0.5) / 0.4)))

            // Traffic lights arrive with the window.
            ForEach(Array(geo.buttons.enumerated()), id: \.offset) { i, rect in
                Circle().fill([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18),
                               Color(red: 0.16, green: 0.79, blue: 0.25)][i % 3])
                    .frame(width: min(rect.width, rect.height), height: min(rect.width, rect.height))
                    .position(x: W.minX + rect.midX, y: W.minY + rect.midY)
                    .opacity(content)
            }

            // The ring.
            ZStack {
                HaloRing(lit: true, size: ringSize, lineWidth: 2.2 - 0.4 * b, progress: ringProgress,
                         lens: !hasNotch && b < 0.3, glow: (1 - 0.5 * Double(b)) * (1 + flare))
                    .opacity(1 - cool)
                HaloRing(lit: false, size: ringSize, lineWidth: 2.2 - 0.4 * b, idle: .white.opacity(0.75))
                    .opacity(cool)
            }
            .position(ringPos)
            .opacity(ringAlpha * (1 - L.clamp((content - 0.6) / 0.4)))
        }
        .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        .opacity(C.layer(t))
    }

    // NotchShape is a closed path whose closing segment runs along the top edge (offscreen, under the
    // bezel). These give the trim fractions of the bottom-centre and of the end of the visible outline.
    private func outlineLengths(_ p: CGRect) -> (open: Double, total: Double) {
        let s = 8.0, h = Double(p.height + 1.5), w = Double(p.width + 16 + 3)
        let br = min(9 + 13 * LaunchCurves.grow(t), (w - 2 * s) / 2)
        let open = 2 * (s * 1.25) + 2 * max(0, h - s - br) + 2 * (br * .pi / 2) + max(0, w - 2 * s - 2 * br)
        return (open, open + w)
    }
    private func outlineMid(_ p: CGRect) -> Double { let l = outlineLengths(p); return l.open / 2 / l.total }
    private func outlineOpen(_ p: CGRect) -> Double { let l = outlineLengths(p); return l.open / l.total }

    private var promptLine: AttributedString {
        var a = AttributedString(words)
        a.foregroundColor = .white.opacity(0.92)
        if let first = words.split(separator: " ").first, let r = a.range(of: String(first)) {
            a[r].foregroundColor = Color(red: 1, green: 0.80, blue: 0.42)
        }
        return a
    }
}
