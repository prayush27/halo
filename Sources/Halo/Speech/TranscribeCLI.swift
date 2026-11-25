import Foundation
import Speech
import HaloCore

/// Hidden verification mode: run the live speech pipeline on an audio file instead of the mic.
///
///     Halo.app/Contents/MacOS/Halo --transcribe <file> [--engine apple|legacy] [--locale en-US]
///                                  [--vocab "Word1,Word Two"] [--vocab-from <script.txt>] [--fast] [--no-fast-results] [--dictation] [--script <script.txt>]
///
/// The file is fed in ~21 ms chunks paced in real time (like a mic) through the same converter, level meter
/// and analyzer as live use. Prints every partial/final with session timestamps, then a latency summary
/// (Apple engine: per-word delay from the word's end in the audio to the first update that contained it).
@MainActor
enum TranscribeCLI {
    /// Returns without doing anything unless `--transcribe` is present; otherwise never returns.
    static func runIfRequested(_ args: [String]) {
        guard let i = args.firstIndex(of: "--transcribe"), i + 1 < args.count else { return }
        let url = URL(fileURLWithPath: args[i + 1])
        func value(_ flag: String) -> String? {
            args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        }
        let engineName = value("--engine") ?? "apple"
        let locale = value("--locale")
        var vocab = value("--vocab")?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } ?? []
        if let path = value("--vocab-from"), let script = try? String(contentsOfFile: path, encoding: .utf8) {
            vocab += SpeechVocabulary.candidates(from: script)
        }
        let realtime = !args.contains("--fast")
        let fastResults = !args.contains("--no-fast-results")
        let dictation = args.contains("--dictation")
        let scriptText = value("--script").flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
        setvbuf(stdout, nil, _IOLBF, 0)
        Task {
            let code = await run(url: url, engine: engineName, locale: locale, vocab: vocab,
                                 realtime: realtime, fastResults: fastResults, dictation: dictation, script: scriptText)
            exit(code)
        }
        dispatchMain()
    }

    private struct Partial { var time: Double; var words: Int }

    private static func run(url: URL, engine engineName: String, locale: String?, vocab: [String],
                            realtime: Bool, fastResults: Bool, dictation: Bool, script: String?) async -> Int32 {
        print("speech auth status: \(SFSpeechRecognizer.authorizationStatus().rawValue) (0 notDetermined, 1 denied, 2 restricted, 3 authorized)")
        print("SpeechTranscriber.isAvailable: \(SpeechTranscriber.isAvailable)")
        if !vocab.isEmpty { print("vocabulary: \(vocab.joined(separator: ", "))") }

        var lines: [TranscriptUpdate] = []
        var segmentPartials: [Partial] = []
        var latencies: [Double] = []
        var firstUpdate: Double?
        var finals: [String] = []
        var ended = false
        let tracker = script.map { ScriptTracker(script: $0) }

        let input = FileAudioInput(url: url, realtime: realtime)
        let startWall = Date()
        let onTranscript: (TranscriptUpdate) -> Void = { u in
            lines.append(u)
            if let tracker { _ = tracker.ingest(u) }
            if firstUpdate == nil { firstUpdate = u.time }
            print(String(format: "[%7.3fs] %@ %@", u.time, u.isFinal ? "FINAL  " : "partial", u.text))
            if u.isFinal { finals.append(u.text) } else {
                segmentPartials.append(Partial(time: u.time, words: TextNormalizer.words(u.text).count))
            }
        }

        do {
            switch engineName {
            case "legacy":
                if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                    // The TCC prompt can't appear for a headless/terminal-launched process; it would hang.
                    print("ERROR: the legacy engine needs Speech Recognition permission. Launch Halo.app once with HALO_SPEECH_ENGINE=legacy and allow it, then rerun.")
                    return 2
                }
                let e = LegacySpeechEngine(options: .init(requestMicrophonePermission: false), input: { input })
                e.onTranscript = onTranscript
                e.onError = { if !$0.isEmpty { print("status: \($0)") } }
                e.onInputEnded = { ended = true }
                e.setVocabulary(vocab)
                try await e.start(localeIdentifier: locale)
                print("engine: \(e.activeDescription)")
                while !ended { try? await Task.sleep(for: .milliseconds(20)) }
                await e.finishInput()
                e.stop()
            default:
                let e = AppleSpeechEngine(options: .init(fastResults: fastResults, wordTimings: true,
                                                         requestMicrophonePermission: false, preferDictation: dictation),
                                          input: { input })
                e.onTranscript = onTranscript
                e.onError = { if !$0.isEmpty { print("status: \($0)") } }
                e.onInputEnded = { ended = true }
                e.onFinalWords = { words in
                    // Latency per word = first time an update contained it − the word's end in the audio.
                    // The audio clock starts with the first fed sample ≈ session start (real-time pacing).
                    for (k, w) in words.enumerated() {
                        let seen = segmentPartials.first { $0.words > k }?.time ?? lines.last?.time ?? 0
                        latencies.append(seen - w.end)
                    }
                    segmentPartials.removeAll()
                }
                e.setVocabulary(vocab)
                let t0 = Date()
                try await e.start(localeIdentifier: locale)
                print(String(format: "engine: %@ (ready in %.2fs)", e.activeDescription, Date().timeIntervalSince(t0)))
                while !ended { try? await Task.sleep(for: .milliseconds(20)) }
                print(String(format: "[%7.3fs] -- end of audio --", Date().timeIntervalSince(startWall)))
                await e.finishInput()
                e.stop()
            }
        } catch {
            print("ERROR: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")
            return 1
        }

        print("\n=== transcript (finals) ===\n\(finals.joined(separator: " "))")
        print("updates: \(lines.count) (\(lines.filter { !$0.isFinal }.count) partial, \(finals.count) final)")
        if let tracker {
            print("script tracker: position \(tracker.position) / \(tracker.words.count) words")
        }
        if let firstUpdate { print(String(format: "first update at %.3fs", firstUpdate)) }
        if realtime, !latencies.isEmpty {
            let s = latencies.sorted()
            func pct(_ p: Double) -> Double { s[min(s.count - 1, Int(Double(s.count - 1) * p))] }
            print(String(format: "word latency (end of word in audio → first on screen), n=%d: median %.0f ms, p90 %.0f ms, max %.0f ms",
                         s.count, pct(0.5) * 1000, pct(0.9) * 1000, (s.last ?? 0) * 1000))
        }
        return 0
    }
}
