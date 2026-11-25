import Foundation
import Combine
import HaloCore

/// Central state. Everything UI-facing reads from here; integrations call into the public methods.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    // MARK: Library
    @Published var documents: [ScriptDocument]
    @Published var selectedID: UUID?
    @Published var settings: HaloSettings { didSet { if settings != oldValue { store.save(settings); onSettingsChanged?() } } }

    // MARK: Live session
    @Published private(set) var isLive = false
    @Published private(set) var liveDocument: ScriptDocument?
    @Published var isPaused = false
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

    let store = Store()
    private(set) var speech: SpeechEngine = SpeechEngineFactory.make()
    private var scriptTracker: ScriptTracker?
    private var pointsTracker: PointsTracker?
    private var startDate: Date?
    private var lastVoiceAt: Date = .distantPast
    private var ticker: Timer?
    private var autoScrollCarry: Double = 0

    private init() {
        let s = Store()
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
            store.save(documents)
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
        guard let doc = doc ?? selectedDocument else { return }
        if isLive { stop() }
        liveDocument = doc
        switch doc.mode {
        case .script:
            let t = ScriptTracker(script: doc.body)
            scriptTracker = t
            words = t.words
            position = 0
            pointsTracker = nil
            pointStates = []
        case .points:
            let p = PointsTracker(points: doc.points)
            pointsTracker = p
            pointStates = p.states
            scriptTracker = nil
            words = []
            position = 0
        }
        isPaused = false
        isLive = true
        startDate = Date()
        elapsed = 0
        startTicker()
        OverlayController.shared.show()
        if settings.followMode != .manual { startListening() }
    }

    func stop() {
        speech.stop()
        ticker?.invalidate(); ticker = nil
        isLive = false
        isSpeaking = false
        OverlayController.shared.hide()
    }

    func togglePause() {
        isPaused.toggle()
        if isPaused { speech.stop() } else if settings.followMode != .manual { startListening() }
    }

    /// Restart the current live document from the top.
    func restart() {
        scriptTracker?.reset(); position = 0
        pointsTracker?.reset(); pointStates = pointsTracker?.states ?? []
        startDate = Date(); elapsed = 0
    }

    // MARK: Manual navigation (always available, even with the mic muted)

    /// Move by whole sentences (negative = back).
    func stepSentence(_ delta: Int) {
        if let t = scriptTracker, !words.isEmpty {
            let cur = min(position, words.count - 1)
            let s = words[cur].sentence + delta
            let target = words.firstIndex { $0.sentence >= s } ?? words.count
            t.moveTo(delta < 0 && s < 0 ? 0 : target)
            position = t.position
        } else if let p = pointsTracker {
            let cur = p.states.firstIndex { $0.status == .current } ?? p.states.count
            if delta > 0, cur < p.states.count { p.markCovered(cur) }
            else if delta < 0 { p.focus(max(0, cur - 1)) }
            pointStates = p.states
        }
    }

    func jump(toWord index: Int) {
        scriptTracker?.moveTo(index)
        position = scriptTracker?.position ?? position
    }

    func markPoint(_ id: Int) { pointsTracker?.markCovered(id); pointStates = pointsTracker?.states ?? [] }
    func focusPoint(_ id: Int) { pointsTracker?.focus(id); pointStates = pointsTracker?.states ?? [] }

    /// Replace the live content (used by slide sync to swap in the current slide's notes).
    func loadLive(body: String, title: String, mode: PromptMode) {
        let doc = ScriptDocument(title: title, body: body, mode: mode)
        let wasListening = speech.isRunning
        liveDocument = doc
        switch mode {
        case .script:
            let t = ScriptTracker(script: body); scriptTracker = t; words = t.words; position = 0
            pointsTracker = nil; pointStates = []
        case .points:
            let p = PointsTracker(points: doc.points); pointsTracker = p; pointStates = p.states
            scriptTracker = nil; words = []; position = 0
        }
        if !isLive {
            isLive = true; startDate = Date(); startTicker(); OverlayController.shared.show()
            if settings.followMode != .manual, !wasListening { startListening() }
        }
    }

    // MARK: Speech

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
        guard isLive, !isPaused else { return }
        lastVoiceAt = Date()
        transcriptObservers.forEach { $0(update) }
        guard settings.followMode == .voice else { return }
        if let t = scriptTracker { position = t.ingest(update) }
        if let p = pointsTracker { pointStates = p.ingest(update) }
    }

    private func handleLevel(_ level: Float) {
        inputLevel = level
        if level > 0.06 { lastVoiceAt = Date() }
    }

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        guard isLive else { return }
        if let startDate, !isPaused { elapsed = Date().timeIntervalSince(startDate) }
        let speaking = Date().timeIntervalSince(lastVoiceAt) < settings.silenceHold
        if speaking != isSpeaking { isSpeaking = speaking }
        // Steady scroll: advance at WPM only while the speaker is talking.
        if settings.followMode == .autoScroll, !isPaused, speaking, let t = scriptTracker, !t.isFinished {
            autoScrollCarry += settings.autoScrollWPM / 60.0 / 20.0
            if autoScrollCarry >= 1 {
                let n = Int(autoScrollCarry); autoScrollCarry -= Double(n)
                t.moveTo(t.position + n); position = t.position
            }
        }
    }
}
