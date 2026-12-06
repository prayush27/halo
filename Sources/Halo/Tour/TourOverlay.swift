import AppKit
import SwiftUI

// The tour's spotlight, drawn over the whole main window (MainRootView puts `TourLayer` above everything).
// The window dims to black 58%; a hole with continuous corners springs from target to target with a 1 px rim
// and a faint glow around its edge, as if the lens were lighting what's inside. One glass caption sits beside
// the hole, never over it: one sentence, five dots, a quiet "Skip tour" and "Next".

/// Spotlight geometry: where the hole goes for a target, and where the caption fits beside it.
enum TourGeometry {
    /// Room between a target and the edge of its hole.
    static let pad: CGFloat = 8
    /// Room between the hole and the caption, and between the caption and the window's edge.
    static let gap: CGFloat = 14
    static let margin: CGFloat = 16
    static let captionWidth: CGFloat = 300

    /// The hole around `frame` (window coordinates) and its corner radius.
    static func hole(_ stop: TourStop, frame f: CGRect, in size: CGSize) -> (rect: CGRect, radius: CGFloat) {
        var r = f.insetBy(dx: -pad, dy: -pad)
        switch stop {
        case .lens:
            // The notch hangs from the window's top edge: so does its hole.
            r.origin.y = -40
            r.size.height = f.maxY + pad + 40
            return (r, 18)
        case .library:
            // The column runs to the bottom edge; keep the hole inside the window, clear of the titlebar.
            r = CGRect(x: f.minX + 6, y: f.minY - 2, width: f.width - 12, height: min(f.height, size.height - f.minY - 18) + 4)
            return (r, 16)
        case .goLive, .practice, .edit:
            // The cluster's buttons sit 10 pt apart: a little less room sideways keeps the neighbour out.
            r = f.insetBy(dx: -5, dy: -7)
            return (r, r.height / 2)
        default:
            return (r, r.height <= 64 ? r.height / 2 : 18)
        }
    }

    enum Side { case below, above, right, left }

    /// Where the caption goes for a hole (its top-left corner). Tries the target's natural side first, then
    /// the others; always inside the window and never over the hole. It also keeps off `avoid` (the stage's
    /// words, the cluster) when it can, sliding down the side of a tall target to find the room.
    static func caption(_ stop: TourStop, hole h: CGRect, size c: CGSize, in w: CGSize, avoid: [CGRect] = []) -> CGPoint {
        let order: [Side]
        switch stop {
        case .lens: order = [.right, .below, .left]
        case .stage: order = [.below, .right, .above, .left]
        case .library: order = [.right, .below, .left, .above]
        default: order = [.above, .right, .left, .below]
        }
        let bounds = CGRect(origin: .zero, size: w).insetBy(dx: margin, dy: margin)
        let top = bounds.minY + 28  // under the titlebar
        func clamp(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(max(p.x, bounds.minX), bounds.maxX - c.width),
                    y: min(max(p.y, top), bounds.maxY - c.height))
        }
        func place(_ s: Side) -> CGPoint {
            switch s {
            case .below:
                // Lined up with the target's leading edge when it's wide (the stage), centred when it's small.
                let x = h.width > c.width * 1.4 ? h.minX + pad : h.midX - c.width / 2
                return clamp(CGPoint(x: x, y: h.maxY + gap))
            case .above: return clamp(CGPoint(x: h.midX - c.width / 2, y: h.minY - gap - c.height))
            case .right: return clamp(CGPoint(x: h.maxX + gap, y: max(top, h.minY + gap)))
            case .left: return clamp(CGPoint(x: h.minX - gap - c.width, y: max(top, h.minY + gap)))
            }
        }
        let keepOut = h.insetBy(dx: -4, dy: -4)
        let soft = avoid.map { $0.insetBy(dx: -gap, dy: -gap) }
        func covered(_ r: CGRect) -> CGFloat {
            soft.reduce(0) { a, s in let i = r.intersection(s); return a + (i.isNull ? 0 : i.width * i.height) }
        }
        // Every place beside the hole (sliding down the side of a tall target), in order of preference. The
        // first one clear of everything wins; failing that, the one that covers the least.
        var best: (p: CGPoint, cost: CGFloat)?
        for s in order {
            var p = place(s)
            let slides = (s == .right || s == .left) && h.height > c.height * 2
            while true {
                let r = CGRect(origin: p, size: c)
                if !r.intersects(keepOut) {
                    let cost = covered(r)
                    if cost == 0 { return p }
                    if best == nil || cost < best!.cost - 1 { best = (p, cost) }
                }
                guard slides, r.maxY + 8 <= min(h.maxY, bounds.maxY) else { break }
                p.y += 8
            }
        }
        return best?.p ?? place(order[0])
    }

    /// The caption's width: 300, narrower (down to 240) when that lets it sit on the target's preferred side.
    static func captionWidth(_ stop: TourStop, hole h: CGRect, in w: CGSize) -> CGFloat {
        guard stop == .lens || stop == .library else { return captionWidth }
        let room = w.width - margin - (h.maxX + gap)
        return room >= 240 ? min(captionWidth, room) : captionWidth
    }
}

