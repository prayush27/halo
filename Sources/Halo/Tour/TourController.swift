import AppKit
import AVFoundation
import Combine
import SwiftUI
import HaloCore

// The first-run tour (DESIGN-v4 "First-run tour"): a spotlight over the real Home window that springs from the
// lens to the library, the stage, Go live and Practice. Each step advances when you do the thing (with a plain
// "Next" as the fallback); Esc skips. It runs once, after the first launch animation, and again from
// Help ▸ Replay tour. `TourLayer` (TourOverlay.swift) draws it; this object owns the steps and their side
// effects: the real notch saying "Hello.", the simulated go-live, the haptic on landing, the keyboard.

/// One step of the tour.
struct TourStep: Equatable {
    var stop: TourStop
    var text: String

    static let all: [TourStep] = [
        TourStep(stop: .lens, text: "Your script lives up here, right under your camera."),
        TourStep(stop: .library, text: "Everything you write is kept here."),
        TourStep(stop: .stage, text: "Type or paste anything. Halo follows your voice, not a timer."),
        TourStep(stop: .goLive, text: "Press ⌘↩ here, or ⌃⌥⌘P from any app."),
        TourStep(stop: .practice, text: "⌥⌘↩ films a run so you can watch yourself back."),
    ]
}

@MainActor
final class TourController: ObservableObject {
    static let shared = TourController()

    enum Phase: Equatable {
        case off
        /// Spotlighting `TourStep.all[index]`.
        case step(Int)
        /// The dim lifts, the lens blooms, "You're ready."
        case finishing
    }

    @Published private(set) var phase: Phase = .off
    /// The go-live step is running its four-second demo (the buttons step aside, the dim lightens).
    @Published private(set) var demoRunning = false
    /// The finish: 0...1 how far the bloom has risen; the "You're ready." line.
    @Published private(set) var bloom: CGFloat = 0
    @Published private(set) var readyShown = false
    /// The finish: the dim has started to lift.
    @Published private(set) var lifted = false
    /// Snapshots: no notch, no haptics, no keyboard, no timers.
    var snapshot = false

    static let doneKey = "halo.tour.done"
    static var isDone: Bool { UserDefaults.standard.bool(forKey: doneKey) }

    /// How long the go-live demo stays live (under 5 s, so no summary chin and no rehearsal report).
    static let demoSeconds: TimeInterval = 4.8
    /// How long the real notch shows "Hello." on the first step.
    static let greetingSeconds: TimeInterval = 1.6

    private var keyMonitor: Any?
    private var generation = 0
    private var liveSink: AnyCancellable?
    private var closeObserver: Any?
    /// Set when the launch deferred the mic onboarding to the end of the tour.
    private var onboardingDeferred = false

    var active: Bool { phase != .off }
    var step: TourStep? {
        if case .step(let i) = phase { return TourStep.all[i] }
        return nil
    }
    var index: Int? {
        if case .step(let i) = phase { return i }
        return nil
    }

    // MARK: Install

    /// Listen for the end of the launch: the very first one starts the tour. `--tour` forces it (debug runs).
    func install() {
        NotificationCenter.default.addObserver(forName: .haloLaunchFinished, object: nil, queue: .main) { note in
            let first = note.userInfo?["firstRun"] as? Bool ?? false
            MainActor.assumeIsolated {
                let me = TourController.shared
                if CommandLine.arguments.contains("--tour") || (first && !Self.isDone) {
                    // Let the window settle a beat after the launch hands off.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { MainActor.assumeIsolated { me.start() } }
                } else if me.onboardingDeferred {
                    me.onboardingDeferred = false
                    OnboardingWindow.show()
                }
            }
        }
    }

    /// The launch would show the mic onboarding window: hold it until the tour is over, and only show it then if
    /// the microphone still isn't allowed (the tour's go-live uses a simulated speaker, so it never asks).
    func deferOnboarding() { onboardingDeferred = true }

    // MARK: Flow

    /// Start (or restart) the tour from the lens. Shows the main window on Home first.
    func start() {
        guard !snapshot else { return }
        (NSApp.delegate as? AppDelegate)?.showEditor()
        MainNavigation.shared.showHome()
        EditorState.shared.search = ""
        if AppModel.shared.isLive { AppModel.shared.stop() }
        generation += 1
        installKeys()
        watchLive()
        bloom = 0
        readyShown = false
        lifted = false
        demoRunning = false
        go(to: 0)
        if CommandLine.arguments.contains("--tour-autoplay") { autoplay(generation) }
    }

