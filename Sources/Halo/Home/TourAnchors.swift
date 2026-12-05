import SwiftUI

/// Where every tour stop is on the main window, in window coordinates (top-left origin, points).
///
/// Views tag themselves with `.tourAnchor(_:)` (Design/Light.swift); the main window's root collects the
/// anchors with `.collectTourFrames()` and publishes them here, so a tour overlay (a separate window or a
/// layer above the root) can read them without being inside the same view tree.
@MainActor
final class TourAnchors: ObservableObject {
    static let shared = TourAnchors()

    @Published private(set) var tourFrames: [TourStop: CGRect] = [:]

    func update(_ frames: [TourStop: CGRect]) {
        // Rounded so sub-pixel layout jitter doesn't publish every frame.
        let rounded = frames.mapValues { r in
            CGRect(x: r.minX.rounded(), y: r.minY.rounded(), width: r.width.rounded(), height: r.height.rounded())
        }
        if rounded != tourFrames { tourFrames = rounded }
    }

    /// The frame of `stop`, if it is on screen.
    func frame(_ stop: TourStop) -> CGRect? { tourFrames[stop] }
}

extension View {
    /// Collect every `.tourAnchor` below this view into `TourAnchors.shared`. Apply once, at the root view of
    /// the window (whose coordinate space is the window's content area).
    func collectTourFrames() -> some View {
        backgroundPreferenceValue(TourAnchorKey.self) { prefs in
            GeometryReader { geo in
                let frames = prefs.mapValues { geo[$0] }
                Color.clear
                    .onAppear { TourAnchors.shared.update(frames) }
                    .onChange(of: frames) { _, f in TourAnchors.shared.update(f) }
            }
        }
    }
}