/// The hole: the window's rect with a rounded rect cut out of it (even-odd). Animates the hole's rect and radius.
struct SpotlightShape: Shape {
    var hole: CGRect
    var radius: CGFloat
    /// False: just the hole's own outline (the rim and glow).
    var cutout = true

    var animatableData: AnimatablePair<CGRect.AnimatableData, CGFloat> {
        get { AnimatablePair(hole.animatableData, radius) }
        set { hole.animatableData = newValue.first; radius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        if cutout { p.addRect(rect.insetBy(dx: -200, dy: -200)) }
        // Continuous corners can't make a capsule: a pill-shaped hole gets circular ends.
        let r = min(radius, min(hole.width, hole.height) / 2)
        let pill = r * 2 >= min(hole.width, hole.height) - 1
        p.addRoundedRect(in: hole, cornerSize: CGSize(width: r, height: r), style: pill ? .circular : .continuous)
        return p
    }
}

extension View {
    /// The tour, over everything in the window. It reads the `.tourAnchor` frames straight from the view tree
    /// (always the current layout, through resizes) rather than from `TourAnchors.shared`, which can lag a layout.
    func tourLayer() -> some View {
        backgroundPreferenceValue(TourObstacleKey.self) { obs in
            // What to keep the caption off, resolved to window coordinates.
            GeometryReader { geo in
                let rects = obs.map { geo[$0] }
                Color.clear
                    .onAppear { TourObstacles.shared.rects = rects }
                    .onChange(of: rects) { _, r in TourObstacles.shared.rects = r }
            }
        }
        .overlayPreferenceValue(TourAnchorKey.self) { prefs in
            GeometryReader { geo in
                TourLayer(frames: prefs.mapValues { geo[$0] }, size: geo.size)
            }
            .ignoresSafeArea()
        }
    }

    /// Something the tour's caption should keep off when it can (the stage's title and opening lines).
    func tourObstacle() -> some View {
        anchorPreference(key: TourObstacleKey.self, value: .bounds) { [$0] }
    }
}

/// The obstacles' frames in window coordinates (published by `tourLayer()` for the caption's placement).
@MainActor
final class TourObstacles: ObservableObject {
    static let shared = TourObstacles()
    @Published var rects: [CGRect] = []
}

struct TourObstacleKey: PreferenceKey {
    static let defaultValue: [Anchor<CGRect>] = []
    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) { value += nextValue() }
}

/// The whole tour layer. Over Home only, and only while the tour runs.
struct TourLayer: View {
    var frames: [TourStop: CGRect]
    var size: CGSize
    @ObservedObject private var tour = TourController.shared

