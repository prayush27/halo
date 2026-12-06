import AppKit
import AVFoundation
import Carbon.HIToolbox
import SwiftUI
import HaloCore

// Onboarding (DESIGN-v4 "Light"; the flow is v3's). The onboarding is the interaction: a small dark window with
// the notch hanging from its top edge, the camera lens in it, and the light it casts falling down the window
// (breathing with your voice while Halo listens, blooming when it has heard you). The notch grows and says "Say: Hello, Halo." Halo asks for the microphone right then (the
// system prompt is the only dialog), listens with the real speech engine, and lights each word as it hears it.
// Then the notch says "That's it." and hands off to Home. "Skip" lights the words without listening.
// ⎋ closes at any time; ↩ skips (or, once it's done, opens Home straight away).

@MainActor
enum OnboardingWindow {
    private static var window: NSWindow?
    private static var model: OnboardingModel?
    private static var keyMonitor: Any?
    private static var activeObserver: Any?
    private static let delegate = WindowDelegate()
    static let doneKey = "halo.onboarding.done"
    static var isDone: Bool { UserDefaults.standard.bool(forKey: doneKey) }
    static let size = CGSize(width: 460, height: 232)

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
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        w.titleVisibility = .hidden
        w.title = "Welcome to Halo"
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.backgroundColor = NSColor(hex: 0x050506)
        w.appearance = NSAppearance(named: .darkAqua)
        w.haloSetContent(rootView, size: size)
        w.center()
        return w
    }

    private static func installKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard let w = window, e.window === w, let m = model else { return e }
            switch Int(e.keyCode) {
            case kVK_Escape: finish(); return nil
            case kVK_Return, kVK_ANSI_KeypadEnter: m.primary(); return nil
            default: return e
            }
        }
        // Back from System Settings with the microphone turned on: start listening without another click.
        activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                                object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { model?.retryIfAllowed() }
        }
    }

    /// Done (or skipped, or ⎋): the notch folds back up, the window goes, Home takes over.
    static func finish() {
        guard let w = window else { return }
        UserDefaults.standard.set(true, forKey: doneKey)
        teardown()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = HaloMotion.reduceMotion ? 0 : 0.18
            w.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                w.orderOut(nil)
                w.contentView = nil
                (NSApp.delegate as? AppDelegate)?.showEditor()
            }
        })
    }

    fileprivate static func teardown() {
        model?.stopAudio()
        model?.onFinish = nil
        if let k = keyMonitor { NSEvent.removeMonitor(k); keyMonitor = nil }
        if let o = activeObserver { NotificationCenter.default.removeObserver(o); activeObserver = nil }
        model = nil
        window = nil
    }

    private final class WindowDelegate: NSObject, NSWindowDelegate {
        func windowWillClose(_ notification: Notification) {
            MainActor.assumeIsolated {
                guard let w = OnboardingWindow.window else { return }
                UserDefaults.standard.set(true, forKey: OnboardingWindow.doneKey)
                OnboardingWindow.teardown()
                w.contentView = nil
            }
        }
    }
}

// MARK: - Model

@MainActor
final class OnboardingModel: ObservableObject {
    enum Phase: Equatable {
        /// The notch before it grows.
        case closed
        /// "Say: Hello, Halo."
        case say
        /// "That's it."
        case done
    }

    /// How Halo is (or isn't) hearing you.
    enum Ear: Equatable {
        case idle
        /// The system microphone prompt is up.
        case asking
        /// The speech engine is starting (the first run may fetch the on-device model).
        case warming
        case listening
        /// Voice follow can't run here; the words light at a steady pace instead.
        case steady
        /// Halo can't listen until something changes in System Settings.
        case blocked(Block)
    }

    enum Block: Equatable {
        case microphone, speech, noMicrophone, microphoneFailed
        var line: String {
            switch self {
            case .microphone: "The microphone is off for Halo in System Settings."
            case .speech: "Speech recognition is off for Halo in System Settings."
            case .noMicrophone: "No microphone found. Plug one in and try again."
            case .microphoneFailed: "The microphone didn't start. Check the input in Sound settings."
            }
        }
        /// The one thing to do about it.
        var action: String {
            switch self {
            case .microphone, .speech: "Open System Settings"
            case .noMicrophone, .microphoneFailed: "Try again"
            }
        }
        var error: SpeechEngineError {
            switch self {
            case .microphone: .microphoneDenied
            case .speech: .speechRecognitionDenied
            case .noMicrophone: .noMicrophone
            case .microphoneFailed: .microphoneFailed("")
            }
        }
    }

    /// What you say. "Say:" sits in front, quieter; these are the words that light.
    static let phrase = ["Hello,", "Halo."]
    static let prompt = "Say:"
    static let reply = ["That's", "it."]

