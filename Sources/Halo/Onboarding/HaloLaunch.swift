import AppKit
import HaloCore

/// Launch-time wiring for the design layer: rehearsal stats, onboarding, extra menu items and debug flags.
///
/// Debug flags (for development and screenshots):
///   --demo             start the welcome script and simulate speech
///   --demo-points      start a talking-points list and simulate covering it
///   --demo-stop=SECS   stop the demo after SECS seconds (shows the rehearsal report)
///   --demo-pause=SECS  pause the demo after SECS seconds
///   --capture-visible  don't hide the overlay from screen capture
///   --fake-notch       pretend the main display has a MacBook notch
///   --onboarding       show onboarding even if already completed
///   --settings         open Settings at launch
///   --calibrate        enter drag-to-place calibration at launch
///   --report-demo      show a sample rehearsal report
///   --snapshot=DIR     render Halo's windows to PNGs (see DebugSnapshots)
@MainActor
enum HaloLaunch {
    private static var demo: DemoDriver?
    private static let menuTarget = MenuTarget()

    static func didFinishLaunching() {
        let recorder = RehearsalRecorder.shared
        recorder.register()
        recorder.onReport = { RehearsalReportWindow.show($0) }
        Practice.didFinishLaunching() // [Practice] practice on camera: session observer, menu items, --snapshot-practice=DIR
        addMenuItems()

        let args = DebugFlags.args
        func value(_ flag: String) -> Double? {
            CommandLine.arguments.first { $0.hasPrefix(flag + "=") }.flatMap { Double($0.dropFirst(flag.count + 1)) }
        }
        let isDebugRun = args.contains { $0.hasPrefix("--") }
        if args.contains("--onboarding") { OnboardingWindow.show() }
        // [Tour] Not straight away: the first-run tour comes first, then the mic onboarding only if it's still needed.
        else if !isDebugRun && !OnboardingWindow.isDone { TourController.shared.deferOnboarding() }
        if args.contains("--settings") { (NSApp.delegate as? AppDelegate)?.showSettings() }
        if args.contains("--report-demo") { RehearsalReportWindow.show(.sample) }
        if args.contains("--calibrate") { OverlayController.shared.beginCalibration() }
        DebugSnapshots.scheduleIfRequested()
        SecondarySnapshots.runIfRequested()
        if args.contains("--demo") || args.contains("--demo-points") {
            let d = DemoDriver(points: args.contains("--demo-points"))
            demo = d
            d.start(stopAfter: value("--demo-stop"), pauseAfter: value("--demo-pause"))
        }
    }

    private static func addMenuItems() {
        guard let appMenu = NSApp.mainMenu?.items.first?.submenu else { return }
        let idx = min(3, appMenu.numberOfItems)
        let calibrate = NSMenuItem(title: "Calibrate Prompter Position…", action: #selector(MenuTarget.calibrate), keyEquivalent: "")
        let report = NSMenuItem(title: "Last Rehearsal Report", action: #selector(MenuTarget.report), keyEquivalent: "")
        let welcome = NSMenuItem(title: "Welcome to Halo…", action: #selector(MenuTarget.onboarding), keyEquivalent: "")
        for i in [calibrate, report, welcome] { i.target = menuTarget }
        appMenu.insertItem(calibrate, at: idx)
        appMenu.insertItem(report, at: idx + 1)
        appMenu.insertItem(welcome, at: idx + 2)
        appMenu.insertItem(.separator(), at: idx + 3)
    }

    @MainActor
    final class MenuTarget: NSObject {
        @objc func calibrate() { OverlayController.shared.beginCalibration() }
        @objc func report() { RehearsalReportWindow.showLast() }
        @objc func onboarding() { OnboardingWindow.show() }
    }
}

/// Simulates a speaker reading through a script (or covering talking points) by feeding transcript updates
/// into the model exactly as the speech engine would.
@MainActor
final class DemoDriver {
    private let points: Bool
    private var timer: Timer?
    private var t: TimeInterval = 0
    private var wordIndex = 0
    private var segment: [String] = []
    private var pointIndex = 0

    init(points: Bool) { self.points = points }

    static let pointsDoc = ScriptDocument(title: "Open mic set", body: """
    - The landlord who only texts in capital letters
    - My mother learning to use voice notes
    - The gym I pay for and have been to twice
    - Why I don't trust self-checkout machines
    - Call back to the landlord
    """, mode: .points)

    func start(stopAfter: Double?, pauseAfter: Double?) {
        let model = AppModel.shared
        model.start(points ? Self.pointsDoc : ScriptDocument.welcome)
        let tick: TimeInterval = 60.0 / 150.0  // ~150 wpm
        timer = Timer.scheduledTimer(withTimeInterval: tick, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step(tick) }
        }
        if let stopAfter {
            DispatchQueue.main.asyncAfter(deadline: .now() + stopAfter) { [weak self] in
                self?.timer?.invalidate(); model.stop()
            }
        }
        if let pauseAfter {
            DispatchQueue.main.asyncAfter(deadline: .now() + pauseAfter) { [weak self] in
                self?.timer?.invalidate(); if !model.isPaused { model.togglePause() }
            }
        }
    }

    private func step(_ dt: TimeInterval) {
        let model = AppModel.shared
        guard model.isLive, !model.isPaused else { return }
        t += dt
        points ? stepPoints(model) : stepScript(model)
    }

    private func stepScript(_ model: AppModel) {
        let words = model.words
        guard wordIndex < words.count else { timer?.invalidate(); return }
        let w = words[wordIndex]
        segment.append(w.display)
        if wordIndex % 23 == 7 { segment.append("um") }   // a few fillers for the report
        wordIndex += 1
        let final = w.endsSentence
        model.handle(TranscriptUpdate(text: segment.joined(separator: " "), isFinal: final, time: t))
        if model.settings.followMode != .voice { model.jump(toWord: wordIndex) }
        if final { segment = [] }
    }

    private func stepPoints(_ model: AppModel) {
        // Speak a few words per tick; cover a point every ~4 s, skipping the third.
        let pts = Self.pointsDoc.points
        guard pointIndex < pts.count else { timer?.invalidate(); return }
        if Int(t * 10) % 40 < 4 {
            if pointIndex == 2 { pointIndex += 1 }
            guard pointIndex < pts.count else { return }
            model.handle(TranscriptUpdate(text: "so " + pts[pointIndex], isFinal: true, time: t))
            if model.settings.followMode != .voice { model.markPoint(pointIndex) }
            pointIndex += 1
        } else {
            let filler = ["and", "the", "thing", "is", "you", "know", "we", "saw", "that"]
            model.handle(TranscriptUpdate(text: filler[Int(t / 0.4) % filler.count], isFinal: true, time: t))
        }
    }
}
