import AppKit
import SwiftUI

// DESIGN-v4 "Light": the shared objects every surface uses. The lens (the camera, drawn as the hero object),
// the light it casts (`StageLight`), the grain that makes black read as a material, and the tour anchors.

// MARK: - Tokens

enum LightColor {
    /// Window background, deeper than v3's.
    static let void = Color(nsColor: NSColor(hex: 0x050506))
    /// The one highlight that separates layers (top edge only).
    static let rim = Color.white.opacity(0.07)
    /// The hardware camera LED while the camera records (Practice only).
    static let led = Color(nsColor: NSColor(hex: 0x30D158))
    static let ink = Color(nsColor: NSColor(hex: 0xF5F5F2))
    static let ink2 = Color.white.opacity(0.56)
    static let ink3 = Color.white.opacity(0.32)
}

enum LightType {
    static let launchTitle = Font.system(size: 88, weight: .semibold)
    static let stageTitle = Font.system(size: 40, weight: .semibold)
    static let stageText = Font.system(size: 24, weight: .medium)
    static let rowTitle = Font.system(size: 14, weight: .semibold)
    static let body = Font.system(size: 13)
    static let secondary = Font.system(size: 12)
    static let hero = Font.system(size: 72, weight: .semibold, design: .rounded).monospacedDigit()
}

extension View {
    /// Two stacked shadows for floating objects only.
    func lightShadow() -> some View {
        shadow(color: .black.opacity(0.4), radius: 0.5, y: 1)
            .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
    }

    /// Blur-to-sharp entrance: content lags its container, rising and de-blurring as it arrives.
    func lightEntrance(_ shown: Bool, delay: Double = 0.07, rise: CGFloat = 5) -> some View {
        modifier(LightEntrance(shown: shown, delay: delay, rise: rise))
    }
}

private struct LightEntrance: ViewModifier {
    var shown: Bool
    var delay: Double
    var rise: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .blur(radius: shown || reduce ? 0 : 6)
            .offset(y: shown || reduce ? 0 : rise)
            .animation(reduce ? .easeInOut(duration: 0.2)
                              : .spring(response: 0.42, dampingFraction: 0.82).delay(shown ? delay : 0), value: shown)
    }
}

// MARK: - The lens

/// The state of the camera hero.
enum LensMode: Equatable {
    /// Asleep: no specular, no light (the first frame of the launch).
    case asleep
    /// Awake: the specular dot, the stage light falling from it.
    case awake
    /// A live session: the light turns red and breathes with the voice.
    case live
    /// Practice is filming: live, plus the green hardware LED.
    case recording
}

/// A camera lens drawn as glass: black rim, a deep blue-black iris, a darker pupil, one off-centre specular dot
/// and a faint second reflection. `parallax` (−1...1 each axis) moves the reflections opposite the pointer.
struct CameraLens: View {
    var diameter: CGFloat = 9
    var awake: CGFloat = 1
    var parallax: CGPoint = .zero

    var body: some View {
        let d = diameter
        ZStack {
            Circle().fill(Color(white: 0.02))
            Circle()
                .fill(RadialGradient(colors: [Color(nsColor: NSColor(hex: 0x1A2236)), Color(nsColor: NSColor(hex: 0x0B0F1A)),
                                              Color(white: 0.01)],
                                     center: UnitPoint(x: 0.42, y: 0.4), startRadius: 0, endRadius: d * 0.42))
                .padding(d * 0.12)
            Circle().fill(Color.black).frame(width: d * 0.3, height: d * 0.3)
            // Reflections: the bright one up-left, a faint one down-right. They drift opposite the pointer.
            Circle().fill(Color.white.opacity(0.7 * awake))
                .frame(width: max(1, d * 0.17), height: max(1, d * 0.17))
                .blur(radius: d * 0.02)
                .offset(x: -d * 0.17 - parallax.x * 1.5, y: -d * 0.17 - parallax.y * 1.5)
            Circle().fill(Color.white.opacity(0.18 * awake))
                .frame(width: d * 0.1, height: d * 0.1)
                .offset(x: d * 0.15 - parallax.x * 0.8, y: d * 0.13 - parallax.y * 0.8)
            Circle().strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5)
        }
        .frame(width: d, height: d)
        .accessibilityHidden(true)
    }
}

/// The notch at the top of a window, carrying the camera lens and the LED. The hero object of v4.
struct LensNotch: View {
    var mode: LensMode = .awake
    var size = NotchMetrics.collapsed
    var parallax: CGPoint = .zero
    /// 0...1 how awake the lens is (the launch warms it up).
    var wake: CGFloat = 1

