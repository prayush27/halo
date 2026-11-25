import SwiftUI

/// The prompter's silhouette: flush with the top edge, with smooth concave "shoulders" that flare into the
/// screen edge (so it reads as the notch growing downward), and soft continuous bottom corners.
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
        var p = Path()
        let s = max(0, min(shoulder, r.height / 2))
        let bodyW = r.width - 2 * s
        let br = max(0, min(bottomRadius, bodyW / 2, r.height - s))
        let tr = max(0, min(topRadius, bodyW / 2, r.height / 2))
        let l = r.minX + s, rr = r.maxX - s
        // Circular-arc Bezier constant, nudged a little toward a squircle for a continuous-curvature feel.
        let k: CGFloat = 0.40

        if s > 0 {
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            // Concave shoulder into the left wall.
            p.addCurve(to: CGPoint(x: l, y: r.minY + s),
                       control1: CGPoint(x: r.minX + s * 0.62, y: r.minY),
                       control2: CGPoint(x: l, y: r.minY + s * 0.38))
        } else {
            p.move(to: CGPoint(x: l + tr, y: r.minY))
            if tr > 0 {
                p.addCurve(to: CGPoint(x: l, y: r.minY + tr),
                           control1: CGPoint(x: l + tr * k, y: r.minY),
                           control2: CGPoint(x: l, y: r.minY + tr * k))
            }
        }
        p.addLine(to: CGPoint(x: l, y: r.maxY - br))
        p.addCurve(to: CGPoint(x: l + br, y: r.maxY),
                   control1: CGPoint(x: l, y: r.maxY - br * k),
                   control2: CGPoint(x: l + br * k, y: r.maxY))
        p.addLine(to: CGPoint(x: rr - br, y: r.maxY))
        p.addCurve(to: CGPoint(x: rr, y: r.maxY - br),
                   control1: CGPoint(x: rr - br * k, y: r.maxY),
                   control2: CGPoint(x: rr, y: r.maxY - br * k))
        if s > 0 {
            p.addLine(to: CGPoint(x: rr, y: r.minY + s))
            p.addCurve(to: CGPoint(x: r.maxX, y: r.minY),
                       control1: CGPoint(x: rr, y: r.minY + s * 0.38),
                       control2: CGPoint(x: r.maxX - s * 0.62, y: r.minY))
        } else {
            p.addLine(to: CGPoint(x: rr, y: r.minY + tr))
            if tr > 0 {
                p.addCurve(to: CGPoint(x: rr - tr, y: r.minY),
                           control1: CGPoint(x: rr, y: r.minY + tr * k),
                           control2: CGPoint(x: rr - tr * k, y: r.minY))
            }
        }
        p.closeSubpath()
        return p
    }
}
