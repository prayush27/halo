import AppKit
import AVFoundation
import Carbon.HIToolbox
import SwiftUI
import HaloCore

// Onboarding: "Cold open". Four scenes in one dark window, each marked with a film slate. The prompter hangs
// from the top edge of the window (as it hangs from the notch) and is the illustration in every scene.
//   SC 1  Cold open    the prompter drops in, the gold word shows you your place
//   SC 2  Sound check  mic permission in context + a live VU-ballistic meter from the real mic
//   SC 3  Rehearsal    read three lines; the gold word follows your voice (real speech engine + ScriptTracker)
//   SC 4  You're on    3-2-1 leader, the tally lamp lights
// ⎋ skips at any time, ↩ takes the obvious next step, ⌘[ goes back, Space nudges in steady-scroll fallback.

@MainActor
enum OnboardingWindow {
    private static var window: NSWindow?
    private static var model: ColdOpenModel?
    private static var keyMonitor: Any?
    private static let delegate = WindowDelegate()
    static let doneKey = "halo.onboarding.done"
    static var isDone: Bool { UserDefaults.standard.bool(forKey: doneKey) }
    static let size = CGSize(width: 560, height: 520)

    static func show() {
        if window == nil {
            let m = ColdOpenModel(live: true)
            m.onFinish = { choice in finish(choice) }
            model = m
            let w = makeWindow(rootView: ColdOpenView(model: m))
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
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.title = "Welcome to Halo"
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        // DESIGN.md §12.3: dark-only windows set both the AppKit appearance and the SwiftUI scheme.
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(hex: 0x0F0E0C)
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = true }
        w.haloSetContent(rootView.environment(\.colorScheme, .dark), size: size)
        w.haloFit(size)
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

    static func finish(_ choice: ColdOpenModel.Exit) {
        UserDefaults.standard.set(true, forKey: doneKey)
        teardown()
        window?.close()
        let app = AppModel.shared
        switch choice {
        case .newScript:
            app.newDocument(title: "", body: "")
            (NSApp.delegate as? AppDelegate)?.showEditor()
        case .welcome:
            if let welcome = app.documents.first(where: { $0.title == ScriptDocument.welcome.title }) { app.selectedID = welcome.id }
            (NSApp.delegate as? AppDelegate)?.showEditor()
        case .skipped:
            (NSApp.delegate as? AppDelegate)?.showEditor()
        }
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
final class ColdOpenModel: ObservableObject {
    enum Scene: Int, CaseIterable {
        case coldOpen = 1, soundCheck, rehearsal, onAir
        var name: String {
            switch self {
            case .coldOpen: "Cold open"
            case .soundCheck: "Sound check"
            case .rehearsal: "Rehearsal"
            case .onAir: "You're on"
            }
        }
    }
    enum Exit { case newScript, welcome, skipped }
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
        /// No mic or no speech: steady scroll + Space.
        case steady(reason: String)
        case denied
    }

    /// The three lines you read in SC 3. One per paragraph so each line is its own block on the prompter.
    static let lines = ["Thanks for having me tonight.",
                        "I'm reading this, and you'd never know.",
                        "Halo keeps my place while I look at you."]
    static let script = lines.joined(separator: "\n\n")

    @Published var scene: Scene = .coldOpen
    @Published var forward = true
    @Published var dropped = false
    @Published var expanded = true
    @Published var ear: Ear = .idle
    @Published var level: Float = 0
    @Published var levelOK = false
    @Published var position = 0
    @Published var status: String?
    @Published var countdown: Int? = nil
    @Published var sweep: Double = 0
    @Published var onAir = false

    let words: [ScriptWord] = TextNormalizer.tokenize(ColdOpenModel.script)
    var onFinish: ((Exit) -> Void)?

    private let live: Bool
    private var tracker = ScriptTracker(script: ColdOpenModel.script)
    private var capture: MicrophoneCapture?
    private var engine: SpeechEngine?
    private var timers: [Timer] = []
    private var aboveSince: Date?
    private var began = false
    private var advancing = false

    init(live: Bool) { self.live = live }

    var micName: String { AVCaptureDevice.default(for: .audio)?.localizedName ?? "Default input" }

    /// Index of the last word of each line.
    var lineEnds: [Int] {
        var ends: [Int] = []
        for (i, w) in words.enumerated() where i + 1 == words.count || words[i + 1].paragraph != w.paragraph { ends.append(i) }
        return ends
    }
    var linesDone: Int { lineEnds.filter { position > $0 }.count }

    // MARK: Flow

    func begin() {
        guard live, !began else { return }
        began = true
        if HaloMotion.reduceMotion { dropped = true }
        else { after(0.35) { withAnimation(HaloMotion.settle) { self.dropped = true } } }
        // Let the gold word walk the first line once, so the prompter is visibly alive.
        after(1.3) { self.walkFirstLine() }
    }

    private func walkFirstLine() {
        guard scene == .coldOpen else { return }
        let end = lineEnds.first ?? 0
        guard position <= end else { return }
        position += 1
        if position <= end { after(0.42) { self.walkFirstLine() } }
    }

    func go(_ s: Scene) {
        guard s != scene else { return }
        forward = s.rawValue > scene.rawValue
        let leaving = scene
        withAnimation(HaloMotion.respecting(HaloMotion.stage) ?? .easeOut(duration: 0.15)) { scene = s }
        exit(leaving)
        enter(s)
    }

    private func exit(_ s: Scene) {
        switch s {
        case .soundCheck: stopCapture()
        case .rehearsal: stopEngine(); timers.forEach { $0.invalidate() }; timers = []
        default: break
        }
    }

    private func enter(_ s: Scene) {
        switch s {
        case .coldOpen:
            position = 0
        case .soundCheck:
            position = 0; levelOK = false; aboveSince = nil
            let st = AVCaptureDevice.authorizationStatus(for: .audio)
            if st == .authorized { startCapture() } else if st == .denied || st == .restricted { ear = .denied } else { ear = .idle }
        case .rehearsal:
            tracker = ScriptTracker(script: Self.script)
            position = 0; advancing = false
            startFollowing()
        case .onAir:
            rollLeader()
        }
    }

    /// ↩: the obvious next step for the scene.
    func primary() {
        switch scene {
        case .coldOpen: go(.soundCheck)
        case .soundCheck:
            switch ear {
            case .idle: askForMic()
            case .denied: steadyInstead()
            default: go(.rehearsal)
            }
        case .rehearsal: go(.onAir)
        case .onAir: if onAir { onFinish?(.newScript) } else { finishLeader() }
        }
    }

    func back() {
        guard let prev = Scene(rawValue: scene.rawValue - 1), scene != .onAir else { return }
        go(prev)
    }

    func skip() {
        stopAudio()
        onFinish?(.skipped)
    }

    /// Space in the steady-scroll fallback: one word forward.
    func nudge() {
        guard scene == .rehearsal, case .steady = ear else { return }
        advance(to: position + 1)
    }

    // MARK: SC 2: Sound check

    func askForMic() {
        ear = .asking
        AVCaptureDevice.requestAccess(for: .audio) { ok in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard self.scene == .soundCheck else { return }
                    if ok { self.startCapture() } else { self.ear = .denied }
                }
            }
        }
    }

