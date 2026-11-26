import AppKit
import SwiftUI
import HaloCore

/// The opening animation (DESIGN-v2 §7.1): a ring of light around the camera, the notch growing into the
/// prompter and speaking your last script's first words, then blooming into the Home window. Every cold
/// launch; not on reopen, not on `--` debug runs (unless `--launch-animation`), not when the
/// "halo.playOpeningAnimation" default is false. Any click or key skips it. Reduce Motion: a 0.25 s fade.
///
/// AppDelegate calls `LaunchSequence.run { showEditor() }` in place of showing the main window; `show` is
/// called once, at the hand-off, with the main window (`MainWindow.make()`) already at its final frame.
@MainActor
enum LaunchSequence {
    static let defaultsKey = "halo.playOpeningAnimation"
    private static var current: LaunchController?

    static var shouldPlay: Bool {
        let args = CommandLine.arguments
        if args.contains("--launch-animation") { return true }
        if args.dropFirst().contains(where: { $0.hasPrefix("--") }) { return false }
        return settingsAllowsAnimation && (UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true)
    }

    /// Settings ▸ "Play opening animation" (`HaloSettings.playOpeningAnimation`, owned by Settings/Onboarding).
    /// Read by name so this compiles before and after that field lands; once it has, this can become
    /// `AppModel.shared.settings.playOpeningAnimation`.
    private static var settingsAllowsAnimation: Bool {
        Mirror(reflecting: AppModel.shared.settings).children
            .first { $0.label == "playOpeningAnimation" }?.value as? Bool ?? true
    }

    static func run(show: @escaping () -> Void) {
        let window = MainWindow.make()
        guard shouldPlay, let screen = window.screen ?? NSScreen.main else { show(); return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            window.alphaValue = 0
            show()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                window.animator().alphaValue = 1
            }
            return
        }
        let c = LaunchController(main: window, screen: screen, show: show)
        current = c
        c.start { current = nil }
    }
}

/// Wall-clock for the timeline, started on the first frame actually drawn (so setup never eats the start).
@MainActor
final class LaunchClock {
    private var start: Date?
    var speed: Double = 1
    func t(at date: Date) -> Double {
        if start == nil { start = date }
        return date.timeIntervalSince(start!) * speed
    }
    var now: Double { start.map { Date().timeIntervalSince($0) * speed } ?? 0 }
    var started: Bool { start != nil }
}

private final class LaunchWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class LaunchController {
    private let main: NSWindow
    private let screen: NSScreen
    private let show: () -> Void
    private let window: LaunchWindow
    private let clock = LaunchClock()
    private var timer: Timer?
    private var monitor: Any?
    private var handedOff = false
    private var finished = false
    private var done: (() -> Void)?

    init(main: NSWindow, screen: NSScreen, show: @escaping () -> Void) {
        self.main = main
        self.screen = screen
        self.show = show
        window = LaunchWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.setFrame(screen.frame, display: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        window.sharingType = .none
        window.ignoresMouseEvents = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        if let s = CommandLine.arguments.first(where: { $0.hasPrefix("--launch-speed=") }).flatMap({ Double($0.dropFirst(15)) }) {
            clock.speed = max(0.05, s)
        }
    }

    static func geometry(main: NSWindow, screen: NSScreen) -> LaunchGeometry {
        let sf = screen.frame
        func toView(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX - sf.minX, y: sf.maxY - r.maxY, width: r.width, height: r.height)
        }
        let menuBar = max(24, sf.maxY - screen.visibleFrame.maxY)
        var buttons: [CGRect] = []
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let b = main.standardWindowButton(kind), let sv = b.superview else { continue }
            let inWin = sv.convert(b.frame, to: nil)              // window coords, bottom-left origin
            buttons.append(CGRect(x: inWin.minX, y: main.frame.height - inWin.maxY, width: inWin.width, height: inWin.height))
        }
        return LaunchGeometry(size: sf.size, notch: CameraAnchor.notchRect(screen).map(toView), menuBar: menuBar,
                              window: toView(main.frame), buttons: buttons)
    }

    static func openingWords() -> String {
        let store = HomeStore.shared
        guard let d = store.continueDoc else { return "Hello." }
        let w = store.summary(d).openingWords()
        return w.isEmpty ? "Hello." : w
    }

    func start(done: @escaping () -> Void) {
        self.done = done
        let geo = Self.geometry(main: main, screen: screen)
        let words = Self.openingWords()
        let clock = self.clock
        let root = TimelineView(.animation) { ctx in
            LaunchCanvas(t: clock.t(at: ctx.date), geo: geo, words: words) {
                HomeView(interactive: false)
            }
        }
        .environmentObject(AppModel.shared)
        .environment(\.haloSnapshot, true)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        host.safeAreaRegions = []
        window.contentView = host
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)

        // Skip on any click or key.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] e in
            guard let self, !self.finished else { return e }
            self.skip()
            return e.window === self.window ? nil : e
        }
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard clock.started else { return }
        let t = clock.now
        if t >= LaunchCurves.handoff, !handedOff { handOff(alphaFade: 0.2) }
        if t >= LaunchTimeline.total + 0.02 { finish() }
    }

    /// The real window goes in behind the launch layer at exactly the same frame.
    private func handOff(alphaFade: Double) {
        guard !handedOff else { return }
        handedOff = true
        // Onboarding (first run) stays in front of the main window.
        let front = NSApp.windows.first { $0.isVisible && $0 !== main && $0 !== window && $0.level == .normal && $0.styleMask.contains(.titled) }
        main.alphaValue = alphaFade > 0 ? 0 : 1
        show()
        if let front { main.order(.below, relativeTo: front.windowNumber); front.makeKeyAndOrderFront(nil) }
        if alphaFade > 0 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = alphaFade
                main.animator().alphaValue = 1
            }
        }
    }

    private func skip() {
        guard !finished else { return }
        if !handedOff { handOff(alphaFade: 0) }
        main.alphaValue = 1
        finished = true
        cleanUpMonitors()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.close() }
        })
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        if !handedOff { handOff(alphaFade: 0) }
        main.alphaValue = 1
        cleanUpMonitors()
        close()
    }

    private func cleanUpMonitors() {
        timer?.invalidate(); timer = nil
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }

    private func close() {
        window.orderOut(nil)
        window.contentView = nil
        if main.isVisible, NSApp.keyWindow == nil || NSApp.keyWindow === window { main.makeKey() }
        done?(); done = nil
    }
}
