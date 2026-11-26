import AppKit
import AVFoundation
import Carbon.HIToolbox
import SwiftUI
import HaloCore

// Onboarding (DESIGN-v2 §7.5). One 780×480 window, four short steps. The real prompter hangs from the top
// centre of the window, exactly as it hangs from the notch, and is the illustration in every step:
//   1  Intro       the gold word walks the first line on its own
//   2  Microphone  permission in context, then a live dot meter from the real mic
//   3  Try it      read the sample out loud; the gold word follows your voice (real speech engine + ScriptTracker)
//   4  Hidden      the invisibility check runs inline; the prompter folds back into the notch and the ring lights
// ⎋ skips at any time, ↩ takes the obvious next step, ⌘[ goes back, Space nudges in the steady-pace fallback.

@MainActor
enum OnboardingWindow {
    private static var window: NSWindow?
    private static var model: OnboardingModel?
    private static var keyMonitor: Any?
    private static let delegate = WindowDelegate()
    static let doneKey = "halo.onboarding.done"
    static var isDone: Bool { UserDefaults.standard.bool(forKey: doneKey) }
    static let size = CGSize(width: 780, height: 480)

    static func show() {
        if window == nil {
            let m = OnboardingModel(live: true)
            m.onFinish = { finish() }
            model = m
            let w = makeWindow(rootView: OnboardingView(model: m))
            w.delegate = delegate
            window = w
            installKeys()
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        model?.begin()
    }

    /// Shared with the snapshot renderer so pictures match the real window exactly.
    static func makeWindow<V: View>(rootView: V) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.title = "Halo"
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.backgroundColor = HaloColor.canvasNS
        w.standardWindowButton(.zoomButton)?.isEnabled = false
        w.haloSetContent(rootView, size: size)
        w.center()
        return w
    }

    private static func installKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard let w = window, e.window === w, let m = model else { return e }
            let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            switch Int(e.keyCode) {
            case kVK_Escape: m.skip(); return nil
            case kVK_Return, kVK_ANSI_KeypadEnter: m.primary(); return nil
            case kVK_Space where mods.isEmpty: m.nudge(); return nil
            case kVK_ANSI_LeftBracket where mods.contains(.command): m.back(); return nil
            default: return e
            }
        }
    }

    static func finish() {
        UserDefaults.standard.set(true, forKey: doneKey)
        teardown()
        window?.close()
        (NSApp.delegate as? AppDelegate)?.showEditor()
    }

    fileprivate static func teardown() {
        model?.stopAudio()
        if let k = keyMonitor { NSEvent.removeMonitor(k); keyMonitor = nil }
        model = nil
        window?.contentView = nil
        window = nil
    }

    private final class WindowDelegate: NSObject, NSWindowDelegate {
        func windowWillClose(_ notification: Notification) {
            MainActor.assumeIsolated {
                guard OnboardingWindow.window != nil else { return }
                UserDefaults.standard.set(true, forKey: OnboardingWindow.doneKey)
                OnboardingWindow.teardown()
            }
        }
    }
}

// MARK: - Model

@MainActor
final class OnboardingModel: ObservableObject {
    enum Step: Int, CaseIterable {
        case intro, microphone, tryIt, hidden
    }
    enum Ear: Equatable {
        /// Mic not asked yet.
        case idle
        /// Waiting for the system prompt.
        case asking
        /// Meter running from the mic.
        case metering
        /// Speech engine starting (first run may download the on-device model).
        case warming
        /// Speech engine following you.
        case following
        /// No mic or no speech: steady pace + Space.
        case steady(reason: String)
        case denied
    }
    enum Check: Equatable {
        /// Not run: Screen Recording permission hasn't been given yet, so we ask before running.
        case notRun
        case running
        case done(InvisibilityResult.Verdict, hideOn: Bool)
    }

    /// The sample you read in step 3. One line per paragraph so each is its own block on the prompter.
    static let lines = ["Thanks for having me tonight.",
                        "I'm reading this, and you'd never know.",
                        "Halo keeps my place while I look at you."]
    static let script = lines.joined(separator: "\n\n")

    @Published var step: Step = .intro
    @Published var forward = true
    @Published var dropped = false
    @Published var expanded = true
    @Published var ear: Ear = .idle
    @Published var level: Float = 0
    @Published var levelOK = false
    @Published var position = 0
    @Published var elapsed: TimeInterval = 0
    @Published var status: String?
    @Published var check: Check = .notRun