    /// "Rather not. Use steady scroll."
    func steadyInstead() {
        AppModel.shared.settings.followMode = .autoScroll
        ear = .steady(reason: "Steady scroll. Space nudges it along.")
        go(.rehearsal)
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
            status = "Lost the mic. Plug it back in, or pick another input in System Settings › Sound."
            ear = .denied
        }
    }

    private func heard(_ l: Float) {
        level = l
        guard scene == .soundCheck, !levelOK else { return }
        if l >= 0.3 {
            if aboveSince == nil { aboveSince = Date() }
            if let t = aboveSince, Date().timeIntervalSince(t) >= 0.5 {
                withAnimation(HaloMotion.respecting(HaloMotion.snap)) { levelOK = true }
                after(1.1) { if self.scene == .soundCheck { self.go(.rehearsal) } }
            }
        } else {
            aboveSince = nil
        }
    }

    private func stopCapture() {
        capture?.stop(); capture = nil
        level = 0
    }

    // MARK: SC 3: Rehearsal

    private func startFollowing() {
        if case .steady = ear { startSteady(); return }
        guard live else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            ear = .steady(reason: "No mic, so it scrolls at a steady pace. Space nudges it along.")
            startSteady(); return
        }
        ear = .warming
        let e = SpeechEngineFactory.make()
        e.onTranscript = { [weak self] u in
            guard let self, self.scene == .rehearsal else { return }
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
                guard self.scene == .rehearsal else { return }
                self.stopEngine()
                self.status = nil
                self.ear = .steady(reason: "Voice follow isn't available here, so it scrolls at a steady pace. Space nudges it along.")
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

    private func advance(to p: Int) {
        let clamped = min(words.count, max(position, p))
        guard clamped != position else { return }
        withAnimation(HaloMotion.respecting(HaloMotion.snap)) { position = clamped }
        tracker.moveTo(clamped)
        if clamped >= words.count, !advancing {
            advancing = true
            after(1.0) { if self.scene == .rehearsal { self.go(.onAir) } }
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

    // MARK: SC 4: Leader

    private func rollLeader() {
        withAnimation(HaloMotion.respecting(HaloMotion.settle)) { expanded = false }
        countdown = 3; sweep = 0; onAir = false
        guard live else { return }
        let start = Date()
        let reduce = HaloMotion.reduceMotion
        let t = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.scene == .onAir else { timer.invalidate(); return }
                let e = Date().timeIntervalSince(start)
                if e >= 3 { timer.invalidate(); self.finishLeader(); return }
                let n = 3 - Int(e)
                if n != self.countdown { withAnimation(.easeOut(duration: 0.12)) { self.countdown = n } }
                self.sweep = reduce ? 0 : e - Double(Int(e))
            }
        }
        timers.append(t)
    }

    func finishLeader() {
        timers.forEach { $0.invalidate() }; timers = []
        withAnimation(HaloMotion.respecting(HaloMotion.stage) ?? .easeOut(duration: 0.15)) { countdown = nil }
        withAnimation(HaloMotion.ignite) { onAir = true }
    }

    private func after(_ s: TimeInterval, _ f: @escaping @MainActor () -> Void) {
        guard live else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } }
    }
}

