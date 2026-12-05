import AppKit
import SwiftUI

// The lens at the top of the main window and the light it casts (DESIGN-v4 "Home"). Both observe the model
// on their own (the mic level ticks 30 times a second while live), so Home and the editor never re-render for it.

/// Pointer parallax and the snapshot overrides for the lens. Kept apart from Home's state so the pointer
/// moving re-renders only the lens and its light.
@MainActor
final class LensState: ObservableObject {
    static let shared = LensState()

    /// −1...1 each axis: where the pointer is relative to the lens (x across the window, y down it).
    @Published var parallax: CGPoint = .zero
    /// Snapshots: show this mode instead of the real one.
    @Published var snapshotMode: LensMode?
    /// Snapshots: the mic level to breathe with, and the clock to show on Stop.
    var snapshotLevel: CGFloat = 0
    @Published var snapshotElapsed: TimeInterval?

    /// The pointer moved to `p` in a view of `size` whose lens hangs at top centre.
    func pointer(_ p: CGPoint?, in size: CGSize) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            if parallax != .zero { parallax = .zero }
            return
        }
        var target = CGPoint.zero
        if let p, size.width > 0, size.height > 0 {
            target = CGPoint(x: max(-1, min(1, (p.x - size.width / 2) / (size.width / 2))),
                             y: max(-1, min(1, p.y / size.height * 2 - 1)))
        }
        // Quantized: a pointer moving a pixel shouldn't re-render the lens.
        target = CGPoint(x: (target.x * 40).rounded() / 40, y: (target.y * 40).rounded() / 40)
        guard target != parallax else { return }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) { parallax = target }
    }

    /// The lens mode for the model's state: red while live, the green LED while Practice films.
    static func mode(model: AppModel, practice: PracticeSession) -> LensMode {
        if let m = shared.snapshotMode { return m }
        guard model.isLive else { return .awake }
        return practice.isRecording ? .recording : .live
    }
}

/// The camera lens hanging from the top edge, centred. Click it to go live (or stop), like the old notch.
struct HomeLens: View {
    var action: () -> Void = {}
    var enabled = true

    @ObservedObject private var model = AppModel.shared
    @ObservedObject private var practice = PracticeSession.shared
    @ObservedObject private var lens = LensState.shared
    @State private var pressed = false

    var body: some View {
        let mode = LensState.mode(model: model, practice: practice)
        LensNotch(mode: mode, size: NotchMetrics.collapsed, parallax: lens.parallax)
            // The notch's own edge: it stops short of the top, where the real notch meets the bezel.
            .overlay(NotchShape(shoulder: NotchMetrics.shoulder, bottomRadius: NotchMetrics.radius(for: NotchMetrics.collapsed.height))
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
                .mask(LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.45))))
            .scaleEffect(pressed ? 0.97 : 1, anchor: .top)
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard enabled, !pressed else { return }
                    withAnimation(.easeOut(duration: 0.08)) { pressed = true }
                }
                .onEnded { v in
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) { pressed = false }
                    guard enabled, abs(v.translation.width) < 8, abs(v.translation.height) < 8 else { return }
                    action()
                })
            .help(enabled ? (model.isLive ? "Stop (⌘.)" : "Go live (⌘↩)") : "")
            .accessibilityElement()
            .accessibilityLabel(model.isLive ? "Stop" : "Go live")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if enabled { action() } }
    }
}

/// The light falling from the lens over the window, red while live and breathing with the voice.
struct HomeLight: View {
    var intensity: CGFloat = 1

    @ObservedObject private var model = AppModel.shared
    @ObservedObject private var practice = PracticeSession.shared
    @ObservedObject private var lens = LensState.shared

    var body: some View {
        let mode = LensState.mode(model: model, practice: practice)
        let live = mode == .live || mode == .recording
        let level = lens.snapshotMode != nil ? lens.snapshotLevel : (live ? CGFloat(model.inputLevel) : 0)
        StageLight(mode: mode, intensity: intensity, level: level, origin: .top,
                   radius: 560, parallax: lens.parallax)
    }
}