    var body: some View {
        let shape = NotchShape(shoulder: NotchMetrics.shoulder, bottomRadius: NotchMetrics.radius(for: size.height))
        ZStack {
            shape.fill(Color.black)
            HStack(spacing: 6) {
                CameraLens(diameter: 9, awake: wake, parallax: parallax)
                Circle()
                    .fill(mode == .recording ? LightColor.led : Color.white.opacity(0.06))
                    .frame(width: 3, height: 3)
                    .shadow(color: mode == .recording ? LightColor.led.opacity(0.8) : .clear, radius: 2)
            }
            // Right of centre, like the hardware.
            .offset(x: 14, y: -1)
        }
        .frame(width: size.width, height: size.height)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: mode)
        .accessibilityHidden(true)
    }
}

// MARK: - Light from the lens

/// The light the camera casts down the window. Draw it behind content, anchored at the lens.
/// `intensity` 0...1 (the launch blooms it), `mode` turns it red while live, `level` (0...1 mic) breathes it.
struct StageLight: View {
    var mode: LensMode = .awake
    var intensity: CGFloat = 1
    var level: CGFloat = 0
    /// Where the lens is, in this view's coordinates (unit point). Default: top centre.
    var origin: UnitPoint = .top
    var radius: CGFloat = 520
    var parallax: CGPoint = .zero
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let live = mode == .live || mode == .recording
        let tint = live ? HaloColor.tally : Color.white
        let peak = (live ? 0.05 : 0.075) * intensity
        let breath = reduce ? 1 : 1 + 0.04 * min(1, max(0, level))
        GeometryReader { geo in
            let center = CGPoint(x: geo.size.width * origin.x + parallax.x * 8, y: geo.size.height * origin.y)
            ZStack {
                // The cone: a soft pool falling from the lens, wider than it is deep. A rectangle big enough
                // to hold the whole gradient, so the light has no edge, only falloff.
                Rectangle()
                    .fill(RadialGradient(stops: [.init(color: tint.opacity(peak), location: 0),
                                                 .init(color: tint.opacity(peak * 0.62), location: 0.28),
                                                 .init(color: tint.opacity(peak * 0.24), location: 0.6),
                                                 .init(color: tint.opacity(0), location: 1)],
                                         center: .top, startRadius: 0, endRadius: radius * breath))
                    .frame(width: radius * 2 * breath, height: radius * breath)
                    .scaleEffect(x: 1.3, y: 1, anchor: .top)
                    .position(x: center.x, y: center.y + radius * breath / 2)
                // A tighter hot spot right under the lens.
                Circle()
                    .fill(RadialGradient(colors: [tint.opacity(peak * 1.4), tint.opacity(0)],
                                         center: .center, startRadius: 0, endRadius: 90))
                    .frame(width: 180, height: 180)
                    .position(center)
            }
            .blendMode(.plusLighter)
        }
        .allowsHitTesting(false)
        .animation(.spring(response: 0.6, dampingFraction: 0.85), value: mode)
        .animation(.easeOut(duration: 0.12), value: level)
        .accessibilityHidden(true)
    }
}

// MARK: - Grain

/// 2.5% monochrome noise, generated once, tiled. Makes black read as a material and stops banding.
struct Grain: View {
    var opacity: Double = 0.025

    var body: some View {
        Rectangle()
            .fill(ImagePaint(image: Image(nsImage: Self.tile), scale: 0.5))
            .opacity(opacity)
            .blendMode(.plusLighter)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @MainActor static let tile: NSImage = {
        let n = 256
        var rng = SystemRandomNumberGenerator()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
                                   samplesPerPixel: 1, hasAlpha: false, isPlanar: false,
                                   colorSpaceName: .deviceWhite, bytesPerRow: n, bitsPerPixel: 8)!
        if let p = rep.bitmapData {
            for i in 0..<(n * n) { p[i] = UInt8.random(in: 0...255, using: &rng) }
        }
        let img = NSImage(size: NSSize(width: n, height: n))
        img.addRepresentation(rep)
        return img
    }()
}

/// `void` + grain: the v4 window background.
struct VoidBackground: View {
    var body: some View {
        ZStack {
            LightColor.void
            Grain()
        }
        .ignoresSafeArea()
    }
}

// MARK: - Tour anchors

/// Every place the first-run tour can point at. Surfaces tag their views with `.tourAnchor(_:)`; the tour
/// reads the frames through `TourAnchorKey`.
enum TourStop: String, CaseIterable, Hashable {
    case lens, library, stage, goLive, practice, edit, settings, newScript
}

struct TourAnchorKey: PreferenceKey {
    static let defaultValue: [TourStop: Anchor<CGRect>] = [:]
    static func reduce(value: inout [TourStop: Anchor<CGRect>], nextValue: () -> [TourStop: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// Tag this view as a stop the first-run tour can spotlight.
    func tourAnchor(_ stop: TourStop) -> some View {
        anchorPreference(key: TourAnchorKey.self, value: .bounds) { [stop: $0] }
    }
}