    let words: [ScriptWord] = TextNormalizer.tokenize(OnboardingModel.script)
    var onFinish: (() -> Void)?

    private let live: Bool
    private var tracker = ScriptTracker(script: OnboardingModel.script)
    private var capture: MicrophoneCapture?
    private var engine: SpeechEngine?
    private var timers: [Timer] = []
    private var aboveSince: Date?
    private var began = false
    private var advancing = false

    init(live: Bool) { self.live = live }

    var micName: String { AVCaptureDevice.default(for: .audio)?.localizedName ?? "Default microphone" }

    /// Index of the last word of each line.
    var lineEnds: [Int] {
        var ends: [Int] = []
        for (i, w) in words.enumerated() where i + 1 == words.count || words[i + 1].paragraph != w.paragraph { ends.append(i) }
        return ends
    }
    var linesDone: Int { lineEnds.filter { position > $0 }.count }
    var finishedReading: Bool { position >= words.count }

    // MARK: Flow

    func begin() {
        guard live, !began else { return }
        began = true
        if HaloMotion.reduceMotion { dropped = true }
        else { after(0.3) { withAnimation(HaloMotion.settle) { self.dropped = true } } }
        // Let the gold word walk the first line once, so the prompter is visibly alive.
        after(1.2) { self.walkFirstLine() }
    }

    private func walkFirstLine() {
        guard step == .intro else { return }
        let end = lineEnds.first ?? 0
        guard position <= end else { return }
        position += 1
        if position <= end { after(0.42) { self.walkFirstLine() } }
    }

    func go(_ s: Step) {
        guard s != step else { return }
        forward = s.rawValue > step.rawValue
        let leaving = step
        withAnimation(HaloMotion.respecting(HaloMotion.stage) ?? .easeOut(duration: 0.15)) { step = s }
        exit(leaving)
        enter(s)
    }

    private func exit(_ s: Step) {
        switch s {
        case .microphone: stopCapture()
        case .tryIt: stopEngine(); timers.forEach { $0.invalidate() }; timers = []
        case .hidden: withAnimation(HaloMotion.respecting(HaloMotion.settle)) { expanded = true }
        default: break
        }
    }

    private func enter(_ s: Step) {
        switch s {
        case .intro:
            position = 0
        case .microphone:
            position = 0; levelOK = false; aboveSince = nil
            let st = AVCaptureDevice.authorizationStatus(for: .audio)
            if st == .authorized { startCapture() } else if st == .denied || st == .restricted { ear = .denied } else { ear = .idle }
        case .tryIt:
            tracker = ScriptTracker(script: Self.script)
            position = 0; advancing = false; elapsed = 0
            startFollowing()
            startClock()
        case .hidden:
            withAnimation(HaloMotion.respecting(HaloMotion.settle)) { expanded = false }
            if live, InvisibilityCheck.hasPermission { runCheck() }
        }
    }

    /// ↩: the obvious next step.
    func primary() {
        switch step {
        case .intro: go(.microphone)
        case .microphone:
            switch ear {
            case .idle: askForMic()
            case .asking: break
            case .denied: steadyInstead()
            default: go(.tryIt)
            }
        case .tryIt: go(.hidden)
        case .hidden: if check != .running { onFinish?() }
        }
    }

    func back() {
        guard let prev = Step(rawValue: step.rawValue - 1) else { return }
        go(prev)
    }

    func skip() {
        stopAudio()
        onFinish?()
    }

    /// Space in the steady-pace fallback: one word forward.
    func nudge() {
        guard step == .tryIt, case .steady = ear else { return }
        advance(to: position + 1)
    }

    // MARK: 2: Microphone

