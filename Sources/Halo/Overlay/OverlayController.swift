import AppKit
import SwiftUI

/// A borderless, non-activating panel that hangs from the top of the screen like an extension of the notch.
final class PrompterPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        // Above the menu bar so it can sit right under the camera, and over fullscreen apps.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        becomesKeyOnlyIfNeeded = true
        acceptsMouseMovedEvents = true
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Debug switches (command-line flags) used for development and screenshots.
enum DebugFlags {
    static let args = Set(CommandLine.arguments)
    /// Keep the overlay visible to screen capture regardless of settings (for screenshots).
    static let captureVisible = args.contains("--capture-visible")
    /// Pretend the screen has a MacBook notch (for developing on displays without one).
    static let fakeNotch = args.contains("--fake-notch")
    /// The go-live count-in. Skipped for the simulated demo and the README recorder (the simulated speaker
    /// starts at once) unless `--count-in` forces it; `--no-count-in` always skips it.
    static let countIn: Bool = {
        if args.contains("--no-count-in") { return false }
        if args.contains("--count-in") { return true }
        return !args.contains("--demo") && !CommandLine.arguments.contains { $0.hasPrefix("--record-demo=") }
    }()
}

/// Geometry of the camera area on a screen.
struct CameraAnchor {
    let screen: NSScreen
    /// Rect of the notch in screen coordinates, if the display has one.
    let notch: CGRect?
    /// Horizontal center the prompter should align to.
    var centerX: CGFloat
    /// Y (screen coords, bottom-left origin) of the top edge the prompter hangs from.
    var top: CGFloat

    static func notchRect(_ screen: NSScreen) -> CGRect? {
        let f = screen.frame
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return CGRect(x: f.minX + left.maxX, y: f.maxY - screen.safeAreaInsets.top,
                          width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
        }
        if DebugFlags.fakeNotch, screen == NSScreen.screens.first {
            return CGRect(x: f.midX - 100, y: f.maxY - 32, width: 200, height: 32)
        }
        return nil
    }

    static func `for`(_ screen: NSScreen, placement: Placement) -> CameraAnchor {
        let f = screen.frame
        let notch = notchRect(screen)
        let cx = (notch?.midX ?? f.midX) + placement.dx
        return CameraAnchor(screen: screen, notch: placement.dy > 2 ? nil : notch, centerX: cx, top: f.maxY - placement.dy)
    }
}

/// Objective-C target for a display link (the controller itself isn't an NSObject).
final class DisplayLinkTarget: NSObject {
    private let body: @MainActor () -> Void
    init(_ body: @escaping @MainActor () -> Void) { self.body = body }
    @objc func fire() { MainActor.assumeIsolated { body() } }
}

/// View-facing overlay state (separate from AppModel so the overlay can animate on its own).
@MainActor
final class OverlayState: ObservableObject {
    static let shared = OverlayState()
    /// Shape grown out of the notch (true) or tucked into it (false). The target; `grow` is where it is.
    @Published var expanded = false
    @Published var metrics = PrompterMetrics(settings: .default, notch: .zero, floating: false)
    /// Drag-to-place mode.
    @Published var calibrating = false
    @Published var screenName = ""
    /// Script text is on screen (false while the shape grows and counts in).
    @Published var textShown = true
    /// Count-in running: the shape is out, the tally isn't lit yet.
    @Published var countingIn = false
    /// Morph progress on the notch spring: 0 = tucked into the notch, 1 = the full prompter (overshoots ~3%).
    @Published var grow: CGFloat = 0
    /// End-summary chin progress (0 = none, 1 = open).
    @Published var chin: CGFloat = 0
    /// Extra depth pushed into the lower edge by a count-in tick (points).
    @Published var pulse: CGFloat = 0
    /// End summary ("3:42 · 138 wpm") shown in a short chin under the notch after the shape retracts.
    @Published var summary: String?
    /// A short line shown in the prompter without a live session (the first-run tour's "Hello."). Set it, then
    /// `show()`; `hide()` and clear it once the panel is gone.
    @Published var greeting: String?
}

/// A damped spring stepped by hand, so every frame of a notch morph is real view state (what you see on screen
/// is what snapshots and the README recorder capture) and the spring is exactly the spec's.
struct MorphSpring {
    var value: Double = 0
    var velocity: Double = 0
    var target: Double = 0
    var response: Double = 0.42
    var damping: Double = 0.8

    mutating func retarget(_ t: Double, response: Double, damping: Double) {
        target = t
        // Reduce Motion: a short, critically damped settle instead of a bounce.
        if NotchMotion.reduceMotion { self.response = 0.2; self.damping = 1 } else { self.response = response; self.damping = damping }
    }

    mutating func step(_ dt: Double) {
        let w = 2 * Double.pi / response, k = w * w, c = 2 * damping * w
        var t = dt
        while t > 0 {
            let h = min(t, 1.0 / 480)
            velocity += (-k * (value - target) - c * velocity) * h
            value += velocity * h
            t -= h
        }
        if settled { value = target; velocity = 0 }
    }

