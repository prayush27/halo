import Foundation
import AVFoundation
import CoreMedia
import Speech
import HaloCore

/// A word with its position in the audio (seconds from the first sample fed). Verification/diagnostics only.
struct TimedWord: Sendable {
    var text: String
    var start: Double
    var end: Double
}

/// On-device speech via `SpeechAnalyzer` + `SpeechTranscriber` (macOS 26+).
///
/// SpeechAnalyzer runs entirely on device — there is no server path — and its model is a system asset
/// shared by all apps, downloaded once through `AssetInventory`.
///
/// Pipeline: `AudioInput` (mic tap, native format) → level meter → `BufferConverter` (→ analyzer format)
/// → `AsyncStream<AnalyzerInput>` → `SpeechAnalyzer` → `transcriber.results` (volatile + final) → `onTranscript`.
@MainActor
final class AppleSpeechEngine: SpeechEngine {
    struct Options {
        /// Volatile results with `.fastResults`: first words show up sooner, at a small accuracy cost
        /// (finals stay accurate). Best for a prompter, where latency is everything.
        var fastResults = true
        /// Attach per-word audio time ranges to finals (diagnostics; `onFinalWords`).
        var wordTimings = false
        /// Ask for microphone permission (off for file transcription).
        var requestMicrophonePermission = true
        /// Use DictationTranscriber even where SpeechTranscriber supports the locale (diagnostics).
        var preferDictation = false
    }

    var onTranscript: ((TranscriptUpdate) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onError: ((String) -> Void)?
    /// A finite input (file) ran out. Call `finishInput()` to flush the last results.
    var onInputEnded: (() -> Void)?
    /// Finals with word timings (only when `options.wordTimings`).
    var onFinalWords: (([TimedWord]) -> Void)?

    private(set) var isRunning = false
    /// e.g. "SpeechTranscriber en_US" — what actually got selected.
    private(set) var activeDescription = ""

    private let makeInput: () -> AudioInput
    private let options: Options
    private var vocabulary: [String] = []
    private var generation = 0
    private var analyzer: SpeechAnalyzer?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var input: AudioInput?
    private var resultsTask: Task<Void, Never>?
    private var sessionStart = Date()
    private var progressObservation: NSKeyValueObservation?
    private var hasOpenSegment = false

    init(options: Options = Options(), input: @escaping () -> AudioInput = { MicrophoneCapture() }) {
        self.options = options
        self.makeInput = input
    }

    // MARK: SpeechEngine

    func start(localeIdentifier: String?) async throws {
        guard !isRunning else { return }
        generation += 1
        let gen = generation
        isRunning = true
        do {
            try await setUp(localeIdentifier: localeIdentifier, gen: gen)
        } catch is CancellationError {
            // stop() was called mid-setup; nothing to report.
        } catch {
            if gen == generation { teardown() }
            throw error
        }
    }

    func stop() {
        generation += 1
        teardown()
    }

    func setVocabulary(_ words: [String]) {
        vocabulary = words
        guard let analyzer else { return }
        let context = Self.context(for: words)
        Task { try? await analyzer.setContext(context) }
    }

    /// For finite inputs: stop feeding, finalize everything still volatile, and wait for the last result.
    func finishInput() async {
        input?.stop()
        continuation?.finish()
        continuation = nil
        if let analyzer { try? await analyzer.finalizeAndFinishThroughEndOfInput() }
        await resultsTask?.value
    }

    // MARK: Setup

    private func checkCurrent(_ gen: Int) throws {
        if gen != generation { throw CancellationError() }
    }

    private func setUp(localeIdentifier: String?, gen: Int) async throws {
        if options.requestMicrophonePermission {
            try await SpeechPermissions.ensureMicrophone()
            try checkCurrent(gen)
        }

        // 1. Pick a module for the locale. SpeechTranscriber (the new long-form model) first; DictationTranscriber
        //    covers locales SpeechTranscriber doesn't (it uses the same on-device models as system Dictation).
        let wanted = SpeechLocale.requested(localeIdentifier)
        let module: any SpeechModule
        let locale: Locale
        let stream: @Sendable () -> AnyResultStream
        if !options.preferDictation, SpeechTranscriber.isAvailable, let loc = await Self.resolve(wanted, SpeechTranscriber.self) {
            var reporting: Set<SpeechTranscriber.ReportingOption> = [.volatileResults]
            if options.fastResults { reporting.insert(.fastResults) }
            let t = SpeechTranscriber(locale: loc, transcriptionOptions: [], reportingOptions: reporting,
                                      attributeOptions: options.wordTimings ? [.audioTimeRange] : [])
            module = t; locale = loc
            stream = { AnyResultStream(t.results) { ($0.text, $0.isFinal) } }
            activeDescription = "SpeechTranscriber \(loc.identifier)\(options.fastResults ? " (fastResults)" : "")"
        } else if let loc = await Self.resolve(wanted, DictationTranscriber.self) {
            let d = DictationTranscriber(locale: loc, contentHints: [], transcriptionOptions: [],
                                         reportingOptions: [.volatileResults, .frequentFinalization],
                                         attributeOptions: options.wordTimings ? [.audioTimeRange] : [])
            module = d; locale = loc
            stream = { AnyResultStream(d.results) { ($0.text, $0.isFinal) } }
            activeDescription = "DictationTranscriber \(loc.identifier)"
        } else {
            throw SpeechEngineError.unsupportedLocale(SpeechLocale.displayName(wanted))
        }
        try checkCurrent(gen)

        // 2. Make sure the on-device model is installed (one-time download, shared system-wide).
        try await ensureModel(for: module, locale: locale, gen: gen)
        try checkCurrent(gen)

        // 3. Analyzer in its preferred format; the converter adapts whatever the mic delivers.
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
            ?? AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
        let analyzer = SpeechAnalyzer(modules: [module],
                                      options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        try await analyzer.prepareToAnalyze(in: format)
        if !vocabulary.isEmpty { try? await analyzer.setContext(Self.context(for: vocabulary)) }
        try checkCurrent(gen)

        let (inputStream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .unbounded)
        self.analyzer = analyzer
        self.continuation = continuation
        hasOpenSegment = false
        resultsTask = consume(stream(), gen: gen)
        try await analyzer.start(inputSequence: inputStream)
        try checkCurrent(gen)

        // 4. Audio.
        let converter = BufferConverter(outputFormat: format)
        let meter = LevelMeter()
        let input = makeInput()
        self.input = input
        sessionStart = Date()
        try input.start(buffers: { [weak self] buffer in
            if let level = meter.process(buffer) {
                Task { @MainActor in if self?.generation == gen { self?.onLevel?(level) } }
            }
            if let converted = converter.convert(buffer) { continuation.yield(AnalyzerInput(buffer: converted)) }
        }, events: { [weak self] event in
            Task { @MainActor in
                guard let self, self.generation == gen else { return }
                switch event {
                case .status(let s), .unavailable(let s): self.onError?(s)
                case .ended: self.onInputEnded?()
                }
            }
        })
    }

    private static func resolve<M: LocaleDependentSpeechModule>(_ wanted: Locale, _: M.Type) async -> Locale? {
        if let exact = await M.supportedLocale(equivalentTo: wanted) { return exact }
        return SpeechLocale.bestMatch(for: wanted, in: await M.supportedLocales)
    }

    private func ensureModel(for module: any SpeechModule, locale: Locale, gen: Int) async throws {
        let name = SpeechLocale.displayName(locale)
        switch await AssetInventory.status(forModules: [module]) {
        case .installed:
            return
        case .unsupported:
            throw SpeechEngineError.unsupportedLocale(name)
        default:
            break
        }
        let base = "Downloading the on-device speech model for \(name) (one time)…"
        onError?(base)
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                progressObservation = request.progress.observe(\.fractionCompleted) { [weak self] p, _ in
                    let pct = Int(p.fractionCompleted * 100)
                    Task { @MainActor in
                        guard let self, self.generation == gen, self.progressObservation != nil else { return }
                        self.onError?("Downloading the on-device speech model for \(name)… \(pct)%")
                    }
                }
                try await request.downloadAndInstall()
                progressObservation = nil
            }
        } catch {
            progressObservation = nil
            throw SpeechEngineError.modelDownloadFailed(error.localizedDescription)
        }
        try checkCurrent(gen)
        onError?("")
    }

