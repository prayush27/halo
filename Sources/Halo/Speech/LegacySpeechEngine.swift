import Foundation
import AVFoundation
import Speech
import HaloCore

/// Fallback: `SFSpeechRecognizer` pinned to on-device recognition (`requiresOnDeviceRecognition = true`;
/// if the device can't do on-device for the locale we fail instead of silently using Apple's servers).
///
/// A recognition request degrades/ends after about a minute, so requests are rotated: at a pause after
/// ~20 s, or at the latest after ~50 s. The new request starts receiving audio *before* the old one is
/// ended, so no audio is dropped; the old task's final result is delivered first and the new task's
/// results are held back until then, keeping the segment contract (cumulative partials → final) intact.
@MainActor
final class LegacySpeechEngine: SpeechEngine {
    struct Options {
        var requestMicrophonePermission = true
        var softRotateAfter: TimeInterval = 20
        var hardRotateAfter: TimeInterval = 50
    }

    var onTranscript: ((TranscriptUpdate) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onError: ((String) -> Void)?
    var onInputEnded: (() -> Void)?
    private(set) var isRunning = false
    private(set) var activeDescription = ""

    private let options: Options
    private let makeInput: () -> AudioInput
    private var vocabulary: [String] = []
    private var generation = 0
    private var recognizer: SFSpeechRecognizer?
    private var input: AudioInput?
    private let sink = RequestSink()
    private var sessionStart = Date()
    private var rotationTimer: Timer?

    // Task bookkeeping.
    private var nextTaskID = 0
    private var tasks: [Int: SFSpeechRecognitionTask] = [:]
    private var currentTaskID = -1          // receiving audio
    private var currentTaskStarted = Date()
    private var emittingTaskID = 0          // whose results go out now (oldest unfinished)
    private var lastText: [Int: String] = [:]
    private var heldFinal: Set<Int> = []
    private var finalDeadline: [Int: Date] = [:]
    private var lastLoudAt = Date()
    private var recentErrors: [Date] = []

    init(options: Options = Options(), input: @escaping () -> AudioInput = { MicrophoneCapture() }) {
        self.options = options
        self.makeInput = input
    }

    func setVocabulary(_ words: [String]) { vocabulary = words }

    func start(localeIdentifier: String?) async throws {
        guard !isRunning else { return }
        generation += 1
        let gen = generation
        isRunning = true
        do {
            if options.requestMicrophonePermission { try await SpeechPermissions.ensureMicrophone() }
            try await SpeechPermissions.ensureSpeechRecognition()
            guard gen == generation else { return }

            let wanted = SpeechLocale.requested(localeIdentifier)
            guard let locale = SpeechLocale.bestMatch(for: wanted, in: Array(SFSpeechRecognizer.supportedLocales())),
                  let recognizer = SFSpeechRecognizer(locale: locale) else {
                throw SpeechEngineError.unsupportedLocale(SpeechLocale.displayName(wanted))
            }
            guard recognizer.supportsOnDeviceRecognition else {
                throw SpeechEngineError.onDeviceUnavailable(SpeechLocale.displayName(locale))
            }
            recognizer.defaultTaskHint = .dictation
            self.recognizer = recognizer
            activeDescription = "SFSpeechRecognizer (on-device) \(locale.identifier)"

            sessionStart = Date()
            beginTask()
            let meter = LevelMeter()
            let sink = self.sink
            let input = makeInput()
            self.input = input
            try input.start(buffers: { [weak self] buffer in
                if let level = meter.process(buffer) {
                    Task { @MainActor in
                        guard let self, self.generation == gen else { return }
                        if level > 0.08 { self.lastLoudAt = Date() }
                        self.onLevel?(level)
                    }
                }
                sink.append(buffer)
            }, events: { [weak self] event in
                Task { @MainActor in
                    guard let self, self.generation == gen else { return }
                    switch event {
                    case .status(let s), .unavailable(let s): self.onError?(s)
                    case .ended: self.onInputEnded?()
                    }
                }
            })
            rotationTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        } catch {
            if gen == generation { teardown() }
            throw error
        }
    }

    func stop() {
        generation += 1
        teardown()
    }

    /// For finite inputs: end the current request and wait (up to `timeout`) for every final.
    func finishInput(timeout: TimeInterval = 10) async {
        input?.stop()
        rotationTimer?.invalidate(); rotationTimer = nil
        sink.swap(to: nil)?.endAudio()
        if currentTaskID >= 0 { finalDeadline[currentTaskID] = Date().addingTimeInterval(timeout) }
        let deadline = Date().addingTimeInterval(timeout)
        while emittingTaskID <= currentTaskID, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    // MARK: Requests

    private func beginTask() {
        guard let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true   // never cloud
        request.shouldReportPartialResults = true
        request.addsPunctuation = false
        request.taskHint = .dictation
        request.contextualStrings = vocabulary
        let id = nextTaskID
        nextTaskID += 1
        let gen = generation
        let task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let nsError = error as NSError?
            Task { @MainActor in
                guard let self, self.generation == gen else { return }
                self.handle(id: id, text: text, isFinal: isFinal, error: nsError)
            }
        }
        tasks[id] = task
        let previous = sink.swap(to: request)
        if currentTaskID >= 0 { finalDeadline[currentTaskID] = Date().addingTimeInterval(3) }
        previous?.endAudio()
        currentTaskID = id
        currentTaskStarted = Date()
    }

    private func handle(id: Int, text: String?, isFinal: Bool, error: NSError?) {
        if let text { lastText[id] = text }
        if let error {
            // 216/301 = cancelled, 1110 = no speech detected: routine. Anything else, count it.
            let routine = [216, 301, 1110].contains(error.code)
            if !routine {
                recentErrors = recentErrors.filter { Date().timeIntervalSince($0) < 10 } + [Date()]
                if recentErrors.count >= 4 {
                    onError?(SpeechEngineError.recognizerFailed(error.localizedDescription).errorDescription ?? "")
                    stop()
                    return
                }
            }
            finish(id)
            if id == currentTaskID, isRunning, input != nil { beginTask() }
            return
        }
        if isFinal {
            finish(id)
            if id == currentTaskID, isRunning, input != nil { beginTask() }
        } else if id == emittingTaskID, let text, !text.isEmpty {
            emit(text, isFinal: false)
        }
    }

    /// Marks a task finished and emits finals in order, then the next task's held-back partial.
    private func finish(_ id: Int) {
        heldFinal.insert(id)
        tasks[id] = nil
        finalDeadline[id] = nil
        while heldFinal.contains(emittingTaskID) {
            heldFinal.remove(emittingTaskID)
            if let t = lastText[emittingTaskID], !t.isEmpty { emit(t, isFinal: true) }
            lastText[emittingTaskID] = nil
            emittingTaskID += 1
            if let pending = lastText[emittingTaskID], !pending.isEmpty, !heldFinal.contains(emittingTaskID) {
                emit(pending, isFinal: false)
            }
        }
    }

    private func emit(_ text: String, isFinal: Bool) {
        onTranscript?(TranscriptUpdate(text: text, isFinal: isFinal, time: Date().timeIntervalSince(sessionStart)))
    }

    private func tick() {
        guard isRunning else { return }
        // Old tasks that never delivered a final: close them with their last partial.
        for (id, deadline) in finalDeadline where Date() > deadline {
            tasks[id]?.cancel()
            finish(id)
        }
        let age = Date().timeIntervalSince(currentTaskStarted)
        let quiet = Date().timeIntervalSince(lastLoudAt) > 0.7
        if age > options.hardRotateAfter || (age > options.softRotateAfter && quiet) { beginTask() }
    }

    private func teardown() {
        rotationTimer?.invalidate(); rotationTimer = nil
        input?.stop(); input = nil
        sink.swap(to: nil)?.endAudio()
        tasks.values.forEach { $0.cancel() }
        tasks = [:]
        lastText = [:]; heldFinal = []; finalDeadline = [:]
        currentTaskID = -1
        emittingTaskID = nextTaskID
        recognizer = nil
        if isRunning { onLevel?(0) }
        isRunning = false
    }
}

/// Thread-safe holder for the request currently receiving audio (appended from the audio thread).
private final class RequestSink: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var converter: BufferConverter?

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard let request else { return }
        let format = request.nativeAudioFormat
        if converter?.outputFormat != format { converter = BufferConverter(outputFormat: format) }
        if let converted = converter?.convert(buffer) { request.append(converted) }
    }

    /// Installs `new` and returns the previous request.
    func swap(to new: SFSpeechAudioBufferRecognitionRequest?) -> SFSpeechAudioBufferRecognitionRequest? {
        lock.lock(); defer { lock.unlock() }
        let old = request
        request = new
        return old
    }
}