    @Published var phase: Phase = .closed
    @Published var ear: Ear = .idle
    /// How many words of `phrase` are lit.
    @Published var lit = 0
    @Published var level: Float = 0
    /// Speech engine trouble while listening, in its own words.
    @Published var status: String?
    /// The engine has been warming up long enough to say so.
    @Published var slowStart = false

    var onFinish: (() -> Void)?

    private let live: Bool
    private var tracker = ScriptTracker(script: OnboardingModel.phrase.joined(separator: " "))
    private var engine: SpeechEngine?
    private var timers: [Timer] = []
    private var began = false
    private var attempt = 0

    init(live: Bool) { self.live = live }

    var allLit: Bool { lit >= Self.phrase.count }

    // MARK: Flow

    func begin() {
        guard live, !began else { return }
        began = true
        after(0.25) { withAnimation(HaloMotion.notch) { self.phase = .say } }
        // Ask for the microphone once the words are there to read, so the prompt has its reason on screen.
        after(0.95) { self.listen() }
    }

    /// ↩: skip, or once it's done, straight to Home.
    func primary() {
        if allLit { onFinish?() } else { skip() }
    }

    /// "Skip": the words light without listening, then the same ending.
    func skip() {
        guard !allLit else { return }
        stopAudio()
        withAnimation(HaloMotion.ui) { ear = .idle }
        if phase == .closed { withAnimation(HaloMotion.notch) { phase = .say } }
        lightRest(every: 0.16)
    }

    /// The app came back to the front (maybe from System Settings): listen if it's allowed now.
    func retryIfAllowed() {
        guard case .blocked(let b) = ear, b == .microphone || b == .speech else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        listen()
    }

    /// The button under a blocked line: System Settings for a permission, another go for hardware.
    func resolve() {
        guard case .blocked(let b) = ear else { return }
        switch b {
        case .microphone, .speech: SpeechPermissions.openSettings(for: b.error)
        case .noMicrophone, .microphoneFailed: listen()
        }
    }

    // MARK: Listening

    func listen() {
        guard live, phase == .say, !allLit else { return }
        stopEngine()
        status = nil
        attempt += 1
        let mine = attempt
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .denied, .restricted: block(.microphone); return
        case .notDetermined: ear = .asking
        default: ear = .warming
        }
        Task { @MainActor in
            do { try await SpeechPermissions.ensureMicrophone() } catch {
                guard mine == self.attempt else { return }
                self.block(.microphone); return
            }
            guard mine == self.attempt, self.phase == .say else { return }
            self.startEngine(mine)
        }
    }

    private func startEngine(_ mine: Int) {
        withAnimation(HaloMotion.ui) { ear = .warming }
        slowStart = false
        after(1.6) { if self.ear == .warming, mine == self.attempt { withAnimation(HaloMotion.ui) { self.slowStart = true } } }
        tracker = ScriptTracker(script: Self.phrase.joined(separator: " "))
        let e = SpeechEngineFactory.make()
        e.onTranscript = { [weak self] u in
            guard let self, self.phase == .say else { return }
            if self.ear == .warming { withAnimation(HaloMotion.ui) { self.ear = .listening } }
            // Forgiving on purpose: this is a hello, not a test. Any word you say lights the next one.
            let heard = u.text.split(whereSeparator: \.isWhitespace).count
            self.light(upTo: max(self.tracker.ingest(u), min(heard, Self.phrase.count)))
        }
        e.onLevel = { [weak self] l in
            guard let self else { return }
            self.level = l
            if self.ear == .warming { withAnimation(HaloMotion.ui) { self.ear = .listening } }
        }
        e.onError = { [weak self] msg in self?.status = msg.isEmpty ? nil : msg }
        e.setVocabulary(["Halo"])
        engine = e
        Task { @MainActor in
            do { try await e.start(localeIdentifier: AppModel.shared.settings.localeIdentifier) }
            catch {
                guard mine == self.attempt, self.phase == .say else { return }
                self.stopEngine()
                switch error as? SpeechEngineError {
                case .microphoneDenied: self.block(.microphone)
                case .speechRecognitionDenied: self.block(.speech)
                case .noMicrophone: self.block(.noMicrophone)
                case .microphoneFailed: self.block(.microphoneFailed)
                default: self.steady()
                }
            }
        }
    }

    private func block(_ b: Block) {
        stopEngine()
        withAnimation(HaloMotion.ui) { ear = .blocked(b) }
    }

    /// No voice follow on this Mac (no on-device model for the language, or the recognizer failed): show what
    /// steady pace looks like instead, and carry on.
    private func steady() {
        AppModel.shared.settings.followMode = .autoScroll
        withAnimation(HaloMotion.ui) { ear = .steady }
        after(0.9) { self.lightRest(every: 0.45) }
    }

    private func lightRest(every interval: TimeInterval) {
        guard !allLit else { return }
        guard live else { lit = Self.phrase.count; return }
        light(upTo: lit + 1)
        after(interval) { self.lightRest(every: interval) }
    }

    private func light(upTo n: Int) {
        let target = min(Self.phrase.count, n)
        guard target > lit else { return }
        lit = target
        HaloHaptics.levelChange()
        guard allLit else { return }
        stopEngine()
        // A beat on the lit words, then the reply.
        after(0.75) {
            HaloSound.play(.select)
            withAnimation(HaloMotion.notch) { self.phase = .done }
        }
        // Then it folds back into the notch and Home takes over.
        after(2.1) { withAnimation(NotchMotion.retract) { self.phase = .closed } }
        after(2.45) { self.onFinish?() }
    }

    private func stopEngine() {
        engine?.stop(); engine = nil
        level = 0
    }

    func stopAudio() {
        attempt += 1
        stopEngine()
        timers.forEach { $0.invalidate() }; timers = []
    }

    private func after(_ s: TimeInterval, _ f: @escaping @MainActor () -> Void) {
        guard live else { return }
        let t = Timer(timeInterval: s, repeats: false) { _ in MainActor.assumeIsolated { f() } }
        RunLoop.main.add(t, forMode: .common)
        timers.append(t)
    }
}

