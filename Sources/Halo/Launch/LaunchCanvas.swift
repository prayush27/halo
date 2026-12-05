import AppKit
import SwiftUI

/// Where the launch draws, in window coordinates (top-left origin). The lens hangs from the top edge,
/// centred, like Home's; the title sits in its light.
enum LaunchLayout {
    /// The lens notch, centred at the top edge of the window.
    static let lensSize = NotchMetrics.collapsed
    /// The title's optical centre, as a fraction of the window height (in the brightest part of the light,
    /// a little above the middle).
    static let titleCenterY: CGFloat = 0.42
    static let title = "Halo"
    static let tracking: CGFloat = -2.5
    static let size: CGFloat = 88
}

/// The title face: SF Pro Display (the system face at 88 pt picks the Display optical size) at any weight on
/// the `wght` axis, so a glyph can settle from Light to Semibold. Semibold is exactly `wght` 590.
enum LaunchFont {
    // Drawn on the main thread only (SwiftUI rendering).
    nonisolated(unsafe) private static var cache: [Int: Font] = [:]

    static func title(weight: Double) -> Font {
        let key = Int(weight.rounded())
        if key >= Int(LaunchTimeline.finalWeight) { return LightType.launchTitle }
        if let f = cache[key] { return f }
        let base = NSFont.systemFont(ofSize: LaunchLayout.size, weight: .regular)
        let wght = NSNumber(value: 0x7767_6874) // 'wght'
        let desc = base.fontDescriptor.addingAttributes([.variation: [wght: NSNumber(value: Double(key))]])
        let font = Font(NSFont(descriptor: desc, size: LaunchLayout.size) ?? base)
        cache[key] = font
        return font
    }
}

/// One frame of the launch at `t`, drawn over the whole window: `void` and the light, the lens, the title.
/// Everything is a pure function of `t`, so the live overlay and the renders are the same frames.
struct LaunchStage: View {
    var t: Double
    var mode: LaunchTimeline.Mode

