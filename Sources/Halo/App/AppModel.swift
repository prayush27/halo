import Foundation
import QuartzCore
import Combine
import HaloCore

/// Central state. Everything UI-facing reads from here; integrations call into the public methods.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    // MARK: Library
    @Published var documents: [ScriptDocument]
    @Published var selectedID: UUID?
    @Published var settings: HaloSettings { didSet { if settings != oldValue { store.save(settings); onSettingsChanged?(); applyLiveSpeechSettings(from: oldValue) } } }

    // MARK: Live session
    @Published private(set) var isLive = false
    @Published private(set) var liveDocument: ScriptDocument?
    @Published var isPaused = false { didSet { if isPaused != oldValue { notePauseChange() } } }
    @Published private(set) var isSpeaking = false
    @Published private(set) var inputLevel: Float = 0
    /// Script mode: index of the next word to say.
    @Published private(set) var position = 0
    @Published private(set) var words: [ScriptWord] = []
    /// Points mode.
    @Published private(set) var pointStates: [PointState] = []
    @Published private(set) var elapsed: TimeInterval = 0
    @Published var statusMessage: String?
    /// Height of the notch on the prompter's screen (0 if none); the view pads its content below it.
    @Published var notchHeight: CGFloat = 0

    /// Called by the overlay controller to re-layout when settings change.
    var onSettingsChanged: (() -> Void)?
    /// Observers that want every transcript update (rehearsal stats, etc.).
    var transcriptObservers: [(TranscriptUpdate) -> Void] = []

    let store: Store
    private(set) var speech: SpeechEngine = SpeechEngineFactory.make()
    private var scriptTracker: ScriptTracker?
    /// Points mode runs its (NaturalLanguage / embedding) matching on a serial background queue so it never
    /// costs a display frame; results come back to the main thread in order.
    private var pointsTracker: PointsTracker?
    private let pointsQueue = DispatchQueue(label: "halo.points-tracker", qos: .userInitiated)
    private var pointsOpSeq = 0
    private var pointsAppliedSeq = 0
    private var lastLevelPublish: CFTimeInterval = 0
    private var lastLevelAt: CFTimeInterval = 0
    private var startDate: Date?
    /// Pause accounting: time spent paused doesn't count toward `elapsed`.
    private var pausedAt: Date?
    private var pausedTotal: TimeInterval = 0
    private var lastVoiceAt: Date = .distantPast
    private var ticker: Timer?
    private var autoScrollCarry: Double = 0
    /// `--demo` (script mode): realistic bursty recognizer stand-in instead of the microphone.
    private var simulator: SpeechSimulator?
    static let simulatedDemo: Bool = {
        let a = CommandLine.arguments
        return a.contains("--demo") && !a.contains("--demo-steady")
    }()
    /// The first-run tour's go-live: the next `start` uses the simulated speaker instead of the microphone
    /// (it begins reading once the count-in is over). Consumed by that start.
    var simulateNextStart = false
    /// The tour's simulated run follows the voice whatever the saved follow mode is.
    private var tourSimulating = false

    private init() {
        let s = Store()
        store = s
        documents = s.loadDocuments()
        settings = s.loadSettings()
        selectedID = documents.first?.id
    }

    var selectedDocument: ScriptDocument? {
        get { documents.first { $0.id == selectedID } }
        set {
            guard let newValue, let i = documents.firstIndex(where: { $0.id == newValue.id }) else { return }
            documents[i] = newValue
            documents[i].updatedAt = Date()
            store.scheduleSave(documents) // every keystroke lands here: coalesce the writes
        }
    }

    // MARK: Library editing

    @discardableResult
    func newDocument(title: String = "Untitled", body: String = "", mode: PromptMode = .script) -> ScriptDocument {
        let doc = ScriptDocument(title: title, body: body, mode: mode)
        documents.insert(doc, at: 0)
        selectedID = doc.id
        store.save(documents)
        return doc
    }

    func deleteDocument(_ id: UUID) {
        documents.removeAll { $0.id == id }
        if documents.isEmpty { documents = [ScriptDocument.welcome] }
        if selectedID == id { selectedID = documents.first?.id }
        store.save(documents)
    }

    func saveDocuments() { store.save(documents) }

    // MARK: Session control

    func start(_ doc: ScriptDocument? = nil) {
        guard var doc = doc ?? selectedDocument else { return }
        if Self.simulatedDemo, CommandLine.arguments.contains("--demo-long"), doc.mode == .script {
            doc = ScriptDocument(title: doc.title, body: Array(repeating: doc.body, count: 40).joined(separator: "\n\n"), mode: .script)
        }
        let simulate = Self.simulatedDemo || simulateNextStart
        let tourRun = simulateNextStart
        simulateNextStart = false
        if isLive { stop() }
        tourSimulating = tourRun
        liveDocument = doc
        install(doc)
        isPaused = false
        isLive = true
        startDate = Date(); pausedAt = nil; pausedTotal = 0
        elapsed = 0
        startTicker()
        OverlayController.shared.show()
        if simulate, doc.mode == .script {
            // The tour shows the real count-in; the simulated speaker starts reading as the text arrives.
            // (The speaker takes ~0.6 s to say its first word, so it starts that much before the text arrives.)
            let delay = tourRun && DebugFlags.countIn ? 0.5 + Double(NotchMotion.tickCount - 1) * NotchMotion.tickInterval + 0.3 - 0.6 : 0
            if delay == 0 { startSimulator(); return }
            let id = doc.id
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.isLive, self.liveDocument?.id == id, self.simulator == nil else { return }
                    self.startSimulator()
                }
            }
            return
        }
        if settings.followMode != .manual { startListening() }
    }

    /// Set up trackers for a live document.
    private func install(_ doc: ScriptDocument) {
        switch doc.mode {
        case .script:
            let t = ScriptTracker(script: doc.body)
            scriptTracker = t
            words = t.words
            commitFollow(manual: true)
            position = 0
            pointsTracker = nil
            pointStates = []
        case .points:
            let p = PointsTracker(points: doc.points)
            pointsTracker = p
            pointsOpSeq += 1; pointsAppliedSeq = pointsOpSeq
            pointStates = p.states
            scriptTracker = nil
            words = []
            position = 0
        }
    }

    func stop() {
        store.flushPending()
        simulator?.stop(); simulator = nil
        tourSimulating = false
        speech.stop()
        ticker?.invalidate(); ticker = nil
        if startDate != nil { elapsed = activeElapsed }
        isLive = false
        isSpeaking = false
        OverlayController.shared.hide()
        FrameProbe.shared.flush()
    }

    func togglePause() {
        isPaused.toggle()
        if simulator != nil { return }
        if isPaused { speech.stop() } else if settings.followMode != .manual { startListening() }
    }

    /// Restart the current live document from the top.
    func restart() {
        if let t = scriptTracker { t.reset(); commitFollow(manual: true); position = 0 }
        if pointsTracker != nil { pointsSync { $0.reset() } }
        startDate = Date(); elapsed = 0
        pausedAt = isPaused ? startDate : nil; pausedTotal = 0
    }

    /// Time live since `startDate`, not counting pauses.
    private var activeElapsed: TimeInterval {
        guard let startDate else { return 0 }
        return max(0, (pausedAt ?? Date()).timeIntervalSince(startDate) - pausedTotal)
    }

    private func notePauseChange() {
        if isPaused { pausedAt = Date() }
        else if let p = pausedAt { pausedTotal += Date().timeIntervalSince(p); pausedAt = nil }
    }

    // MARK: Manual navigation (always available, even with the mic muted)

    /// Move by whole sentences (negative = back).
    func stepSentence(_ delta: Int) {
        if let t = scriptTracker, !words.isEmpty {
            let cur = min(position, words.count - 1)
            let s = words[cur].sentence + delta
            let target = words.firstIndex { $0.sentence >= s } ?? words.count
            t.moveTo(delta < 0 && s < 0 ? 0 : target)
            commitFollow(manual: true)
            position = t.position
        } else if pointsTracker != nil {
            pointsSync { p in
                let cur = p.states.firstIndex { $0.status == .current } ?? p.states.count
                if delta > 0, cur < p.states.count { p.markCovered(cur) }
                else if delta < 0 { p.focus(max(0, cur - 1)) }
            }
        }
    }

    func jump(toWord index: Int) {
        guard let t = scriptTracker else { return }
        t.moveTo(index)
        commitFollow(manual: true)
        position = t.position
    }

    func markPoint(_ id: Int) { pointsSync { $0.markCovered(id) } }
    func focusPoint(_ id: Int) { pointsSync { $0.focus(id) } }

    /// Replace the live content (used by slide sync to swap in the current slide's notes).
    func loadLive(body: String, title: String, mode: PromptMode) {
        let doc = ScriptDocument(title: title, body: body, mode: mode)
        let wasListening = speech.isRunning
        liveDocument = doc
        install(doc)
        if !isLive {
            isPaused = false
            isLive = true; startDate = Date(); pausedAt = nil; pausedTotal = 0; elapsed = 0
            startTicker(); OverlayController.shared.show()
            if settings.followMode != .manual, !wasListening { startListening() }
        }
        // Already listening: bias recognition to the new content's names and jargon.
        if wasListening { speech.setVocabulary(SpeechVocabulary.candidates(from: body)) }
    }

    // MARK: Follow signal (read by the prompter every frame, outside SwiftUI)

    /// Publish what produced the tracker's current position. Call before assigning `position`, so the
    /// prompter sees the matching hints when SwiftUI hands it the new position.
    private func commitFollow(manual: Bool) {
        guard let t = scriptTracker else { return }
        LiveFollowSignal.shared.commit(event: manual ? .none : t.lastEvent, manual: manual,
                                       lookahead: t.lookahead, sentenceEnd: t.currentSentenceRange.upperBound)
    }

    // MARK: Points (off the main thread)

    /// Run a mutation on the points tracker synchronously (user actions) and publish the result.
    private func pointsSync(_ body: (PointsTracker) -> Void) {
        guard let p = pointsTracker else { return }
        pointsOpSeq += 1
        let seq = pointsOpSeq
        let states = pointsQueue.sync { () -> [PointState] in body(p); return p.states }
        applyPoints(states, seq: seq)
    }

    private func pointsIngest(_ update: TranscriptUpdate) {
        guard let p = pointsTracker else { return }
        pointsOpSeq += 1
        let seq = pointsOpSeq
        let box = UncheckedBox(p)
        pointsQueue.async { [weak self] in
            let states = FrameProbe.enabled ? Self.timed { box.value.ingest(update) } : box.value.ingest(update)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.pointsTracker === box.value else { return }
                    self.applyPoints(states, seq: seq)
                }
            }
        }
    }

    private func applyPoints(_ states: [PointState], seq: Int) {
        guard seq > pointsAppliedSeq else { return }   // a newer result already landed
        pointsAppliedSeq = seq
        if states != pointStates { pointStates = states }
    }

    nonisolated private static func timed<R>(_ body: () -> R) -> R {
        let a = CACurrentMediaTime()
        let r = body()
        let d = (CACurrentMediaTime() - a) * 1000
        if d > 4 { FileHandle.standardError.write("[frame-stats] points ingest \(String(format: "%.1f", d)) ms (off-main)\n".data(using: .utf8)!) }
        return r
    }

    // MARK: Speech

    /// Follow mode or language changed mid-session: start, stop or restart the mic to match (manual = no mic).
    private func applyLiveSpeechSettings(from old: HaloSettings) {
        guard isLive, !isPaused, simulator == nil else { return }
        let wantsMic = settings.followMode != .manual
        let hadMic = old.followMode != .manual
        let localeChanged = old.localeIdentifier != settings.localeIdentifier
        guard wantsMic != hadMic || (wantsMic && localeChanged) else { return }
        speech.stop()
        if wantsMic { startListening() }
    }

    private func startListening() {
        speech.onTranscript = { [weak self] u in self?.handle(u) }
        speech.onLevel = { [weak self] l in self?.handleLevel(l) }
        speech.onError = { [weak self] msg in self?.statusMessage = msg.isEmpty ? nil : msg } // [Speech] "" clears a status
        speech.setVocabulary(SpeechVocabulary.candidates(from: liveDocument?.body ?? "")) // [Speech] bias recognition to script names/jargon
        Task {
            do { try await speech.start(localeIdentifier: settings.localeIdentifier) }
            catch { statusMessage = error.localizedDescription }
        }
    }

    func handle(_ update: TranscriptUpdate) {
        // In the simulated demo the steady DemoDriver feed is replaced by the realistic simulator.
        guard simulator == nil else { return }
        ingest(update)
    }

    private func startSimulator() {
        let seed = CommandLine.arguments.first { $0.hasPrefix("--demo-seed=") }.flatMap { UInt64($0.dropFirst(12)) } ?? 7
        let sim = SpeechSimulator(words: words, seed: seed,
                                  feed: { [weak self] u in self?.ingest(u) },
                                  level: { [weak self] l in self?.handleLevel(l) },
                                  isPaused: { [weak self] in self?.isPaused ?? true })
        simulator = sim
        sim.start()
    }

    private func ingest(_ update: TranscriptUpdate) {
        guard isLive, !isPaused else { return }
        lastVoiceAt = Date()
        // Engines without a level meter: a transcript is the only evidence of voice.
        if CACurrentMediaTime() - lastLevelAt > 1 { LiveFollowSignal.shared.heardVoice() }
        transcriptObservers.forEach { $0(update) }
        guard settings.followMode == .voice || tourSimulating else { return }
        if let t = scriptTracker {
            let p = FrameProbe.shared.measure("tracker.ingest") { t.ingest(update) }
            if p != position { commitFollow(manual: false); position = p }
        }
        if pointsTracker != nil { pointsIngest(update) }
    }

    private func handleLevel(_ level: Float) {
        let now = CACurrentMediaTime()
        lastLevelAt = now
        if level > PrompterTuning.voiceLevel { lastVoiceAt = Date(); LiveFollowSignal.shared.heardVoice() }
        // The meter only needs ~30 Hz; publishing every audio buffer re-renders every observer of the model.
        if now - lastLevelPublish > 1.0 / 30 || (level == 0 && inputLevel != 0) {
            lastLevelPublish = now
            if abs(level - inputLevel) > 0.01 || level == 0 { inputLevel = level }
        }
    }

    private func startTicker() {
        ticker?.invalidate()
        let t = Timer(timeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func tick() {
        guard isLive else { return }
        // The timer shows whole seconds: publish only when the second changes.
        if startDate != nil, !isPaused {
            let e = activeElapsed
            if Int(e) != Int(elapsed) { elapsed = e }
        }
        let speaking = Date().timeIntervalSince(lastVoiceAt) < settings.silenceHold
        if speaking != isSpeaking { isSpeaking = speaking; FrameProbe.shared.speaking = speaking }
        // Steady scroll: advance at WPM only while the speaker is talking (the prompter glides between steps).
        if settings.followMode == .autoScroll, !isPaused, speaking, let t = scriptTracker, !t.isFinished {
            autoScrollCarry += settings.autoScrollWPM / 60.0 / 20.0
            if autoScrollCarry >= 1 {
                let n = Int(autoScrollCarry); autoScrollCarry -= Double(n)
                t.moveTo(t.position + n)
                LiveFollowSignal.shared.commit(event: .advanced(from: position, to: t.position), manual: false,
                                               lookahead: t.lookahead, sentenceEnd: t.currentSentenceRange.upperBound)
                position = t.position
            }
        }
    }
}

/// Hands a non-Sendable reference to the points queue (it is only ever touched there or under `sync`).
private final class UncheckedBox<V: AnyObject>: @unchecked Sendable {
    let value: V
    init(_ v: V) { value = v }
}