extension HaloMotion {
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

// MARK: - View

struct ColdOpenView: View {
    @ObservedObject var model: ColdOpenModel

    static let prompterScale: CGFloat = 0.82

    var body: some View {
        ZStack(alignment: .top) {
            HaloColor.canvas.ignoresSafeArea()
            prompter
            corners
            VStack(spacing: 0) {
                Spacer(minLength: 0).frame(height: 156)
                ZStack(alignment: .topLeading) {
                    scene.id(model.scene).transition(sceneTransition)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                bottomBar
            }
        }
        .frame(width: OnboardingWindow.size.width, height: OnboardingWindow.size.height)
        .environment(\.colorScheme, .dark)
    }

    private var sceneTransition: AnyTransition {
        if HaloMotion.reduceMotion { return .opacity }
        let d: CGFloat = model.forward ? 24 : -24
        return .asymmetric(insertion: .offset(x: d).combined(with: .opacity),
                           removal: .offset(x: -d).combined(with: .opacity))
    }

    // MARK: Prompter (hangs from the top edge)

    private var prompter: some View {
        var s = HaloSettings.default
        s.width = 380; s.fontSize = 20; s.visibleLines = 3; s.showTimer = false
        let metrics = PrompterMetrics(settings: s, notch: CGSize(width: 118, height: 24), floating: false)
        let content = PrompterContent(mode: .script, body: ColdOpenModel.script, words: model.words,
                                      position: model.position, speaking: model.level > 0.08, level: model.level,
                                      followMode: .voice)
        let k = Self.prompterScale
        return PrompterSurface(content: content, metrics: metrics, expanded: model.expanded)
            .scaleEffect(k, anchor: .top)
            .frame(width: metrics.panelSize.width * k, height: metrics.panelSize.height * k, alignment: .top)
            .offset(y: model.dropped ? 0 : -metrics.panelSize.height * k - 4)
            .allowsHitTesting(false)
            .accessibilityLabel("Prompter preview")
    }

    // MARK: Corners: slate and skip

    private var corners: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    if model.scene == .onAir {
                        TallyLight(isLive: model.onAir, size: 8).id(model.onAir)
                    }
                    SlateLabel("SC \(model.scene.rawValue) · Take 1", color: model.scene == .onAir && model.onAir ? HaloColor.ink : HaloColor.inkSecondary)
                }
                SlateLabel(model.scene == .onAir && model.onAir ? "On air" : model.scene.name)
                    .padding(.leading, model.scene == .onAir ? 15 : 0)
                SceneTicks(current: model.scene.rawValue).padding(.top, 3)
                    .padding(.leading, model.scene == .onAir ? 15 : 0)
            }
            Spacer()
            if !(model.scene == .onAir && model.onAir) {
                Button { model.skip() } label: {
                    HStack(spacing: 6) { Text("Skip"); Keycap("esc", onDark: true) }
                }
                .buttonStyle(HaloButtonStyle(kind: .quiet, compact: true))
                .accessibilityHint("Closes the welcome and opens your scripts")
            }
        }
        .padding(.horizontal, 20).padding(.top, 18)
    }

    // MARK: Scenes

    @ViewBuilder private var scene: some View {
        switch model.scene {
        case .coldOpen: coldOpen
        case .soundCheck: soundCheck
        case .rehearsal: rehearsal
        case .onAir: onAirScene
        }
    }

    private func hero(_ text: String) -> some View {
        Text(text).haloText(.hero).foregroundStyle(HaloColor.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func lede(_ text: String) -> some View {
        Text(text).font(HaloType.ui(14)).lineSpacing(3).foregroundStyle(HaloColor.inkSecondary)
            .frame(maxWidth: 420, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }

    private var coldOpen: some View {
        VStack(alignment: .leading, spacing: HaloSpace.m) {
            hero("Your script,\nright under the camera.")
            lede("Read from up there and you're looking at them. Halo hangs from the notch, keeps your place as you talk, and stays out of screen shares.")
        }
        .padding(.horizontal, 40).padding(.top, 8)
    }

    private var soundCheck: some View {
        VStack(alignment: .leading, spacing: HaloSpace.m) {
            hero("Sound check.")
            lede(soundCheckLede)
            HStack(alignment: .center, spacing: HaloSpace.l) {
                HaloLevelMeter(level: model.ear == .metering ? model.level : 0, segments: 24, segmentSize: CGSize(width: 8, height: 26))
                    .opacity(model.ear == .metering ? 1 : 0.55)
                VStack(alignment: .leading, spacing: 4) {
                    SlateLabel(meterSlate, color: model.levelOK ? HaloColor.covered : HaloColor.inkSecondary)
                    Text(meterNote).font(HaloType.mono(10.5)).foregroundStyle(HaloColor.inkTertiary).lineLimit(1)
                }
            }
            .padding(.top, HaloSpace.s)
        }
        .padding(.horizontal, 40).padding(.top, 8)
    }

    private var soundCheckLede: String {
        switch model.ear {
        case .denied:
            "The mic is off for Halo. Turn it on in System Settings › Privacy & Security › Microphone, or carry on with steady scroll."
        default:
            "Say anything. Halo listens on this Mac and nowhere else. Nothing is recorded, nothing is sent."
        }
    }

    private var meterSlate: String {
        if model.levelOK { return "Level OK" }
        switch model.ear {
        case .idle: return "Mic off"
        case .asking: return "Waiting on macOS"
        case .denied: return "No mic access"
        default: return model.level > 0.08 ? "Hearing you" : "Say something"
        }
    }

    private var meterNote: String {
        if let s = model.status { return s }
        switch model.ear {
        case .metering: return "INPUT  \(model.micName)"
        case .denied: return "Steady scroll works without it"
        default: return "On-device only"
        }
    }

    private var rehearsal: some View {
        HStack(alignment: .top, spacing: HaloSpace.xl) {
            VStack(alignment: .leading, spacing: HaloSpace.m) {
                hero("Now read it\nout loud.")
                lede(rehearsalLede)
            }
            Spacer(minLength: 0)
            LineCounter(done: model.linesDone, total: ColdOpenModel.lines.count)
                .padding(.top, 10)
        }
        .padding(.horizontal, 40).padding(.top, 8)
    }

    private var rehearsalLede: String {
        switch model.ear {
        case .steady(let reason): reason
        case .warming: "Getting the ear ready. The gold word is your place; it moves when you do."
        default: "The gold word is your place. Lose it? Just keep talking. Halo catches up."
        }
    }

    @ViewBuilder private var onAirScene: some View {
        if let n = model.countdown {
            CountdownLeader(number: n, progress: model.sweep, size: 196)
                .frame(maxWidth: .infinity)
                .padding(.top, -64)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
        } else {
            VStack(alignment: .leading, spacing: HaloSpace.m) {
                HStack(alignment: .center) {
                    hero("You're on.")
                    Spacer()
                    OnAirSign(lit: model.onAir)
                }
                lede("Write your first script, or keep the welcome one and take it for a spin. Halo waits in the menu bar.")
                HStack(spacing: 8) {
                    goLiveKeycaps
                    Text("goes live from any app, even with Zoom in front.").font(HaloType.ui(12.5)).foregroundStyle(HaloColor.inkTertiary)
                }
                .padding(.top, HaloSpace.s)
            }
            .padding(.horizontal, 40).padding(.top, 8)
            .transition(.opacity.combined(with: .offset(y: HaloMotion.reduceMotion ? 0 : 8)))
        }
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        HStack(spacing: HaloSpace.s) {
            leading
            Spacer(minLength: HaloSpace.s)
            trailing
        }
        .padding(.horizontal, 20)
        .frame(height: 64)
        .background(HaloColor.chrome)
        .overlay(alignment: .top) { HaloRule() }
    }

    @ViewBuilder private var leading: some View {
        switch model.scene {
        case .coldOpen:
            SlateLabel("4 scenes · about a minute")
        case .soundCheck:
            HStack(spacing: 2) {
                Button("Back") { model.back() }.buttonStyle(HaloButtonStyle(kind: .quiet, compact: true))
                if model.ear != .denied && !model.levelOK {
                    Button("Rather not. Use steady scroll.") { model.steadyInstead() }
                        .buttonStyle(HaloButtonStyle(kind: .quiet, compact: true))
                }
            }
        case .rehearsal:
            switch model.ear {
            case .steady:
                HStack(spacing: 6) { Keycap("Space", onDark: true); Text("nudge").font(HaloType.ui(11.5)).foregroundStyle(HaloColor.inkTertiary) }
            default:
                HStack(spacing: 8) {
                    HaloLevelMeter(level: model.level, segments: 10, segmentSize: CGSize(width: 3, height: 9))
                    SlateLabel(model.ear == .following ? "Listening · on this Mac" : "Warming up")
                }
            }
        case .onAir:
            if model.onAir {
                SlateLabel("That's a wrap")
            } else {
                SlateLabel("Rolling")
            }
        }
    }

    private var goLiveKeycaps: some View {
        let combo = HotkeyStore.binding(for: .startStop)
        let keys = combo.map { ShortcutText.keys(for: $0) } ?? ["⌘", "↩"]
        return HStack(spacing: 2) { ForEach(Array(keys.enumerated()), id: \.offset) { _, k in Keycap(k, onDark: true) } }
    }

    @ViewBuilder private var trailing: some View {
        switch model.scene {
        case .coldOpen:
            cueButton("Read this out loud") { model.primary() }
        case .soundCheck:
            switch model.ear {
            case .idle, .asking:
                cueButton("Allow the mic") { model.primary() }.disabled(model.ear == .asking)
            case .denied:
                Button("Open Privacy Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                }
                .buttonStyle(HaloButtonStyle(kind: .secondary, compact: false))
                cueButton("Use steady scroll") { model.primary() }
            default:
                if model.levelOK {
                    SlateLabel("Next scene", color: HaloColor.covered)
                } else {
                    keyedButton("Continue", kind: .secondary) { model.primary() }
                }
            }
        case .rehearsal:
            keyedButton(model.linesDone == ColdOpenModel.lines.count ? "Continue" : "I'm done", kind: .secondary) { model.primary() }
        case .onAir:
            if model.onAir {
                Button("Keep the welcome script") { model.onFinish?(.welcome) }
                    .buttonStyle(HaloButtonStyle(kind: .quiet))
                keyedButton("Write my first script", kind: .primary) { model.primary() }
            }
        }
    }

    private func cueButton(_ title: String, action: @escaping () -> Void) -> some View {
        keyedButton(title, kind: .cue, action: action)
    }

    private func keyedButton(_ title: String, kind: HaloButtonStyle.Kind, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                Text("↩").font(HaloType.mono(11, .medium)).opacity(0.55)
            }
        }
        .buttonStyle(HaloButtonStyle(kind: kind))
    }
}

/// Four short rules under the slate: done, current (gold), still to come. Not page dots: a film-strip count.
private struct SceneTicks: View {
    var current: Int
    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...4, id: \.self) { i in
                Rectangle()
                    .fill(i == current ? HaloColor.cue : (i < current ? HaloColor.inkSecondary : HaloColor.hairlineStrong))
                    .frame(width: i == current ? 14 : 8, height: 2)
            }
        }
        .accessibilityHidden(true)
    }
}