    var body: some View {
        ZStack {
            if tour.active {
                TourSpotlight(tour: tour, frames: frames, size: size)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .animation(.easeOut(duration: 0.3), value: tour.active)
    }
}

private struct TourSpotlight: View {
    @ObservedObject var tour: TourController
    @ObservedObject private var obstacleRects = TourObstacles.shared
    var frames: [TourStop: CGRect]
    var size: CGSize

    @State private var captionSize = CGSize(width: TourGeometry.captionWidth, height: 96)
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var spring: Animation { reduce ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.82) }

    /// The stop the hole is on: the current step's, or the lens while the tour finishes.
    private var stop: TourStop { tour.step?.stop ?? .lens }

    private var hole: (rect: CGRect, radius: CGFloat) {
        let f = frames[stop] ?? CGRect(x: size.width / 2 - 105, y: 0, width: 210, height: 36)
        return TourGeometry.hole(stop, frame: f, in: size)
    }

    private var dim: Double {
        if tour.lifted { return 0 }
        return tour.demoRunning ? 0.34 : 0.58
    }

    var body: some View {
        let h = hole
        ZStack(alignment: .topLeading) {
            // Clicks outside the hole and the caption go nowhere.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {}
            SpotlightShape(hole: h.rect, radius: h.radius)
                .fill(Color.black.opacity(dim), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)
            rim(h)
                .opacity(tour.lifted ? 0 : 1)
            // The finish: the lens blooms.
            if tour.phase == .finishing {
                StageLight(mode: .awake, intensity: 0.4 + 1.6 * tour.bloom, origin: .top, radius: 380 + 320 * tour.bloom)
                    .allowsHitTesting(false)
                ready
            }
            if tour.step != nil {
                hitTarget(h)
                caption(h)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .animation(spring, value: stop)
        .animation(spring, value: h.rect)
        .animation(.easeOut(duration: 0.45), value: tour.demoRunning)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Rim

    /// 1 px of white 12% on the hole's edge, and a 10 pt glow just outside it.
    private func rim(_ h: (rect: CGRect, radius: CGFloat)) -> some View {
        ZStack {
            SpotlightShape(hole: h.rect, radius: h.radius, cutout: false)
                .stroke(Color.white.opacity(0.14), lineWidth: 2)
                .blur(radius: 10)
                .mask(SpotlightShape(hole: h.rect, radius: h.radius).fill(style: FillStyle(eoFill: true)))
            SpotlightShape(hole: h.rect, radius: h.radius, cutout: false)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }

    /// Clicking inside the hole does the target's thing (the tour's way).
    private func hitTarget(_ h: (rect: CGRect, radius: CGFloat)) -> some View {
        let clickable = stop != .stage
        let r = h.rect.intersection(CGRect(origin: .zero, size: size))
        return RoundedRectangle(cornerRadius: h.radius, style: .continuous)
            .fill(Color.clear)
            .contentShape(RoundedRectangle(cornerRadius: h.radius, style: .continuous))
            .frame(width: max(0, r.width), height: max(0, r.height))
            .offset(x: r.minX, y: r.minY)
            .onTapGesture { if clickable { tour.targetTapped() } }
            .pointerStyle(clickable ? .link : .default)
            .accessibilityHidden(true)
    }

    // MARK: Caption

    private func caption(_ h: (rect: CGRect, radius: CGFloat)) -> some View {
        let width = TourGeometry.captionWidth(stop, hole: h.rect, in: size)
        let origin = TourGeometry.caption(stop, hole: h.rect, size: CGSize(width: width, height: captionSize.height),
                                          in: size, avoid: obstacles)
        return TourCaption(index: tour.index ?? 0, demoRunning: tour.demoRunning,
                           onNext: { tour.next() }, onSkip: { tour.skip() })
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { captionSize = $0 }
            .lightEntrance(shown || tour.snapshot, delay: 0.18, rise: 6)
            .onAppear { shown = true }
            .offset(x: origin.x, y: origin.y)
    }

    /// What the caption should keep off when it can: the stage's words, the cluster, the lens.
    private var obstacles: [CGRect] {
        var out: [CGRect] = []
        // The stage's title and opening lines (their own frames when Home reports them, else the whole stage).
        if stop != .stage {
            if obstacleRects.rects.isEmpty { if let r = frames[.stage] { out.append(r) } } else { out += obstacleRects.rects }
        }
        if stop != .lens, let r = frames[.lens] { out.append(r) }
        let cluster = [TourStop.goLive, .practice, .edit].compactMap { frames[$0] }
        if !cluster.contains(where: { _ in stop == .goLive || stop == .practice }), let first = cluster.first {
            out.append(cluster.dropFirst().reduce(first) { $0.union($1) })
        }
        return out
    }

    // MARK: Finish

    private var ready: some View {
        Text("You’re ready.")
            .font(.system(size: 26, weight: .semibold))
            .tracking(-0.4)
            .foregroundStyle(LightColor.ink)
            .shadow(color: .white.opacity(0.35), radius: 12)
            .lightEntrance(tour.readyShown, delay: 0, rise: 6)
            .frame(width: size.width)
            .offset(y: NotchMetrics.collapsed.height + 30)
            .allowsHitTesting(false)
    }
}

/// The glass caption: one sentence, the dots, Skip tour and Next.
private struct TourCaption: View {
    var index: Int
    var demoRunning: Bool
    var onNext: () -> Void
    var onSkip: () -> Void

    @Environment(\.haloSnapshot) private var snapshot

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading, spacing: 14) {
            // A ZStack, so the outgoing sentence blurs away in place while the new one rises in.
            ZStack(alignment: .topLeading) {
                Text(TourStep.all[index].text)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(LightColor.ink)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(index)
                    .transition(BlurIn())
            }
            HStack(spacing: 0) {
                TourDots(index: index, count: TourStep.all.count)
                Spacer(minLength: 12)
                HStack(spacing: 18) {
                    TourTextButton(title: "Skip tour", prominent: false, action: onSkip)
                    TourTextButton(title: index == TourStep.all.count - 1 ? "Done" : "Next", prominent: true, action: onNext)
                }
                .opacity(demoRunning ? 0 : 1)
                .allowsHitTesting(!demoRunning)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .background { if snapshot { SnapshotGlass(shape: shape) } }
        .modifier(CaptionGlass(on: !snapshot))
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: index)
    }
}

/// Liquid Glass on the caption (live windows only; snapshots draw `SnapshotGlass`).
private struct CaptionGlass: ViewModifier {
    var on: Bool
    func body(content: Content) -> some View {
        if on { content.glassEffect(.regular, in: .rect(cornerRadius: 16)) } else { content }
    }
}

/// Snapshots only: a still stand-in for dark Liquid Glass over the dimmed window (`cacheDisplay` can't
/// capture the real thing): a translucent grey lens with a lit top edge and the floating shadow.
private struct SnapshotGlass<S: InsettableShape>: View {
    var shape: S
    var body: some View {
        ZStack {
            shape.fill(Color(white: 0.17).opacity(0.78))
            shape.fill(LinearGradient(colors: [Color.white.opacity(0.08), Color.white.opacity(0.015)],
                                      startPoint: .top, endPoint: .bottom))
            shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.26), Color.white.opacity(0.05),
                                                       Color.white.opacity(0.09)],
                                              startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
        .lightShadow()
    }
}

/// Five small dots: the current one white, the rest 30%.
private struct TourDots: View {
    var index: Int
    var count: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Circle()
                    .fill(Color.white.opacity(i == index ? 1 : 0.3))
                    .frame(width: 5, height: 5)
            }
        }
        .animation(.easeOut(duration: 0.25), value: index)
        .accessibilityElement()
        .accessibilityLabel("Step \(index + 1) of \(count)")
    }
}

/// A plain text button: ink for Next, ink3 for Skip tour (brighter on hover).
private struct TourTextButton: View {
    var title: String
    var prominent: Bool
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: prominent ? .semibold : .regular))
                .foregroundStyle(prominent ? LightColor.ink.opacity(hover ? 1 : 0.92)
                                           : (hover ? LightColor.ink2 : LightColor.ink3))
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .pointerStyle(.link)
    }
}

/// Blur-to-sharp for the caption's sentence: it rises out of a 6 pt blur as the old one blurs away.
private struct BlurIn: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        let reduce = HaloMotion.reduceMotion
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .blur(radius: phase.isIdentity || reduce ? 0 : 6)
            .offset(y: reduce ? 0 : (phase == .willAppear ? 5 : 0))
            .animation(phase == .willAppear ? .spring(response: 0.42, dampingFraction: 0.82).delay(0.08)
                                            : .easeOut(duration: 0.14), value: phase)
    }
}
