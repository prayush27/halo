import AppKit
import SwiftUI
import QuartzCore
import HaloCore

/// What the rest of the app can read about the opening animation.
///
/// Home (or anything in the main window) may read `revealed` to run its own entrance: it is false while the
/// launch covers the window and flips to true at the hand-off, when the content should rise in. If a view
/// animates its own entrance from it, set `contentHandlesReveal = true` before the window is shown and the
/// launch will leave the content layer alone; otherwise the launch reveals the whole content itself
/// (blur-to-sharp + a 6 pt rise on the content view's layer).
@MainActor
final class LaunchState: ObservableObject {
    static let shared = LaunchState()
    /// False while the launch covers the window; true once the content should be (or start rising) in.
    @Published fileprivate(set) var revealed = true
    /// True while the opening animation is on screen.
    @Published fileprivate(set) var playing = false
    /// Set by a surface that animates its own entrance from `revealed`.
    var contentHandlesReveal = false
}

extension Notification.Name {
    /// Posted once the opening animation is over (or skipped, or off), every launch.
    /// userInfo: ["firstRun": Bool], true only on the very first launch of Halo (a first-run tour starts on it).
    static let haloLaunchFinished = Notification.Name("HaloLaunchFinished")
}

/// The opening animation (DESIGN-v4 "Launch"). It plays inside the main window: the window appears at its
/// final frame showing `void` and the lens, the title assembles in the lens's light, then lifts away as the
/// window's content rises in. Full (1.6 s) on the first launch and after an update, short (0.6 s) on other
/// cold launches; Reduce Motion: a 0.25 s crossfade. Not on reopen, not on `--` debug runs (unless
/// `--launch-animation`; force a version with `--launch-full` / `--launch-short`, slow it with
/// `--launch-speed=0.25`), not when Settings ▸ "Opening animation" is off. Any key or click jumps to the end.
///
/// AppDelegate calls `LaunchSequence.run { showEditor() }` in place of showing the main window, and wraps
/// what used to follow the launch (onboarding etc.) in `LaunchSequence.afterLaunch { … }`.
@MainActor
enum LaunchSequence {
    static let defaultsKey = "halo.playOpeningAnimation"
    /// CFBundleShortVersionString of the last launch (a new version gets the full animation again).
    static let versionKey = "halo.launch.lastSeenVersion"
    private static var current: LaunchController?
    private static var pending: [() -> Void] = []
    private static var firstRun = false

    private static var args: [String] { CommandLine.arguments }
    private static var forced: Bool { args.contains("--launch-animation") }
    private static var isDebugRun: Bool { args.dropFirst().contains { $0.hasPrefix("--") } }

    static var shouldPlay: Bool {
        if forced { return true }
        if isDebugRun { return false }
        return AppModel.shared.settings.playOpeningAnimation && (UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true)
    }

    static var appVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev" }

    static func run(show: @escaping () -> Void) {
        let window = MainWindow.make()
        let last = UserDefaults.standard.string(forKey: versionKey)
        let counts = !isDebugRun || forced
        firstRun = counts && last == nil
        if counts { UserDefaults.standard.set(appVersion, forKey: versionKey) }

        guard shouldPlay else { show(); finished(); return }
        let mode: LaunchTimeline.Mode
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { mode = .reduced }
        else if args.contains("--launch-full") { mode = .full }
        else if args.contains("--launch-short") { mode = .short }
        else { mode = last != appVersion ? .full : .short }

        let c = LaunchController(window: window, mode: mode, show: show)
        current = c
        c.start {
            current = nil
            finished()
        }
    }

    /// Runs `work` once the opening animation is over (now, if none is playing).
    static func afterLaunch(_ work: @escaping () -> Void) {
        if current == nil { work() } else { pending.append(work) }
    }

    private static func finished() {
        let work = pending
        pending = []
        work.forEach { $0() }
        let first = firstRun
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .haloLaunchFinished, object: nil, userInfo: ["firstRun": first])
        }
    }
}

/// The main window's content view while (and after) a launch has played: the window's own content, with the
/// launch overlay above it. The content is pinned with constraints so its minimum size still reaches the window.
final class LaunchContainerView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(hex: 0x050506).cgColor
    }
    required init?(coder: NSCoder) { fatalError() }

    func embed(_ content: NSView) {
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
}

/// The launch's clock, published to the overlay.
@MainActor
final class LaunchClockModel: ObservableObject {
    @Published var t: Double = 0
}