    private static func context(for words: [String]) -> AnalysisContext {
        let context = AnalysisContext()
        context.contextualStrings[.general] = words
        return context
    }

    // MARK: Results

    private func consume(_ results: AnyResultStream, gen: Int) -> Task<Void, Never> {
        Task { [weak self] in
            do {
                for try await (text, isFinal) in results {
                    guard let self, self.generation == gen else { return }
                    self.deliver(text, isFinal: isFinal)
                }
            } catch is CancellationError {
            } catch {
                guard let self, self.generation == gen else { return }
                self.onError?(SpeechEngineError.recognizerFailed(error.localizedDescription).errorDescription ?? "")
                self.teardown()
            }
        }
    }

    private func deliver(_ attributed: AttributedString, isFinal: Bool) {
        let text = String(attributed.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        let time = Date().timeIntervalSince(sessionStart)
        if isFinal {
            if options.wordTimings, let onFinalWords { onFinalWords(Self.timedWords(attributed)) }
            // A final with no text (silence finalized) only matters if it closes an open segment.
            guard !text.isEmpty || hasOpenSegment else { return }
            hasOpenSegment = false
        } else {
            guard !text.isEmpty else { return }
            hasOpenSegment = true
        }
        onTranscript?(TranscriptUpdate(text: text, isFinal: isFinal, time: time))
    }

    private static func timedWords(_ text: AttributedString) -> [TimedWord] {
        var words: [TimedWord] = []
        for run in text.runs {
            guard let range = run[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self] else { continue }
            let word = String(text[run.range].characters).trimmingCharacters(in: .whitespaces)
            guard !word.isEmpty else { continue }
            words.append(TimedWord(text: word, start: range.start.seconds, end: range.end.seconds))
        }
        return words
    }

    // MARK: Teardown

    private func teardown() {
        input?.stop(); input = nil
        continuation?.finish(); continuation = nil
        resultsTask?.cancel(); resultsTask = nil
        progressObservation = nil
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        analyzer = nil
        if isRunning { onLevel?(0) }
        isRunning = false
        hasOpenSegment = false
    }
}

/// Type-erased `(text, isFinal)` stream over either transcriber's opaque `results` sequence.
struct AnyResultStream: AsyncSequence, @unchecked Sendable {
    typealias Element = (AttributedString, Bool)
    private let make: () -> AsyncThrowingStream<Element, Error>

    init<S: AsyncSequence & Sendable>(_ base: S, _ map: @escaping @Sendable (S.Element) -> Element) {
        make = {
            AsyncThrowingStream { cont in
                let task = Task {
                    do {
                        for try await r in base { cont.yield(map(r)) }
                        cont.finish()
                    } catch { cont.finish(throwing: error) }
                }
                cont.onTermination = { _ in task.cancel() }
            }
        }
    }

    func makeAsyncIterator() -> AsyncThrowingStream<Element, Error>.AsyncIterator { make().makeAsyncIterator() }
}
