import AppKit
import HaloCore

/// A realistic stand-in for the speech engine, used by `--demo` (script mode) so motion can be judged and
/// measured without a microphone.
///
/// The simulated *speaker* reads at ~150 wpm with per-word length variation, short comma pauses, longer
/// sentence pauses and the occasional mid-sentence hesitation. The simulated *recognizer* behaves like
/// `SpeechAnalyzer`: volatile results arrive in bursts every ~0.45–1.0 s, each carrying every word whose end
/// is older than a short decode latency (so 1–4 new words per burst, median word latency ≈ 0.5 s), and a
/// final result closes the segment after a sentence pause. Input level follows the voice envelope.
///
/// Seeded, so runs are repeatable (`--demo-seed=N` to vary).
@MainActor
final class SpeechSimulator {
    struct Word { let start: Double; let end: Double; let text: String }

    private var timeline: [Word] = []
    private var finals: [(time: Double, upTo: Int)] = []
    private var bursts: [Double] = []
    private let feed: (TranscriptUpdate) -> Void
    private let level: (Float) -> Void
    private let isPaused: () -> Bool
    private var timer: Timer?
    private var clock: Double = 0
    private var lastTick: CFTimeInterval = 0
    private var burstIndex = 0
    private var finalIndex = 0
    private var segmentStart = 0
    private var emitted = 0
    private var rng: UInt64
    private let latency: Double

    init(words: [ScriptWord], seed: UInt64 = 7, feed: @escaping (TranscriptUpdate) -> Void,
         level: @escaping (Float) -> Void, isPaused: @escaping () -> Bool) {
        self.feed = feed; self.level = level; self.isPaused = isPaused
        rng = seed &* 0x9E3779B97F4A7C15 | 1
        latency = 0.22
        buildTimeline(words)
    }

    private func rand() -> Double {
        rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17
        return Double(rng % 1_000_000) / 1_000_000
    }
    private func uniform(_ a: Double, _ b: Double) -> Double { a + (b - a) * rand() }

    private func buildTimeline(_ words: [ScriptWord]) {
        var t = 0.6
        for w in words {
            let chars = Double(w.normalized.count)
            let dur = (0.17 + 0.042 * chars) * uniform(0.85, 1.18)
            timeline.append(Word(start: t, end: t + dur, text: w.display))
            t += dur + uniform(0.02, 0.07)
            if w.endsSentence {
                let pause = uniform(0.45, 0.95)
                finals.append((t + 0.55, timeline.count))
                t += pause
            } else if w.display.last.map({ ",;:—".contains($0) }) == true {
                t += uniform(0.12, 0.3)
            } else if rand() < 0.04 {
                t += uniform(0.5, 0.8)   // hesitation
            }
        }
        // Recognizer emission times.
        var b = 0.9
        while b < t + 2 { bursts.append(b); b += uniform(0.45, 1.0) }
    }

    func start() {
        lastTick = CACurrentMediaTime()
        let tm = Timer(timeInterval: 1.0 / 100, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(tm, forMode: .common)
        timer = tm
    }

    func stop() { timer?.invalidate(); timer = nil; level(0) }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = now - lastTick
        lastTick = now
        if isPaused() { return }
        clock += dt
        // Voice envelope.
        let voiced = timeline.contains { clock >= $0.start && clock <= $0.end + 0.03 }
        level(voiced ? Float(0.22 + 0.18 * rand()) : Float(0.01 * rand()))
        // Finals first (they close the segment), then volatile bursts.
        while finalIndex < finals.count, clock >= finals[finalIndex].time {
            let upTo = finals[finalIndex].upTo
            if upTo > segmentStart {
                feed(TranscriptUpdate(text: text(segmentStart, upTo), isFinal: true, time: clock))
            }
            segmentStart = upTo; emitted = upTo
            finalIndex += 1
        }
        while burstIndex < bursts.count, clock >= bursts[burstIndex] {
            burstIndex += 1
            let heard = timeline.prefix { $0.end + latency <= clock }.count
            if heard > emitted {
                emitted = heard
                feed(TranscriptUpdate(text: text(segmentStart, heard), isFinal: false, time: clock))
            }
        }
        if finalIndex >= finals.count, burstIndex >= bursts.count { stop() }
    }

    private func text(_ a: Int, _ b: Int) -> String {
        timeline[a..<b].map(\.text).joined(separator: " ")
    }
}