    /// `--tour-autoplay` (with `--tour`): walk through every step on its own, going live on step 4, and log
    /// what happens, to check the flow end to end without a hand on the trackpad.
    private func autoplay(_ gen: Int) {
        func log(_ s: String) { print("[tour] \(s)"); fflush(stdout) }
        log("phase \(phase) greeting=\(OverlayState.shared.greeting ?? "-") overlay=\(OverlayController.shared.isVisible)")
        after(2.4, gen) { c in
            switch c.phase {
            case .step(let i) where TourStep.all[i].stop == .goLive && !c.demoRunning:
                c.goLiveDemo()
                log("go live: live=\(AppModel.shared.isLive) doc=\(AppModel.shared.liveDocument?.title ?? "-")")
                c.after(4.2, gen) { _ in log("live 4.2 s in: position=\(AppModel.shared.position)/\(AppModel.shared.words.count) follow=\(AppModel.shared.settings.followMode) level=\(AppModel.shared.inputLevel)") }
                c.after(Self.demoSeconds + 0.4, c.generation) { c in
                    log("after demo: live=\(AppModel.shared.isLive) windows=\(NSApp.windows.filter { $0.isVisible }.map { $0.title }) phase=\(c.phase)")
                    c.autoplay(gen)
                }
            case .step:
                c.next()
                c.autoplay(gen)
            default:
                break
            }
        }
    }

    func next() {
        guard case .step(let i) = phase, !demoRunning else { return }
        if i + 1 < TourStep.all.count { go(to: i + 1) } else { finish() }
    }

    /// The user clicked inside the spotlight: do what that target does, the tour's way.
    func targetTapped() {
        guard let step, !demoRunning else { return }
        switch step.stop {
        case .goLive: goLiveDemo()
        default: next()
        }
    }

    func skip() {
        guard active else { return }
        stopDemo()
        complete()
        withAnimation(.easeOut(duration: 0.25)) { phase = .off }
        afterTour()
    }

    private func go(to i: Int) {
        withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) { phase = .step(i) }
        let gen = generation
        // The hole lands ~0.35 s into its spring: a detent under the finger as it does.
        after(0.32, gen) { _ in NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        if TourStep.all[i].stop == .lens { after(0.45, gen) { $0.greet("Hello.", for: Self.greetingSeconds) } }
    }

    private func finish() {
        guard !snapshot else { return }
        complete()
        let gen = generation
        withAnimation(.easeOut(duration: 0.7)) { phase = .finishing }
        withAnimation(.easeOut(duration: 0.55)) { bloom = 1 }
        after(0.25, gen) { c in
            withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { c.readyShown = true }
            c.greet("You're ready.", for: 1.2)
        }
        after(1.45, gen) { c in
            withAnimation(.easeInOut(duration: 0.5)) { c.readyShown = false }
            withAnimation(.easeOut(duration: 0.8)) { c.lifted = true }
            withAnimation(.easeOut(duration: 1.0)) { c.bloom = 0 }
        }
        after(2.4, gen) { c in
            c.phase = .off
            c.afterTour()
        }
    }

    private func complete() {
        generation += 1
        UserDefaults.standard.set(true, forKey: Self.doneKey)
        removeKeys()
        liveSink = nil
        if let o = closeObserver { NotificationCenter.default.removeObserver(o); closeObserver = nil }
    }