    func askForMic() {
        ear = .asking
        AVCaptureDevice.requestAccess(for: .audio) { ok in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard self.step == .microphone else { return }
                    if ok { self.startCapture() } else { self.ear = .denied }
                }
            }
        }
    }

    /// Carry on without the mic: Halo scrolls at a steady pace.
    func steadyInstead() {
        AppModel.shared.settings.followMode = .autoScroll
        ear = .steady(reason: "Without the microphone, Halo scrolls at a steady pace. Press Space to move it along.")
        go(.tryIt)
    }

    private func startCapture() {
        guard live, capture == nil else { return }
        let cap = MicrophoneCapture()
        let meter = LevelMeter()
        do {
            try cap.start(buffers: { [weak self] buffer in
                guard let l = meter.process(buffer) else { return }
                Task { @MainActor in self?.heard(l) }
            }, events: { [weak self] event in
                Task { @MainActor in
                    if case .unavailable(let s) = event { self?.status = s }
                    if case .status(let s) = event { self?.status = s.isEmpty ? nil : s }
                }
            })
            capture = cap
            ear = .metering
        } catch {
            status = "The microphone stopped working. Plug it back in, or pick another input in System Settings › Sound."
            ear = .denied
        }
    }

    private func heard(_ l: Float) {
        level = l
        guard step == .microphone, !levelOK else { return }
        if l >= 0.3 {
            if aboveSince == nil { aboveSince = Date() }
            if let t = aboveSince, Date().timeIntervalSince(t) >= 0.5 {
                withAnimation(HaloMotion.respecting(HaloMotion.snap)) { levelOK = true }
                after(1.2) { if self.step == .microphone { self.go(.tryIt) } }
            }
        } else {
            aboveSince = nil
        }
    }

    private func stopCapture() {
        capture?.stop(); capture = nil
        level = 0
    }

    // MARK: 3: Try it

    private func startFollowing() {
        if case .steady = ear { startSteady(); return }
        guard live else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            ear = .steady(reason: "Without the microphone, Halo scrolls at a steady pace. Press Space to move it along.")
            startSteady(); return
        }
        ear = .warming
        let e = SpeechEngineFactory.make()
        e.onTranscript = { [weak self] u in
            guard let self, self.step == .tryIt else { return }
            if self.ear != .following { self.ear = .following }
            self.advance(to: self.tracker.ingest(u))
        }
        e.onLevel = { [weak self] l in
            guard let self else { return }
            self.level = l
            if self.ear == .warming { self.ear = .following }
        }
        e.onError = { [weak self] msg in self?.status = msg.isEmpty ? nil : msg }
        e.setVocabulary(["Halo"])
        engine = e
        Task {
            do { try await e.start(localeIdentifier: AppModel.shared.settings.localeIdentifier) }
            catch {
                guard self.step == .tryIt else { return }
                self.stopEngine()
                self.status = nil
                self.ear = .steady(reason: "Voice follow isn't available on this Mac yet, so Halo scrolls at a steady pace. Press Space to move it along.")
                self.startSteady()
            }
        }
    }

    private func startSteady() {
        guard live else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 60.0 / 120.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { guard let self else { return }; self.advance(to: self.position + 1) }
        }
        // A beat before it starts rolling.
        t.fireDate = Date().addingTimeInterval(1.2)
        timers.append(t)
    }

    private func startClock() {
        guard live else { return }
        let start = Date()
        let t = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.step == .tryIt, !self.finishedReading else { return }
                self.elapsed = Date().timeIntervalSince(start)
            }
        }
        timers.append(t)
    }

    private func advance(to p: Int) {
        let clamped = min(words.count, max(position, p))
        guard clamped != position else { return }
        withAnimation(HaloMotion.respecting(HaloMotion.snap)) { position = clamped }
        tracker.moveTo(clamped)
        if clamped >= words.count, !advancing {
            advancing = true
            after(1.6) { if self.step == .tryIt { self.go(.hidden) } }
        }
    }

    private func stopEngine() {
        engine?.stop(); engine = nil
        level = 0
    }

    func stopAudio() {
        stopCapture(); stopEngine()
        timers.forEach { $0.invalidate() }; timers = []
    }

    // MARK: 4: Hidden from screen share

    func runCheck() {
        guard live, check != .running else { return }
        check = .running
        Task { @MainActor in
            let r = await InvisibilityCheck.run()
            InvisibilityResultStore.shared.last = r
            guard self.step == .hidden else { return }
            withAnimation(HaloMotion.respecting(HaloMotion.snap)) { self.check = .done(r.verdict, hideOn: r.hideSettingOn) }
        }
    }

    /// "Fix it": hiding was off. Turn it on and check again.
    func fixAndRecheck() {
        AppModel.shared.settings.hideFromScreenShare = true
        check = .notRun
        runCheck()
    }

    private func after(_ s: TimeInterval, _ f: @escaping @MainActor () -> Void) {
        guard live else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } }
    }
}

// MARK: - View

struct OnboardingView: View {
    @ObservedObject var model: OnboardingModel

