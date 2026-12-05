import AVFoundation
import AppKit
import Combine
import HaloCore

/// Practice on camera: a normal live session that also films you, then opens the movie beside the script.
///
/// Going live works exactly as usual (the prompter, voice follow, the tally dot). Alongside it this records the
/// camera and microphone, and notes when each word came up and what the recognizer heard, so the movie can be
/// played back in step with the script. If there's no camera, or Halo isn't allowed to use it, the run goes
/// ahead without video and says so once.
@MainActor
final class PracticeSession: ObservableObject {
    static let shared = PracticeSession()

    /// True from going live until the movie is closed.
    @Published private(set) var isRecording = false

    private struct Run {
        var doc: ScriptDocument
        var url: URL
        var sessionStart: Date
        var recordStart: Date?
        var positions: [PracticeTake.Sample] = []
        var heard: [PracticeTake.HeardWord] = []
        /// Index in `heard` where the recognizer's current (not yet final) segment begins.
        var segmentStart = 0
        var duration: TimeInterval = 0
        var report: RehearsalReport?
        var ended = false
    }

    private var run: Run?
    private var recorder: CameraRecorder?
    private var cancellables: Set<AnyCancellable> = []
    private var registered = false
    /// The report window's hook, set aside while a practice run is live (the playback window shows the report).
    private var heldOnReport: ((RehearsalReport) -> Void)?
    private var holdingReport = false

    private var model: AppModel { AppModel.shared }

    // MARK: Wiring

    func register() {
        guard !registered else { return }
        registered = true
        model.transcriptObservers.append { [weak self] u in MainActor.assumeIsolated { self?.ingest(u) } }
        model.$position.removeDuplicates().sink { [weak self] p in
            guard let self, self.model.liveDocument?.mode != .points else { return }
            self.sample(p)
        }.store(in: &cancellables)
        model.$pointStates.sink { [weak self] states in
            guard let self, self.model.liveDocument?.mode == .points else { return }
            // The current point's first word is lit; points before it read as said.
            let i = states.firstIndex { $0.status != .covered && $0.status != .skipped } ?? states.count
            self.sample(Self.wordIndex(ofPoint: i, states: states) + (i < states.count ? 1 : 0))
        }.store(in: &cancellables)
        model.$isLive.removeDuplicates().dropFirst().sink { [weak self] live in
            guard let self, !live, self.run != nil, self.run?.ended == false else { return }
            // Let the rehearsal recorder finish its report first (it observes the same change).
            DispatchQueue.main.async { MainActor.assumeIsolated { self.sessionEnded() } }
        }.store(in: &cancellables)
    }

    // MARK: Start

