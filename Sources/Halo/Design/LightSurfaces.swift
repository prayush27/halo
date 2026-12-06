import SwiftUI

// DESIGN-v4 pieces shared by the secondary surfaces (editor, settings, report, practice playback, onboarding).
//
// Floating controls: Liquid Glass on the navigation layer only. `cacheDisplay` can't capture Liquid Glass (it is composited by the window server),
// so under `\.haloSnapshot` the same controls draw a static stand-in: a dark translucent body, a 1 pt top rim
// and the v4 floating shadow. Only Go live is ever `prominent` (tinted tally).

extension View {
    /// `.buttonStyle(.glass)`, or `.glassProminent` tinted tally for the one primary action.
    /// `circle` for a lone glyph (play, more).
    func lightGlassButton(prominent: Bool = false, circle: Bool = false) -> some View {
        modifier(LightGlassButtonModifier(prominent: prominent, circle: circle))
    }

    /// Plain glass behind a non-button element of a cluster (a quiet line of text, a time readout).
    func lightGlass<S: Shape>(in shape: S) -> some View {
        modifier(LightGlassSurface(shape: shape))
    }
}

private struct LightGlassButtonModifier: ViewModifier {
    var prominent: Bool
    var circle: Bool
    @Environment(\.haloSnapshot) private var snapshot

    func body(content: Content) -> some View {
        if snapshot {
            content.buttonStyle(SnapshotGlassButtonStyle(prominent: prominent, circle: circle))
        } else if prominent {
            content.buttonStyle(.glassProminent).tint(HaloColor.tally)
                .buttonBorderShape(circle ? .circle : .capsule)
        } else {
            content.buttonStyle(.glass)
                .buttonBorderShape(circle ? .circle : .capsule)
        }
    }
}

private struct LightGlassSurface<S: Shape>: ViewModifier {
    var shape: S
    @Environment(\.haloSnapshot) private var snapshot

    func body(content: Content) -> some View {
        if snapshot {
            content.background(SnapshotGlass(shape: shape, prominent: false))
        } else {
            content.glassEffect(.regular, in: shape)
        }
    }
}

/// The snapshot stand-in for a glass capsule.
private struct SnapshotGlass<S: Shape>: View {
    var shape: S
    var prominent: Bool

    var body: some View {
        shape.fill(prominent ? HaloColor.tally : Color(white: 0.16).opacity(0.82))
            .overlay(shape.fill(LinearGradient(colors: [Color.white.opacity(prominent ? 0.16 : 0.06), .clear],
                                               startPoint: .top, endPoint: .center)))
            .overlay(shape.stroke(LinearGradient(colors: [Color.white.opacity(prominent ? 0.35 : 0.2), Color.white.opacity(0.03)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .lightShadow()
    }
}

private struct SnapshotGlassButtonStyle: ButtonStyle {
    var prominent: Bool
    var circle: Bool
    @Environment(\.controlSize) private var size
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let h: CGFloat = size == .large ? 36 : 28
        configuration.label
            .font(.system(size: 13, weight: prominent ? .semibold : .medium))
            .foregroundStyle(prominent ? Color.white : LightColor.ink)
            .padding(.horizontal, circle ? 0 : (size == .large ? 16 : 12))
            .frame(minWidth: h, minHeight: h)
            .background(SnapshotGlass(shape: Capsule(), prominent: prominent))
            .opacity(enabled ? 1 : 0.45)
    }
}

// MARK: - Soft light

/// The `stage` light (same tokens as `StageLight`: white 7.5% at the lens, red 5% while live, breathing with the
/// mic level) drawn with an `EllipticalGradient` that reaches zero exactly at the cone's edge. `StageLight`'s
/// cone is a radial gradient clipped by an ellipse, so on a near-black window its rim reads as a drawn arc,
/// and blurring it away needs a filter that offscreen renders drop. This one has no edge to hide.
struct SoftStageLight: View {
    var mode: LensMode = .awake
    var intensity: CGFloat = 1
    var level: CGFloat = 0
    /// Where the lens is, in this view's coordinates (unit point).
    var origin: UnitPoint = .top
    /// How far the light falls, in points.
    var reach: CGFloat = 560
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let live = mode == .live || mode == .recording
        let tint = live ? HaloColor.tally : Color.white
        let peak = (live ? 0.05 : 0.075) * intensity
        let breath = reduce ? 1 : 1 + 0.04 * min(1, max(0, level))
        GeometryReader { geo in
            let x = geo.size.width * origin.x, y = geo.size.height * origin.y
            ZStack {
                // The pool: a wide ellipse centred on the lens, brightest there, gone at its rim. (Above the lens it
                // falls behind the notch or off the window.)
                Rectangle()
                    .fill(EllipticalGradient(stops: [.init(color: tint.opacity(peak), location: 0),
                                                     .init(color: tint.opacity(peak * 0.55), location: 0.25),
                                                     .init(color: tint.opacity(peak * 0.2), location: 0.55),
                                                     .init(color: tint.opacity(peak * 0.05), location: 0.8),
                                                     .init(color: tint.opacity(0), location: 1)],
                                             center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
                    .frame(width: reach * 3 * breath, height: reach * 2 * breath)
                    .position(x: x, y: y)
                // The hot spot right under the lens.
                Circle()
                    .fill(RadialGradient(colors: [tint.opacity(peak * 1.4), tint.opacity(0)],
                                         center: .center, startRadius: 0, endRadius: 96))
                    .frame(width: 192, height: 192)
                    .position(x: x, y: y)
            }
            .blendMode(.plusLighter)
        }
        .allowsHitTesting(false)
        .animation(.spring(response: 0.6, dampingFraction: 0.85), value: mode)
        .animation(.easeOut(duration: 0.12), value: level)
        .accessibilityHidden(true)
    }
}