// MARK: - View

struct OnboardingView: View {
    @ObservedObject var model: OnboardingModel

    var body: some View {
        ZStack(alignment: .top) {
            VoidBackground()
            SoftStageLight(intensity: lightIntensity, level: listening ? CGFloat(min(1, model.level * 1.6)) : 0,
                           reach: 230)
                .animation(.easeOut(duration: 0.6), value: lightIntensity)
            VStack(spacing: 0) {
                OnboardingNotch(model: model)
                below
                    .padding(.top, 24)
                    .frame(maxWidth: 400)
                Spacer(minLength: 0)
            }
            skip
        }
        .frame(width: OnboardingWindow.size.width, height: OnboardingWindow.size.height)
        .environment(\.colorScheme, .dark)
    }

    private var listening: Bool { model.ear == .listening && model.phase == .say && !model.allLit }

    /// The lens warms as the notch opens, and blooms once it has heard you.
    private var lightIntensity: CGFloat {
        switch model.phase {
        case .closed: 0.6
        case .say: model.allLit ? 1.35 : 1
        case .done: 1.35
        }
    }

    /// One plain line under the notch, only when there's something to do about it.
    @ViewBuilder private var below: some View {
        ZStack(alignment: .top) {
            if let line {
                VStack(spacing: 10) {
                    Text(line)
                        .font(LightType.body)
                        .foregroundStyle(LightColor.ink2)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if case .blocked(let b) = model.ear {
                        Button(b.action) { model.resolve() }
                            .buttonStyle(OnboardingTextButton(prominent: true))
                    }
                }
                .id(line)
                .transition(.haloRise)
            }
        }
        .animation(HaloMotion.ui, value: line)
    }

    private var line: String? {
        guard model.phase == .say, !model.allLit else { return nil }
        switch model.ear {
        case .blocked(let b): return b.line
        case .steady: return "No voice follow on this Mac, so Halo moves at a steady pace."
        case .warming where model.slowStart: return "Getting ready to listen. The first time takes a moment."
        case .listening: return model.status
        default: return nil
        }
    }

    private var skip: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                Button("Skip") { model.skip() }
                    .buttonStyle(OnboardingTextButton())
                    .accessibilityHint("Shows the rest without listening, then opens your scripts")
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 16)
        .opacity(model.phase == .done || model.allLit ? 0 : 1)
        .animation(HaloMotion.ui, value: model.allLit)
    }
}

// MARK: - The notch

/// The notch at the top of the window, with the camera lens in its top band like the hardware. Closed it's the
/// bare 200×34 lens notch; it opens just wide enough for its line. While Halo listens, its lower edge rides your
/// voice by a few points.
private struct OnboardingNotch: View {
    @ObservedObject var model: OnboardingModel

    static let textSize: CGFloat = 26
    static let inset: CGFloat = 24
    static let band = NotchMetrics.collapsed.height
    static let bottom: CGFloat = 22

    private var words: [String] {
        switch model.phase {
        case .closed: []
        case .say: [OnboardingModel.prompt] + OnboardingModel.phrase
        case .done: OnboardingModel.reply
        }
    }

    private var listening: Bool { model.ear == .listening && model.phase == .say && !model.allLit }

