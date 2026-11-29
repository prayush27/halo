import SwiftUI

/// The prompter's silhouette: the hardware notch, grown. Flush with the top edge, with concave "shoulders" that
/// flare into the screen edge the way the notch itself does, and continuous (squircle) bottom corners like the
/// Dynamic Island. Never circular arcs.
///
/// The rect includes the shoulders: the body spans `shoulder...width-shoulder`.
struct NotchShape: Shape {
    var shoulder: CGFloat
    var bottomRadius: CGFloat
    /// Radius for the top corners when the prompter floats below the top edge (calibrated down).
    var topRadius: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(shoulder, AnimatablePair(bottomRadius, topRadius)) }
        set { shoulder = newValue.first; bottomRadius = newValue.second.first; topRadius = newValue.second.second }
    }

    func path(in r: CGRect) -> Path {
        guard r.width > 0, r.height > 0 else { return Path() }
        let s = max(0, min(shoulder, r.height / 2, r.width / 4))
        let body = CGRect(x: r.minX + s, y: r.minY, width: max(0, r.width - 2 * s), height: r.height)
        let br = max(0, min(bottomRadius, body.width / 2, body.height))
        let tr = max(0, min(topRadius, body.width / 2, body.height / 2))
        let core = UnevenRoundedRectangle(topLeadingRadius: tr, bottomLeadingRadius: br, bottomTrailingRadius: br,
                                          topTrailingRadius: tr, style: .continuous).path(in: body)
        guard s > 0.5 else { return core }

        // Shoulders: tangent to the top edge and to the wall, with long handles so curvature eases in.
        var flare = Path()
        let l = body.minX, rr = body.maxX, top = r.minY
        flare.move(to: CGPoint(x: r.minX, y: top))
        flare.addLine(to: CGPoint(x: l + 1, y: top))
        flare.addLine(to: CGPoint(x: l + 1, y: top + s))
        flare.addLine(to: CGPoint(x: l, y: top + s))
        flare.addCurve(to: CGPoint(x: r.minX, y: top),
                       control1: CGPoint(x: l, y: top + s * 0.42),
                       control2: CGPoint(x: r.minX + s * 0.42, y: top))
        flare.closeSubpath()
        flare.move(to: CGPoint(x: r.maxX, y: top))
        flare.addCurve(to: CGPoint(x: rr, y: top + s),
                       control1: CGPoint(x: r.maxX - s * 0.42, y: top),
                       control2: CGPoint(x: rr, y: top + s * 0.42))
        flare.addLine(to: CGPoint(x: rr - 1, y: top + s))
        flare.addLine(to: CGPoint(x: rr - 1, y: top))
        flare.closeSubpath()
        return Path(core.cgPath.union(flare.cgPath))
    }
}

/// The notch shape at a given body size inside a fixed frame (top-centred), so the whole morph — size, corners,
/// count-in pulse, breathing — is one animatable value SwiftUI interpolates per frame on the notch spring.
/// (Animating the frame instead hands the size to Core Animation, which snapshots and the demo recorder miss.)
struct MorphingNotch: Shape {
    var size: CGSize
    var shoulder: CGFloat
    var bottomRadius: CGFloat
    var topRadius: CGFloat = 0
    /// Breathing scale about the top centre (1 = still).
    var scale: CGFloat = 1

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>,
                                       AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>>> {
        get {
            AnimatablePair(AnimatablePair(size.width, size.height),
                           AnimatablePair(AnimatablePair(shoulder, bottomRadius), AnimatablePair(topRadius, scale)))
        }
        set {
            size = CGSize(width: newValue.first.first, height: newValue.first.second)
            shoulder = newValue.second.first.first; bottomRadius = newValue.second.first.second
            topRadius = newValue.second.second.first; scale = newValue.second.second.second
        }
    }

    func path(in r: CGRect) -> Path {
        let w = max(0, (size.width + 2 * shoulder) * scale), h = max(0, size.height * scale)
        let rect = CGRect(x: r.midX - w / 2, y: r.minY, width: w, height: h)
        return NotchShape(shoulder: shoulder, bottomRadius: bottomRadius * scale, topRadius: topRadius).path(in: rect)
    }
}