    var body: some View {
        let L = LaunchTimeline.self
        GeometryReader { geo in
            ZStack(alignment: .top) {
                // The launch's own void + light. It lifts off the window's content at the hand-off.
                ZStack {
                    VoidBackground()
                    LaunchLight(intensity: L.light(t, mode))
                }
                .opacity(L.veil(t, mode))

                if mode == .full {
                    LaunchTitle(t: t)
                        .position(x: geo.size.width / 2, y: geo.size.height * LaunchLayout.titleCenterY)
                }

                LensNotch(mode: .awake, wake: CGFloat(L.wake(t, mode)))
                    .opacity(L.lensOpacity(t, mode))
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// "Halo", assembling glyph by glyph (`GlyphAssembly`), with one specular sweep, then leaving toward the lens.
struct LaunchTitle: View {
    var t: Double

    /// Room around the text for the blur and the rise (the renderer draws into it, the falloff mask spans it).
    private static let pad: CGFloat = 28

    var body: some View {
        let L = LaunchTimeline.self
        let out = L.titleOut(t)
        ZStack {
            text
                .textRenderer(GlyphAssembly(t: t, characters: LaunchLayout.title.map(String.init)))
                .padding(Self.pad)
                // The light falls from above: the tops of the letters catch a little more of it, and the word sits
                // just under full white so the sweep has somewhere to go.
                .mask(LinearGradient(stops: [.init(color: .white.opacity(0.95), location: 0.32),
                                             .init(color: .white.opacity(0.78), location: 0.76)],
                                     startPoint: .top, endPoint: .bottom))
            if let s = L.sweep(t) {
                // The lens light passing over the word: brightens the letters, with a breath of bloom around them.
                let field = text.padding(Self.pad)
                field.hidden()
                    .overlay(SweepBand(progress: s, inset: Self.pad))
                    .mask(field)
                    .blendMode(.plusLighter)
                field.hidden()
                    .overlay(SweepBand(progress: s, inset: Self.pad))
                    .mask(field.blur(radius: 7))
                    .opacity(0.35)
                    .blendMode(.plusLighter)
            }
        }
        .compositingGroup()
        // Hand-off: back up toward the lens, smaller and softer, and gone.
        .scaleEffect(1 - 0.3 * out)
        .offset(y: -70 * out)
        .blur(radius: 5 * out)
        .opacity(1 - out)
    }

    private var text: some View {
        Text(LaunchLayout.title)
            .font(LightType.launchTitle)
            .tracking(LaunchLayout.tracking)
            .foregroundStyle(LightColor.ink)
            .fixedSize()
    }
}

/// The specular sweep: a soft diagonal band of white (35 % at its core) crossing once.
private struct SweepBand: View {
    var progress: Double
    /// The padding around the word: the band starts just touching its left edge and ends just past its right.
    var inset: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let band: CGFloat = 80
            let x = inset - band * 0.3 + (geo.size.width - 2 * inset + band * 0.6) * progress
            LinearGradient(stops: [.init(color: .white.opacity(0), location: 0),
                                   .init(color: .white.opacity(0.35), location: 0.5),
                                   .init(color: .white.opacity(0), location: 1)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: band, height: geo.size.height * 1.6)
                .rotationEffect(.degrees(14))
                .position(x: x, y: geo.size.height / 2)
                // It comes up and goes down as it crosses, so it never pops on or off.
                .opacity(0.4 + 0.6 * sin(Double.pi * progress))
        }
    }
}

/// Draws the title glyph by glyph (DESIGN-v4 Launch step 3). The layout is the final one (Semibold, tracking
/// −2.5), so nothing reflows; a glyph still settling its weight is drawn at its own weight, centred in its
/// final slot, and the real glyph takes over once it is Semibold.
struct GlyphAssembly: TextRenderer {
    var t: Double
    var characters: [String]

    var displayPadding: EdgeInsets { EdgeInsets(top: 24, leading: 24, bottom: 24, trailing: 24) }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        var i = 0
        for line in layout {
            for run in line {
                for slice in run {
                    defer { i += 1 }
                    let g = LaunchTimeline.glyph(i, t)
                    guard g.opacity > 0.001 else { continue }
                    var c = ctx
                    c.opacity = g.opacity
                    if g.blur > 0.05 { c.addFilter(.blur(radius: g.blur)) }
                    c.translateBy(x: 0, y: g.rise)
                    if g.weight >= LaunchTimeline.finalWeight - 0.5 || i >= characters.count {
                        c.draw(slice)
                    } else {
                        drawSettling(characters[i], weight: g.weight, in: slice.typographicBounds, ctx: &c)
                    }
                }
            }
        }
    }

    /// A glyph at an intermediate weight, centred where the Semibold glyph will be, on the same baseline.
    private func drawSettling(_ ch: String, weight: Double, in slot: Text.Layout.TypographicBounds, ctx: inout GraphicsContext) {
        let final = ctx.resolve(Text(ch).font(LaunchFont.title(weight: LaunchTimeline.finalWeight)).foregroundStyle(LightColor.ink))
        let now = ctx.resolve(Text(ch).font(LaunchFont.title(weight: weight)).foregroundStyle(LightColor.ink))
        let big = CGSize(width: 1000, height: 1000)
        let sf = final.measure(in: big), sn = now.measure(in: big)
        let x = slot.origin.x + (sf.width - sn.width) / 2
        let y = slot.origin.y - now.firstBaseline(in: big)
        ctx.draw(now, in: CGRect(x: x, y: y, width: sn.width, height: sn.height))
    }
}

/// The light the lens casts, as DESIGN-v4 `stage` describes it (white 7.5 % at the lens, falling to nothing by
/// ~520 pt, `.plusLighter`), drawn so it fades to zero inside its own shape: no edge anywhere. Mirrors
/// `StageLight`'s values so the hand-off onto Home's light is seamless.
struct LaunchLight: View {
    var intensity: Double
    var radius: CGFloat = 520

    var body: some View {
        let peak = 0.075 * intensity
        GeometryReader { geo in
            let cx = geo.size.width / 2
            ZStack {
                // The cone: an elliptical pool falling from the lens, reaching zero at its own boundary.
                Rectangle()
                    .fill(EllipticalGradient(stops: [.init(color: .white.opacity(peak), location: 0),
                                                     .init(color: .white.opacity(peak * 0.5), location: 0.18),
                                                     .init(color: .white.opacity(peak * 0.16), location: 0.34),
                                                     .init(color: .white.opacity(0), location: 0.5)],
                                             center: .center, startRadiusFraction: 0, endRadiusFraction: 1))
                    .frame(width: radius * 2.2, height: radius * 2.2)
                    .position(x: cx, y: 0)
                // A tighter hot spot right under the lens.
                Circle()
                    .fill(RadialGradient(colors: [.white.opacity(peak * 1.4), .white.opacity(0)],
                                         center: .center, startRadius: 0, endRadius: 90))
                    .frame(width: 180, height: 180)
                    .position(x: cx, y: 0)
            }
            .blendMode(.plusLighter)
        }
        .allowsHitTesting(false)
    }
}