    var body: some View {
        let size = Self.size(for: words, voice: listening ? CGFloat(min(1, model.level * 1.6)) : 0)
        let shape = NotchShape(shoulder: NotchMetrics.shoulder, bottomRadius: NotchMetrics.radius(for: size.height))
        ZStack(alignment: .top) {
            shape.fill(HaloColor.glass)
            // The lens and its LED, right of centre in the top band (as `LensNotch` draws them).
            HStack(spacing: 6) {
                CameraLens(diameter: 9)
                Circle().fill(Color.white.opacity(0.06)).frame(width: 3, height: 3)
            }
            .frame(height: Self.band)
            .offset(x: 14, y: -1)
            ZStack {
                if model.phase == .say {
                    SayLine(lit: model.lit, dim: isBlocked)
                        .transition(.haloRise)
                } else if model.phase == .done {
                    NotchWords(words: OnboardingModel.reply, brightness: { _ in .white })
                        .transition(.haloRise)
                }
            }
            .padding(.top, Self.band)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(shape)
        .overlay(shape.stroke(HaloColor.notchEdge, lineWidth: 1).mask(Rectangle().padding(.top, 2)))
        .animation(HaloMotion.notch, value: words)
        .animation(HaloMotion.ballistics, value: model.level)
        .accessibilityElement(children: .combine)
    }

    private var isBlocked: Bool { if case .blocked = model.ear { return true }; return false }

    static func size(for words: [String], voice: CGFloat) -> CGSize {
        guard !words.isEmpty else { return NotchMetrics.collapsed }
        let w = PrompterText.naturalWidth(words, size: textSize) + 2
        return CGSize(width: w + 2 * inset + 2 * NotchMetrics.shoulder,
                      height: band + PrompterText.height(lines: 1, size: textSize) + bottom + 5 * voice)
    }
}

/// "Say: Hello, Halo." "Say:" stays quiet; the phrase lights word by word.
private struct SayLine: View {
    var lit: Int
    /// Halo can't listen right now: the phrase dims to the "already read" level.
    var dim: Bool

    var body: some View {
        NotchWords(words: [OnboardingModel.prompt] + OnboardingModel.phrase) { i in
            if i == 0 { return dim ? .read : .quiet }
            if i - 1 < lit { return .lit }
            return dim ? .read : .ahead
        }
    }
}

/// Words on the notch at prompter size, each at one of the notch's levels of white. A word that lights blooms
/// briefly (white light, never colour), then settles to the steady 6 pt bloom.
private struct NotchWords: View {
    enum Level: Equatable { case quiet, read, ahead, lit, white }
    var words: [String]
    var brightness: (Int) -> Level

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(words.enumerated()), id: \.offset) { i, w in
                LitWord(text: w + (i == words.count - 1 ? "" : " "), level: brightness(i))
            }
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement()
        .accessibilityLabel(words.joined(separator: " "))
    }
}

private struct LitWord: View {
    var text: String
    var level: NotchWords.Level

    var body: some View {
        let on = level == .lit
        let reduce = HaloMotion.reduceMotion
        Text(text)
            .font(HaloFont.prompter(OnboardingNotch.textSize))
            .tracking(HaloFont.prompterTracking)
            .foregroundStyle(color)
            .animation(.easeOut(duration: 0.28), value: level)
            .keyframeAnimator(initialValue: on ? 6.0 : 0.0, trigger: on) { view, r in
                // The same two-shadow bloom as `haloBloom`, driven by the keyframes.
                view.shadow(color: .white.opacity(r > 0.1 && !reduce ? 0.5 : 0), radius: r * 0.45)
                    .shadow(color: .white.opacity(r > 0.1 && !reduce ? 0.28 : 0), radius: r)
            } keyframes: { _ in
                if on {
                    CubicKeyframe(14, duration: 0.16)
                    CubicKeyframe(6, duration: 0.5)
                } else {
                    LinearKeyframe(0, duration: 0.2)
                }
            }
    }

    private var color: Color {
        switch level {
        case .quiet: HaloColor.notchInk2
        case .read: HaloColor.wordRead
        case .ahead: HaloColor.wordAhead
        case .lit, .white: HaloColor.wordNow
        }
    }
}

/// A plain text button: ink2 (or ink when it's the thing to do), a faint fill on hover. No pill, no border.
private struct OnboardingTextButton: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration, prominent: prominent) }

    private struct Label: View {
        let configuration: Configuration
        var prominent: Bool
        @State private var hover = false
        var body: some View {
            configuration.label
                .font(prominent ? LightType.body.weight(.semibold) : LightType.body)
                .foregroundStyle(prominent || hover ? LightColor.ink : LightColor.ink2)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hover ? Color.white.opacity(0.05) : .clear))
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
                .animation(HaloMotion.hover, value: hover)
        }
    }
}