private struct LaunchOverlayRoot: View {
    @ObservedObject var clock: LaunchClockModel
    var mode: LaunchTimeline.Mode
    var body: some View { LaunchStage(t: clock.t, mode: mode) }
}

/// Plays one launch in the main window, driven by the window's display link.
@MainActor
final class LaunchController: NSObject {
    private let window: NSWindow
    private let mode: LaunchTimeline.Mode
    private let show: () -> Void
    private let clock = LaunchClockModel()
    private var content: NSView?
    private var overlay: NSView?
    private var link: CADisplayLink?
    private var monitor: Any?
    private var frames = 0
    private var startTime: CFTimeInterval?
    private var speed = 1.0
    private var managesContent = false
    private var finished = false
    private var done: (() -> Void)?

    init(window: NSWindow, mode: LaunchTimeline.Mode, show: @escaping () -> Void) {
        self.window = window
        self.mode = mode
        self.show = show
        if let s = CommandLine.arguments.first(where: { $0.hasPrefix("--launch-speed=") }).flatMap({ Double($0.dropFirst(15)) }) {
            speed = max(0.05, s)
        }
    }

    func start(done: @escaping () -> Void) {
        self.done = done
        guard let host = window.contentView else { show(); finish(); return }
        // The window's content goes into a container, with the launch above it.
        let container: LaunchContainerView
        if let c = host as? LaunchContainerView, let inner = c.subviews.first {
            container = c
            content = inner
        } else {
            container = LaunchContainerView(frame: host.frame)
            window.contentView = container
            container.embed(host)
            content = host
        }
        managesContent = !LaunchState.shared.contentHandlesReveal && mode != .reduced
        if managesContent, let content {
            content.wantsLayer = true
            content.layerUsesCoreImageFilters = true
        }
        let root = LaunchOverlayRoot(clock: clock, mode: mode)
        let ov = NSHostingView(rootView: root)
        ov.sizingOptions = []
        ov.safeAreaRegions = []
        ov.frame = container.bounds
        ov.autoresizingMask = [.width, .height]
        container.addSubview(ov, positioned: .above, relativeTo: nil)
        overlay = ov

        LaunchState.shared.revealed = false
        LaunchState.shared.playing = true
        apply(0)
        show()

        // Any click or key jumps to the end (and is not passed on to what is under the launch).
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] e in
            guard let self, !self.finished else { return e }
            self.skip()
            return e.window === self.window ? nil : e
        }
        let l = container.displayLink(target: self, selector: #selector(step(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func step(_ l: CADisplayLink) {
        guard !finished else { return }
        frames += 1
        // Let the window's first frames land before the clock starts, so setup never eats the opening.
        guard frames > 2 else { return }
        if startTime == nil { startTime = l.timestamp }
        let t = (l.targetTimestamp - startTime!) * speed
        clock.t = t
        apply(t)
        if t >= LaunchTimeline.total(mode) { finish() }
    }

    /// The content under the launch: blurred and low until the hand-off, then rising in, sharp.
    private func apply(_ t: Double) {
        let r = LaunchTimeline.reveal(t, mode)
        if r > 0, !LaunchState.shared.revealed { LaunchState.shared.revealed = true }
        guard managesContent, let layer = content?.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let blur = Double(LaunchTimeline.revealBlur) * (1 - r)
        if blur > 0.05, let f = CIFilter(name: "CIGaussianBlur") {
            f.setValue(blur, forKey: kCIInputRadiusKey)
            layer.filters = [f]
        } else {
            layer.filters = nil
        }
        layer.setAffineTransform(CGAffineTransform(translationX: 0, y: -LaunchTimeline.revealRise * CGFloat(1 - r)))
        CATransaction.commit()
    }

    private func skip() {
        guard !finished else { return }
        let ov = overlay
        finish(keepOverlay: true)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            ov?.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { ov?.removeFromSuperview() }
        })
    }

    private func finish(keepOverlay: Bool = false) {
        guard !finished else { return }
        finished = true
        link?.invalidate(); link = nil
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        clock.t = LaunchTimeline.total(mode)
        apply(LaunchTimeline.total(mode))
        if managesContent, let layer = content?.layer {
            layer.filters = nil
            layer.setAffineTransform(.identity)
        }
        if !keepOverlay { overlay?.removeFromSuperview() }
        overlay = nil
        LaunchState.shared.revealed = true
        LaunchState.shared.playing = false
        done?(); done = nil
    }
}