    /// Go live with `doc` and film it. Asks for the camera the first time.
    func start(_ doc: ScriptDocument) {
        // One run at a time: asking again while filming stops the run (like the notch does).
        if run != nil { if model.isLive { model.stop() }; return }
        guard !ScriptStats(doc, wpm: model.deskWPM).isEmpty else { return }
        if model.isLive { model.stop() }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            begin(doc)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        // Said no just now: that's an answer, so go live without video and don't ask again.
                        granted ? PracticeSession.shared.begin(doc) : HomeView.goLive(doc)
                    }
                }
            }
        default:
            withoutCamera(doc, "Halo can\u{2019}t use the camera.",
                          "Turn on Halo in System Settings under Privacy & Security, Camera. Or go live now without video.",
                          offerSettings: true)
        }
    }

    /// No camera to film with: say so before going live, and let the person go on without video.
    private func withoutCamera(_ doc: ScriptDocument, _ message: String, _ info: String, offerSettings: Bool) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        alert.addButton(withTitle: "Go live without video")
        if offerSettings { alert.addButton(withTitle: "Open System Settings") }
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            HomeView.goLive(doc)
        case .alertSecondButtonReturn where offerSettings:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                NSWorkspace.shared.open(url)
            }
        default: break
        }
    }

    private func begin(_ doc: ScriptDocument) {
        guard CameraRecorder.camera != nil else {
            withoutCamera(doc, "No camera found.", "Connect a camera to film your practice runs. Or go live now without video.",
                          offerSettings: false)
            return
        }
        let url = PracticeLibrary.newMovieURL(title: doc.title)
        let rec = CameraRecorder()
        rec.onStarted = { date in PracticeSession.shared.recordingStarted(date) }
        rec.onFinished = { url, ok in PracticeSession.shared.recordingFinished(url, ok: ok) }
        recorder = rec
        holdReport()
        run = Run(doc: doc, url: url, sessionStart: Date())
        isRecording = true
        // A practice run starts from the top, wherever you left off reading.
        model.selectedID = doc.id
        model.start(doc)
        run?.sessionStart = Date()
        sample(doc.mode == .points ? 1 : 0)
        do { try rec.start(to: url) } catch {
            // The camera went away between the check and now: the run carries on without video.
            recorder = nil
            isRecording = false
            run = nil
            releaseReport()
            model.statusMessage = "No camera found, so this run isn\u{2019}t filmed."
        }
    }

    // MARK: During the run

    private var sessionTime: Double { run.map { Date().timeIntervalSince($0.sessionStart) } ?? 0 }

    private func sample(_ w: Int) {
        guard run != nil, run?.ended == false, model.isLive else { return }
        let t = sessionTime
        if let last = run?.positions.last, last.w == w { return }
        run?.positions.append(.init(t: t, w: w))
    }

    /// Stamps each newly heard word with the time it first appeared; later revisions of the same segment keep
    /// the time and update the word.
    private func ingest(_ u: TranscriptUpdate) {
        guard var r = run, !r.ended else { return }
        let t = sessionTime
        let words = TextNormalizer.words(u.text)
        for (i, w) in words.enumerated() {
            let idx = r.segmentStart + i
            if idx < r.heard.count { r.heard[idx].word = w } else { r.heard.append(.init(t: t, word: w)) }
        }
        if r.heard.count > r.segmentStart + words.count { r.heard.removeSubrange((r.segmentStart + words.count)...) }
        if u.isFinal { r.segmentStart = r.heard.count }
        run = r
    }

    /// Word index of the start of point `i` in the points text (one point per paragraph).
    static func wordIndex(ofPoint i: Int, states: [PointState]) -> Int {
        states.prefix(i).reduce(0) { $0 + TextNormalizer.tokenize($1.text).count }
    }

    // MARK: End

    private func recordingStarted(_ date: Date) {
        guard run != nil, run?.recordStart == nil else { return }
        run?.recordStart = date
        if run?.ended == true { recorder?.stop() }
    }

    private func sessionEnded() {
        guard var r = run, !r.ended else { return }
        r.ended = true
        r.duration = max(model.elapsed, Date().timeIntervalSince(r.sessionStart))
        // The recorder's report for this run, if it made one (runs under five seconds don't get one).
        if let rep = RehearsalRecorder.shared.lastReport, rep.date >= r.sessionStart { r.report = rep }
        run = r
        recorder?.stop()
    }

    private func recordingFinished(_ url: URL, ok: Bool) {
        defer { recorder = nil; isRecording = false; run = nil; releaseReport() }
        guard let r = run else { return }
        guard ok, let start = r.recordStart else {
            try? FileManager.default.removeItem(at: url)
            if let rep = r.report { heldOnReport?(rep) }
            model.statusMessage = "The camera didn\u{2019}t record this run."
            return
        }
        // A run stopped before the camera warmed up leaves a movie of a second or two: not worth keeping.
        guard r.duration >= 3 else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let take = PracticeTake(scriptID: r.doc.id, title: r.doc.title, mode: r.doc.mode,
                                text: PracticeTake.text(for: r.doc), moviePath: url.path, date: r.sessionStart,
                                duration: r.duration, videoOffset: start.timeIntervalSince(r.sessionStart),
                                positions: r.positions, heard: r.heard, report: r.report.map(StoredReport.init),
                                lookedAway: nil)
        PracticeLibrary.shared.add(take)
        PracticePlaybackWindow.show(take)
    }

    /// Practice runs show their report under the movie, not in the report window.
    private func holdReport() {
        guard !holdingReport else { return }
        holdingReport = true
        heldOnReport = RehearsalRecorder.shared.onReport
        RehearsalRecorder.shared.onReport = nil
    }

    private func releaseReport() {
        guard holdingReport else { return }
        holdingReport = false
        RehearsalRecorder.shared.onReport = heldOnReport
        heldOnReport = nil
    }
}