    var settled: Bool { abs(value - target) < 0.0008 * max(1, abs(target)) && abs(velocity) < 0.004 * max(1, abs(target)) }
}

@MainActor
final class OverlayController {
    static let shared = OverlayController()

    private let panel = PrompterPanel()
    private var observers: [NSObjectProtocol] = []
    private var hideGeneration = 0
    /// The panel is showing a live session (so hiding it ends one).
    private var sessionShown = false
    /// Placement being dragged during calibration (committed on Done).
    private var draft: Placement?
    private var dragStart: (mouse: CGPoint, placement: Placement)?

    // The morph springs and their clock.
    private var grow = MorphSpring()
    private var chin = MorphSpring()
    private var pulse = MorphSpring()
    /// Display-synced clock for the morph (vsync'd to the prompter's screen, so no dropped or doubled frames).
    private var clock: CADisplayLink?
    private lazy var clockTarget = DisplayLinkTarget { [weak self] in self?.stepClock() }
    private var lastTick: CFTimeInterval = 0

    let state = OverlayState.shared

    private init() {
        let host = NSHostingView(rootView: PrompterView().environmentObject(AppModel.shared))
        host.sizingOptions = []
        panel.contentView = host
        applySharing()
        AppModel.shared.onSettingsChanged = { [weak self] in self?.applySharing(); self?.layout() }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.layout() }
            })
    }

    var window: NSWindow { panel }
    var isVisible: Bool { panel.isVisible }

    /// Grow out of the notch. For a live session: shape first (notch spring), then three haptic ticks that
    /// each pulse the lower edge, then the text arrives (80 ms lag, rising). Calibration skips the count-in.
    func show() {
        hideGeneration += 1
        let gen = hideGeneration
        // A live session stays a session even if it's shown for calibration (so stopping it still shows the
        // summary); calibrating on its own never counts in.
        let live = AppModel.shared.isLive
        sessionShown = live
        layout()
        let countIn = live && !state.calibrating && DebugFlags.countIn
        state.countingIn = countIn
        state.textShown = !countIn
        state.expanded = true
        if state.summary != nil { state.summary = nil }
        chin = MorphSpring()
        panel.orderFrontRegardless()
        if let v = panel.contentView { FrameProbe.shared.attach(to: v) }
        grow.retarget(1, response: NotchMotion.openResponse, damping: NotchMotion.openDamping)
        startClock()
        guard countIn else { return }
        let first = 0.5
        for i in 0..<NotchMotion.tickCount {
            after(first + Double(i) * NotchMotion.tickInterval, gen) { $0.tick() }
        }
        after(first + Double(NotchMotion.tickCount - 1) * NotchMotion.tickInterval + 0.3, gen) { c in
            c.state.countingIn = false; c.state.textShown = true
        }
    }

    /// Run `body` after `delay` unless a later show/hide superseded generation `gen`.
    private func after(_ delay: TimeInterval, _ gen: Int, _ body: @escaping @MainActor (OverlayController) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.hideGeneration == gen else { return }
                body(self)
            }
        }
    }

    /// One count-in tick: a trackpad detent and a push of the lower edge.
    private func tick() {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        guard !NotchMotion.reduceMotion else { return }
        pulse.retarget(Double(NotchMotion.tickPulse), response: 0.14, damping: 0.8)
        startClock()
        after(0.09, hideGeneration) { c in
            c.pulse.retarget(0, response: 0.3, damping: 0.5)
            c.startClock()
        }
    }

    /// Retract into the notch. After a live session, the notch then grows a short chin with the run time and
    /// pace for a few seconds before it's gone.
    func hide() {
        if state.calibrating { return }
        hideGeneration += 1
        let gen = hideGeneration
        let summary = sessionShown ? Self.summaryText() : nil
        sessionShown = false
        state.countingIn = false
        state.expanded = false
        grow.retarget(0, response: NotchMotion.closeResponse, damping: NotchMotion.closeDamping)
        pulse.retarget(0, response: 0.3, damping: 1)
        startClock()
        guard let summary else {
            after(0.42, gen) { $0.panel.orderOut(nil) }
            return
        }
        after(0.34, gen) { c in
            c.state.summary = summary
            c.chin.retarget(1, response: NotchMotion.openResponse, damping: NotchMotion.openDamping)
            c.startClock()
        }
        after(0.34 + NotchMotion.summaryHold, gen) { c in
            c.chin.retarget(0, response: NotchMotion.closeResponse, damping: NotchMotion.closeDamping)
            c.startClock()
        }
        after(0.34 + NotchMotion.summaryHold + 0.5, gen) { c in
            c.panel.orderOut(nil)
            c.state.summary = nil
        }
    }

    private func startClock() {
        guard clock == nil, let view = panel.contentView else { return }
        lastTick = CACurrentMediaTime()
        let link = view.displayLink(target: clockTarget, selector: #selector(DisplayLinkTarget.fire))
        link.preferredFrameRateRange = PrompterTuning.frameRate
        link.add(to: .main, forMode: .common)
        clock = link
    }

    private func stepClock() {
        let now = CACurrentMediaTime()
        let dt = min(0.05, max(0.001, now - lastTick))
        lastTick = now
        grow.step(dt); chin.step(dt); pulse.step(dt)
        let g = CGFloat(grow.value), c = CGFloat(chin.value), p = CGFloat(pulse.value)
        if state.grow != g { state.grow = g }
        if state.chin != c { state.chin = c }
        if state.pulse != p { state.pulse = p }
        if grow.settled && chin.settled && pulse.settled { clock?.invalidate(); clock = nil }
    }

    /// "3:42 · 138 wpm" for the session that just ended (wpm only when the rehearsal recorder measured one).
    static func summaryText() -> String? {
        let model = AppModel.shared
        guard model.elapsed >= 5 else { return nil }
        let time = NotchType.clock(model.elapsed)
        if let r = RehearsalRecorder.shared.lastReport, abs(r.date.timeIntervalSinceNow) < 3, r.averageWPM > 20 {
            return "\(time) · \(Int(r.averageWPM.rounded())) wpm"
        }
        return time
    }

    /// Hidden from screen sharing / recording. macOS honors this for most capture paths, but Apple does not
    /// guarantee it — the in-app self-test verifies it on the user's machine.
    func applySharing() {
        let hide = AppModel.shared.settings.hideFromScreenShare && !DebugFlags.captureVisible
        panel.sharingType = hide ? .none : .readOnly
    }

    /// Screen the prompter should appear on: the chosen display if connected; otherwise the display with the
    /// built-in camera (notch, then built-in panel); otherwise the menu-bar display. Never "whichever is key".
    func targetScreen() -> NSScreen {
        let s = AppModel.shared.settings
        let screens = NSScreen.screens
        if let id = s.displayID, let screen = screens.first(where: { $0.displayID == id }) { return screen }
        if let notched = screens.first(where: { CameraAnchor.notchRect($0) != nil }) { return notched }
        if let builtIn = screens.first(where: { $0.isBuiltIn }) { return builtIn }
        return screens.first ?? NSScreen.main ?? panel.screen ?? NSScreen()
    }

    func layout() {
        // Mid-reconfiguration (lid closing, display unplugged) there can briefly be no screen at all.
        guard !NSScreen.screens.isEmpty else { return }
        let model = AppModel.shared
        let s = model.settings
        let screen = targetScreen()
        let placement = draft ?? s.placements[screen.uuidString] ?? Placement()
        let anchor = CameraAnchor.for(screen, placement: placement)
        let metrics = PrompterMetrics(settings: s, notch: anchor.notch?.size ?? .zero, floating: placement.dy > 2)
        let size = metrics.panelSize
        let frame = CGRect(x: (anchor.centerX - size.width / 2).rounded(), y: anchor.top - size.height,
                           width: size.width, height: size.height)
        if metrics != state.metrics { state.metrics = metrics }
        state.screenName = screen.localizedName
        panel.setFrame(frame, display: true)
        let notchH = anchor.notch?.height ?? 0
        if model.notchHeight != notchH { model.notchHeight = notchH }
    }

    // MARK: Calibration

    /// Show the prompter in drag-to-place mode on the target display.
    func beginCalibration() {
        let screen = targetScreen()
        draft = AppModel.shared.settings.placements[screen.uuidString] ?? Placement()
        state.calibrating = true
        // Already up for a live session: just re-lay it out in place; don't replay the entrance.
        if panel.isVisible && sessionShown { layout() } else { show() }
    }

    func calibrationDragChanged() {
        guard let draft else { return }
        let mouse = NSEvent.mouseLocation
        if dragStart == nil { dragStart = (mouse, draft) }
        guard let start = dragStart else { return }
        var p = start.placement
        p.dx = (start.placement.dx + (mouse.x - start.mouse.x)).rounded()
        p.dy = max(0, (start.placement.dy - (mouse.y - start.mouse.y)).rounded())
        if p.dy < 8 { p.dy = 0 }                 // snap back to the top edge
        if abs(p.dx) < 6 { p.dx = 0 }            // snap to the notch / screen centre
        self.draft = p
        layout()
    }

    func calibrationDragEnded() { dragStart = nil }

    func resetCalibration() { draft = Placement(); layout() }

    func endCalibration(save: Bool) {
        let screen = targetScreen()
        if save, let draft { AppModel.shared.settings.placements[screen.uuidString] = draft }
        draft = nil
        dragStart = nil
        state.calibrating = false
        layout()
        if !AppModel.shared.isLive { hide() }
    }
}

extension NSScreen {
    var displayID: UInt32? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
    var uuidString: String {
        guard let id = displayID, let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return localizedName }
        return CFUUIDCreateString(nil, uuid) as String
    }
    var isBuiltIn: Bool { displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false }
    var hasNotch: Bool { CameraAnchor.notchRect(self) != nil }
}