/// "LINES  2/3" with three rules that fill as you finish each line.
private struct LineCounter: View {
    var done: Int
    var total: Int
    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            SlateLabel("Lines")
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("\(done)").font(HaloType.mono(34, .medium)).foregroundStyle(done == total ? HaloColor.covered : HaloColor.ink)
                    .contentTransition(.numericText())
                Text("/\(total)").font(HaloType.mono(18)).foregroundStyle(HaloColor.inkTertiary)
            }
            HStack(spacing: 4) {
                ForEach(0..<total, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(i < done ? (done == total ? HaloColor.covered : HaloColor.cue) : HaloColor.hairlineStrong)
                        .frame(width: 18, height: 3)
                }
            }
        }
        .animation(HaloMotion.respecting(HaloMotion.snap), value: done)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(done) of \(total) lines read")
    }
}

/// The studio "ON AIR" sign: a dark lamp box whose lettering lights tally red. Lit exactly once here, when the
/// leader runs out. Physical glow only (the lamp), per the anti-slop rules.
private struct OnAirSign: View {
    var lit: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: HaloRadius.control + 1, style: .continuous)
        HStack(spacing: 10) {
            TallyLight(isLive: lit, size: 10)
            Text("ON AIR").font(HaloType.mono(15, .semibold)).tracking(3)
                .foregroundStyle(lit ? HaloColor.tallyGlow : HaloColor.keyInk.opacity(0.25))
                .shadow(color: HaloColor.tally.opacity(lit ? 0.75 : 0), radius: 6)
        }
        .padding(.horizontal, 16).frame(height: 44)
        .background {
            shape.fill(LinearGradient(colors: lit ? [HaloColor.liveKeyTop, HaloColor.liveKeyBottom] : [HaloColor.keyTop, HaloColor.keyBottom],
                                      startPoint: .top, endPoint: .bottom))
                .overlay(shape.strokeBorder(Color.black.opacity(0.6), lineWidth: 1))
                .overlay(shape.inset(by: 1).stroke(LinearGradient(colors: [Color.white.opacity(0.10), .clear],
                                                                  startPoint: .top, endPoint: .center), lineWidth: 1))
        }
        .animation(lit ? HaloMotion.ignite : HaloMotion.cool, value: lit)
        .accessibilityLabel(lit ? "On air" : "Off air")
    }
}