    /// After the tour: the mic onboarding, only if the launch held it back and the mic isn't allowed yet.
    private func afterTour() {
        guard onboardingDeferred else { return }
        onboardingDeferred = false
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            UserDefaults.standard.set(true, forKey: OnboardingWindow.doneKey)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { MainActor.assumeIsolated { OnboardingWindow.show() } }
        }
    }

    // MARK: The real notch

    /// Open the real prompter under the camera with one line, without a session or the microphone.
    private func greet(_ text: String, for seconds: TimeInterval) {
        guard !snapshot, !AppModel.shared.isLive else { return }
        let overlay = OverlayController.shared
        let state = OverlayState.shared
        state.greeting = text
        overlay.show()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            MainActor.assumeIsolated {
                guard state.greeting == text, !AppModel.shared.isLive else { return }
                overlay.hide()
                // Keep the words while the shape tucks back in, then let go of them.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    MainActor.assumeIsolated { if state.greeting == text { state.greeting = nil } }
                }
            }
        }
    }

    // MARK: Go live (step 4)

    /// Really go live with the selected script (or the welcome script) for a few seconds, read by the simulated
    /// speaker so nothing asks for the microphone, then stop without the rehearsal report.
    func goLiveDemo() {
        guard step?.stop == .goLive, !demoRunning, !snapshot else { return }
        let m = AppModel.shared
        let usable: (ScriptDocument) -> Bool = { $0.mode == .script && !ScriptStats($0, wpm: m.deskWPM).isEmpty }
        let doc = m.selectedDocument.flatMap { usable($0) ? $0 : nil } ?? ScriptDocument.welcome
        let progress = ReadingProgress.shared[doc.id]
        clearGreeting()
        demoRunning = true
        let recorder = RehearsalRecorder.shared
        let report = recorder.onReport
        recorder.onReport = nil
        m.simulateNextStart = true
        m.start(doc)
        let gen = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.demoSeconds) { [weak self] in
            MainActor.assumeIsolated {
                if m.isLive, m.liveDocument?.id == doc.id { m.stop() }
                // The demo isn't a reading: put the script's place back where it was.
                ReadingProgress.shared.set(progress, for: doc.id)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    MainActor.assumeIsolated { recorder.onReport = recorder.onReport ?? report }
                }
                guard let self, gen == self.generation else { return }
                self.demoRunning = false
                if self.step?.stop == .goLive { self.next() }
            }
        }
    }

    private func stopDemo() {
        guard demoRunning else { return }
        demoRunning = false
        if AppModel.shared.isLive { AppModel.shared.stop() }
    }

    private func clearGreeting() {
        if OverlayState.shared.greeting != nil, !AppModel.shared.isLive {
            OverlayController.shared.hide()
        }
        OverlayState.shared.greeting = nil
    }

    /// Going live another way during the tour (⌃⌥⌘P from anywhere): on the go-live step that counts as doing
    /// the thing; give it the same few seconds, then carry on.
    private func watchLive() {
        liveSink = AppModel.shared.$isLive.removeDuplicates().dropFirst().sink { [weak self] live in
            MainActor.assumeIsolated {
                guard let self, live, !self.demoRunning, self.step?.stop == .goLive else { return }
                self.demoRunning = true
                let gen = self.generation
                self.after(Self.demoSeconds, gen) { c in
                    if AppModel.shared.isLive { AppModel.shared.stop() }
                    c.demoRunning = false
                    c.next()
                }
            }
        }
        if let o = closeObserver { NotificationCenter.default.removeObserver(o) }
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: MainWindow.window,
                                                               queue: .main) { _ in
            MainActor.assumeIsolated { TourController.shared.skip() }
        }
    }

    // MARK: Keyboard

    /// While the tour is up it owns the main window's keyboard: Esc skips, Return or → is Next, ⌘↩ goes live on
    /// the go-live step, ⌥⌘↩ is "done" on the practice step. Everything else waits (⌘Q, ⌘H, ⌘M still work).
    private func installKeys() {
        removeKeys()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            nonisolated(unsafe) let e = event
            let swallowed = MainActor.assumeIsolated { TourController.shared.handle(e) }
            return swallowed ? nil : event
        }
    }

    private func removeKeys() {
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
    }

    /// True when the tour swallowed the key.
    private func handle(_ e: NSEvent) -> Bool {
        guard active, e.window == nil || e.window === MainWindow.window else { return false }
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        let isReturn = e.keyCode == 36 || e.keyCode == 76
        if e.keyCode == 53 { skip(); return true }
        guard case .step = phase else { return true }
        if isReturn && mods == .command {
            if step?.stop == .goLive { goLiveDemo() }
            return true
        }
        if isReturn && mods == [.command, .option] {
            if step?.stop == .practice { next() }
            return true
        }
        if mods.isEmpty && (isReturn || e.keyCode == 124 || e.keyCode == 49) { next(); return true }
        if mods == .command, let c = e.charactersIgnoringModifiers?.lowercased(), ["q", "h", "m", "w"].contains(c) {
            return false
        }
        return true
    }

    // MARK: Snapshots

    /// Snapshots: show step `i` (or the finish, `nil`) without side effects.
    func showForSnapshot(_ i: Int?) {
        snapshot = true
        if let i {
            phase = .step(i); bloom = 0; readyShown = false; lifted = false
        } else {
            phase = .finishing; bloom = 0.85; readyShown = true; lifted = false
        }
    }

    // MARK: Helpers

    private func after(_ delay: TimeInterval, _ gen: Int, _ body: @escaping @MainActor (TourController) -> Void) {
        guard !snapshot else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == gen else { return }
                body(self)
            }
        }
    }
}