    var body: some View {
        ZStack(alignment: .top) {
            HaloColor.canvas.ignoresSafeArea()
            prompter
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                ZStack(alignment: .bottomLeading) {
                    copy.id(model.step).transition(stepTransition)
                }
                .frame(maxWidth: .infinity, alignment: .bottomLeading)
                buttons.padding(.top, 30)
            }
            .padding(.horizontal, 48).padding(.bottom, 36)
        }
        .frame(width: OnboardingWindow.size.width, height: OnboardingWindow.size.height)
    }

    private var stepTransition: AnyTransition {
        if HaloMotion.reduceMotion { return .opacity }
        let d: CGFloat = model.forward ? 18 : -18
        return .asymmetric(insertion: .offset(x: d).combined(with: .opacity),
                           removal: .offset(x: -d).combined(with: .opacity))
    }

    // MARK: Prompter (hangs from the top edge, like the real one)

    private static let notch = CGSize(width: 150, height: 26)

    private var prompterSettings: HaloSettings {
        var s = AppModel.shared.settings
        s.width = 560; s.fontSize = 25; s.visibleLines = 2
        s.showTimer = model.step == .tryIt
        s.backgroundOpacity = 1; s.mirror = false
        return s
    }

    private var followMode: FollowMode {
        if case .steady = model.ear { return .autoScroll }
        return .voice
    }

    private var prompter: some View {
        let metrics = PrompterMetrics(settings: prompterSettings, notch: Self.notch, floating: false)
        let content = PrompterContent(mode: .script, body: OnboardingModel.script, words: model.words,
                                      position: model.position, speaking: model.level > 0.08, level: model.level,
                                      elapsed: model.elapsed, followMode: followMode)
        let lit: Bool = { if case .done(.hidden, _) = model.check { return true }; return false }()
        return PrompterSurface(content: content, metrics: metrics, expanded: model.expanded)
            .frame(width: metrics.panelSize.width, height: metrics.panelSize.height, alignment: .top)
            .overlay(alignment: .top) {
                // Folded back into the notch (step 4), the notch carries the ring. It lights when Halo is hidden.
                HaloRing(lit: lit, size: 12, lineWidth: 1.8, idle: .white.opacity(0.55))
                    .padding(.top, (Self.notch.height - 12) / 2)
                    .opacity(model.expanded ? 0 : 1)
                    .animation(model.expanded ? .easeOut(duration: 0.1) : HaloMotion.ignite.delay(0.25), value: model.expanded)
                    .animation(lit ? HaloMotion.ignite : HaloMotion.cool, value: lit)
            }
            .offset(y: model.dropped ? 0 : -metrics.panelSize.height - 4)
            .allowsHitTesting(false)
            .accessibilityLabel("Prompter preview")
    }

    // MARK: Copy

    private struct Copy {
        var title: String
        var body: String
        var symbol: (name: String, color: Color)? = nil
    }

    private var current: Copy {
        switch model.step {
        case .intro:
            return Copy(title: "Your script, right under the camera.",
                        body: "Halo follows your voice word by word, so your eyes stay on the lens. Nobody watching your screen share can see it.")
        case .microphone:
            switch model.ear {
            case .denied:
                return Copy(title: "The microphone is off.",
                            body: model.status ?? "Turn it on in System Settings › Privacy & Security › Microphone. Or carry on, and Halo will scroll at a steady pace instead.")
            case .idle, .asking:
                return Copy(title: "Halo listens for your voice.",
                            body: "That's how it keeps your place. Everything stays on this Mac. Nothing is recorded or sent.")
            default:
                return model.levelOK
                    ? Copy(title: "We can hear you.", body: "Everything stays on this Mac. Nothing is recorded or sent.")
                    : Copy(title: "Say something.", body: model.status ?? "Anything will do. Everything stays on this Mac. Nothing is recorded or sent.")
            }
        case .tryIt:
            if model.finishedReading {
                return Copy(title: "You just read without looking down.", body: "That's all there is to it. Halo does the same with your own scripts.")
            }
            switch model.ear {
            case .steady(let reason): return Copy(title: "Read it out loud.", body: reason)
            case .warming: return Copy(title: "Read it out loud.", body: "Getting ready to listen. The first time can take a moment.")
            default: return Copy(title: "Read it out loud.", body: "The gold word is your place. Pause and it waits. Skip ahead and it catches up.")
            }
        case .hidden:
            switch model.check {
            case .notRun:
                return Copy(title: "One last check.",
                            body: "Halo stays out of Zoom, Meet and screen recordings. To prove it, it takes one test screenshot, which needs Screen Recording permission.")
            case .running:
                return Copy(title: "Checking screen share…", body: "Taking a screenshot the way Zoom does.")
            case .done(.hidden, _):
                return Copy(title: "Hidden from screen share.", body: "We took a screenshot the way Zoom does, and Halo wasn't in it.",
                            symbol: ("eye.slash", HaloColor.covered))
            case .done(.visible, let hideOn):
                return Copy(title: "Visible in screen share.",
                            body: hideOn ? "macOS let the prompter into a screenshot. Share one window instead of your whole screen."
                                         : "Hiding is turned off, so the prompter shows up in screenshots.",
                            symbol: ("eye", HaloColor.skipped))
            case .done(.permissionNeeded, _):
                return Copy(title: "Halo needs Screen Recording permission to check.",
                            body: "Turn on Halo in System Settings › Privacy & Security › Screen & System Audio Recording. You can run the check again from Settings.")
            case .done:
                return Copy(title: "The check didn't finish.", body: "You can run it again any time from Settings › Privacy.")
            }
        }
    }

    private var copy: some View {
        let c = current
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                if let s = c.symbol {
                    Image(systemName: s.name).font(.system(size: 26, weight: .semibold)).foregroundStyle(s.color)
                }
                Text(c.title).haloText(.hero).foregroundStyle(HaloColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(c.title)
                    .transition(.opacity)
            }
            .animation(HaloMotion.respecting(HaloMotion.snap), value: c.title)
            Text(c.body)
                .font(HaloType.sf(15)).foregroundStyle(HaloColor.inkSecondary).lineSpacing(3)
                .frame(maxWidth: 540, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
            accessory.padding(.top, 16)
        }
    }

    /// One quiet line under the copy: the live meter, the read-along count, the check in progress.
    @ViewBuilder private var accessory: some View {
        switch model.step {
        case .microphone where model.ear == .metering || model.levelOK:
            HStack(spacing: 14) {
                HaloLevelMeter(level: model.level, segments: 18, segmentSize: CGSize(width: 6, height: 6))
                StatusItem(symbol: "mic", text: model.micName, ok: model.levelOK)
            }
        case .tryIt where model.ear == .following || model.ear == .warming:
            HStack(spacing: 14) {
                HaloLevelMeter(level: model.level, segments: 10, segmentSize: CGSize(width: 5, height: 5))
                Text("\(model.linesDone) of \(OnboardingModel.lines.count) lines")
                    .font(HaloType.sf(12)).monospacedDigit().foregroundStyle(HaloColor.inkSecondary)
                    .contentTransition(.numericText())
            }
        case .hidden where model.check == .running:
            ProgressView().controlSize(.small)
        default:
            EmptyView()
        }
    }

    // MARK: Buttons

    private var buttons: some View {
        HStack(spacing: 10) {
            PageDots(count: OnboardingModel.Step.allCases.count, current: model.step.rawValue)
            Spacer()
            trailing
        }
    }

    @ViewBuilder private var trailing: some View {
        if model.step != .hidden {
            Button("Skip") { model.skip() }.buttonStyle(.haloQuiet)
                .accessibilityHint("Closes this and opens your scripts")
        }
        switch model.step {
        case .intro:
            Button("Set up the microphone") { model.primary() }.buttonStyle(.haloPrimary)
        case .microphone:
            switch model.ear {
            case .idle, .asking:
                Button("Allow the microphone") { model.primary() }.buttonStyle(.haloPrimary).disabled(model.ear == .asking)
            case .denied:
                Button("Open System Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                }
                .buttonStyle(.haloSecondary)
                Button("Continue without it") { model.primary() }.buttonStyle(.haloPrimary)
            default:
                Button("Continue") { model.primary() }.buttonStyle(.haloPrimary)
            }
        case .tryIt:
            Button("Continue") { model.primary() }.buttonStyle(.haloPrimary)
        case .hidden:
            switch model.check {
            case .notRun:
                Button("Run the check") { model.runCheck() }.buttonStyle(.haloSecondary)
            case .done(.visible, false):
                Button("Fix it") { model.fixAndRecheck() }.buttonStyle(.haloSecondary)
            case .done(.permissionNeeded, _):
                Button("Open System Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.haloSecondary)
            default:
                EmptyView()
            }
            Button("Start writing") { model.primary() }.buttonStyle(.haloPrimary).disabled(model.check == .running)
        }
    }
}

/// Where you are in the four steps: the current one is a short ink capsule.
private struct PageDots: View {
    var count: Int
    var current: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule().fill(i == current ? HaloColor.ink : HaloColor.hairlineStrong)
                    .frame(width: i == current ? 16 : 6, height: 6)
            }
        }
        .animation(HaloMotion.respecting(HaloMotion.snap), value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of \(count)")
    }
}
