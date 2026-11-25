import Foundation
import HaloCore

// MARK: - Deterministic RNG

struct RNG {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 &+ 0x1234567 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func chance(_ p: Double) -> Bool { unit() < p }
    mutating func int(_ r: ClosedRange<Int>) -> Int { r.lowerBound + Int(next() % UInt64(r.count)) }
    mutating func pick<T>(_ a: [T]) -> T { a[Int(next() % UInt64(a.count))] }
}

// MARK: - What the speaker does

/// One step of a speaker's behaviour. Script ranges are word indices into `ScriptTracker.words`.
enum SpeechStep {
    /// Read script words `range` aloud (in order).
    case read(Range<Int>)
    /// Say words that are not in the script (ad-lib, chatter).
    case adlib(String)
    /// Stay silent for some seconds (recognizer finalizes the segment).
    case pause(Double)
    /// Manual override by the user (arrow keys / click) to a word index.
    case manual(Int)
}

/// One spoken word with the ground-truth tracker position after it is said.
struct SpokenUnit {
    var text: String
    var truth: Int
    /// Index of the step this unit belongs to (for event bookkeeping).
    var step: Int
    var isScript: Bool
}

/// ASR noise model.
struct ASRProfile {
    var substitution = 0.10
    var drop = 0.04
    var insertion = 0.02
    /// Probability a word shows up wrong/truncated while volatile, then gets revised.
    var volatile = 0.35
    /// Words per final segment.
    var segment: ClosedRange<Int> = 6...16
    /// Emit a partial every k words (1 = every word; fast recognizers batch).
    var partialEvery: ClosedRange<Int> = 1...1
    /// Probability the speaker says a number/symbol in its spelled-out form vs. ASR showing digits, etc.
    var spellOut = 0.5

    static let normal = ASRProfile()
    static let noisy = ASRProfile(substitution: 0.2, drop: 0.07, insertion: 0.04, volatile: 0.5)
    static let batched = ASRProfile(partialEvery: 2...4)
}

/// Common confusions a recognizer makes.
let homophones: [String: [String]] = [
    "their": ["there", "they're"], "there": ["their"], "to": ["too", "two"], "two": ["to", "too"], "for": ["four"],
    "right": ["write"], "write": ["right"], "know": ["no"], "new": ["knew"], "hear": ["here"], "here": ["hear"],
    "its": ["it's"], "your": ["you're"], "whether": ["weather"], "by": ["buy"], "one": ["won"], "be": ["bee"],
    "our": ["are", "hour"], "would": ["wood"], "see": ["sea"], "meet": ["meat"], "week": ["weak"], "then": ["than"],
    "accept": ["except"], "affect": ["effect"], "piece": ["peace"], "plain": ["plane"], "four": ["for"],
]
let fillerWords = ["the", "a", "and", "uh", "um", "so", "I"]
let randomWords = ["thing", "go", "well", "just", "said", "make", "time", "see", "out", "way", "back", "look", "with", "was"]

/// Turns speech steps into a realistic stream of recognizer updates.
struct RecognizerSimulator {
    var profile: ASRProfile
    var rng: RNG

    /// Script word -> what a speaker says / a recognizer prints for it (number/contraction variants).
    mutating func spoken(_ w: ScriptWord) -> String {
        var d = w.display
        while let l = d.last, ".,;:!?\"')]”’…".contains(l) { d.removeLast() }
        while let f = d.first, "\"'([“‘".contains(f) { d.removeFirst() }
        if d.contains(where: \.isNumber) || d.contains("%") || d.contains("$") || d.contains("&") {
            if rng.chance(profile.spellOut) { return SpokenForm.tokens(forRaw: d).joined(separator: " ") }
            return d
        }
        let lower = d.lowercased()
        if lower.hasSuffix("n't") || lower.hasSuffix("'re") || lower.hasSuffix("'ll") || lower.hasSuffix("'ve"),
           rng.chance(0.25) {
            return SpokenForm.tokens(forRaw: lower).joined(separator: " ")
        }
        if ["dr.", "mr.", "mrs."].contains(lower), rng.chance(0.5) { return SpokenForm.tokens(forRaw: lower).joined(separator: " ") }
        return d
    }

    /// Plan -> spoken units with ground truth.
    mutating func units(for steps: [SpeechStep], words: [ScriptWord], start: Int = 0) -> [SpokenUnit] {
        var out: [SpokenUnit] = []
        var truth = start
        for (si, step) in steps.enumerated() {
            switch step {
            case .read(let r):
                for i in r where i < words.count {
                    let s = spoken(words[i])
                    let parts = s.split(separator: " ").map(String.init)
                    for (k, p) in parts.enumerated() {
                        out.append(SpokenUnit(text: p, truth: k == parts.count - 1 ? i + 1 : i, step: si, isScript: true))
                    }
                    truth = i + 1
                }
            case .adlib(let text):
                for p in text.split(separator: " ") { out.append(SpokenUnit(text: String(p), truth: truth, step: si, isScript: false)) }
            case .pause, .manual:
                if case .manual(let to) = step { truth = to }
            }
        }
        return out
    }

    /// Corrupt one word as a recognizer might.
    mutating func corrupt(_ w: String) -> String {
        let l = w.lowercased()
        if let alts = homophones[l], rng.chance(0.7) { return rng.pick(alts) }
        if rng.chance(0.25) { return rng.pick(randomWords) }
        var c = Array(l)
        guard c.count >= 3 else { return rng.pick(randomWords) }
        switch rng.int(0...3) {
        case 0: c.remove(at: rng.int(1...(c.count - 1)))                              // drop a letter
        case 1: c[rng.int(1...(c.count - 1))] = rng.pick(Array("aeiounrst"))         // swap a letter
        case 2: c.append(contentsOf: rng.chance(0.5) ? "s" : "ed")                    // inflection
        default: return String(c.prefix(max(2, c.count - 2)))                          // clipped
        }
        return String(c)
    }
}

// MARK: - Scenario + runner

/// A follow scenario: a script, a speaker plan and acceptance thresholds.
struct FollowScenario {
    var name: String
    var script: String
    /// Build the plan from the tokenized script (so ranges can be computed from sentences/paragraphs).
    var plan: ([ScriptWord]) -> [SpeechStep]
    var asr: ASRProfile = .normal
    var maxMeanError = 1.5
    var maxRecoveryWords = 7
    var maxAdlibDrift = 2
    var maxFinalError = 2
    var maxWrongJumps = 0.25   // average per run
}

/// Anything that follows a script (Halo's tracker and the baselines).
protocol Follower: AnyObject {
    var position: Int { get }
    func ingest(_ u: TranscriptUpdate) -> Int
    func moveTo(_ i: Int)
}
extension ScriptTracker: Follower {}

struct RunMetrics {
    var absErrors: [Double] = []
    /// Errors outside recovery windows (after a skip/re-read the tracker can't know until it hears enough words).
    var steadyErrors: [Double] = []
    var recoveries: [Int] = []          // words needed to recover after each event
    var unrecovered = 0
    var adlibDrift = 0
    var finalError = 0
    var wrongJumps = 0
    var ingestNanos: [UInt64] = []
}

/// Runs one scenario with one seed and collects metrics.
func runFollow(_ sc: FollowScenario, seed: UInt64, make: (String) -> Follower) -> RunMetrics {
    let tracker = make(sc.script)
    let words = TextNormalizer.tokenize(sc.script)
    var sim = RecognizerSimulator(profile: sc.asr, rng: RNG(seed: seed))
    let steps = sc.plan(words)
    let units = sim.units(for: steps, words: words)
    var m = RunMetrics()

    // Steps that start an "event" the tracker must recover from (first script read after a discontinuity).
    var eventSteps = Set<Int>()
    var lastEnd: Int? = 0
    for (i, s) in steps.enumerated() {
        switch s {
        case .read(let r):
            if let e = lastEnd, e != r.lowerBound { eventSteps.insert(i) }
            if lastEnd == nil { eventSteps.insert(i) }
            lastEnd = r.upperBound
        case .adlib: eventSteps.insert(i + 1)   // the read after an ad-lib is a "return" event
        case .manual(let to): lastEnd = to
        case .pause: break
        }
    }

    // Emit updates.
    var segFinal: [String] = []      // final text per word in the current segment
    var segVolatile: [String?] = []  // volatile (wrong) rendering while recent
    var segLen = sim.rng.int(sc.asr.segment)
    var partialCountdown = sim.rng.int(sc.asr.partialEvery)
    var time = 0.0
    var currentStep = -1
    var eventStartUnit: Int? = nil
    var recoveredStreak = 0
    var inAdlib = false
    var adlibHold = 0
    var unitIndex = 0

    func feed(_ text: String, final: Bool, truth: Int) {
        let t0 = DispatchTime.now().uptimeNanoseconds
        _ = tracker.ingest(TranscriptUpdate(text: text, isFinal: final, time: time))
        m.ingestNanos.append(DispatchTime.now().uptimeNanoseconds - t0)
        if traceEnabled(sc.name, seed) {
            let ev = (tracker as? ScriptTracker).map { "\($0.lastEvent)" } ?? ""
            print("  [\(final ? "F" : "p")] truth \(truth) pos \(tracker.position) \(ev) | \(text.suffix(70))")
        }
    }

    func render(volatileTail: Bool) -> String {
        var out: [String] = []
        for (k, w) in segFinal.enumerated() {
            if volatileTail, k >= segFinal.count - 2, let v = segVolatile[k] { out.append(v) } else { out.append(w) }
        }
        return out.filter { !$0.isEmpty }.joined(separator: " ")
    }

    func finalize() {
        if !segFinal.isEmpty {
            feed(render(volatileTail: false), final: true, truth: 0)
        }
        segFinal = []; segVolatile = []
        segLen = sim.rng.int(sc.asr.segment)
    }

    // Manual moves and pauses happen at step boundaries.
    func handleBoundary(to step: Int) {
        guard step > currentStep else { return }
        for s in (currentStep + 1)...step where s < steps.count {
            switch steps[s] {
            case .pause(let secs): finalize(); time += secs
            case .manual(let to): finalize(); tracker.moveTo(to)
            default: break
            }
        }
        currentStep = step
    }

    while unitIndex < units.count {
        let u = units[unitIndex]
        handleBoundary(to: u.step)
        if eventSteps.contains(u.step) && (unitIndex == 0 || units[unitIndex - 1].step != u.step) && u.isScript {
            if eventStartUnit != nil { m.unrecovered += 1 }
            eventStartUnit = unitIndex; recoveredStreak = 0
        }
        if !u.isScript { if !inAdlib { adlibHold = tracker.position }; inAdlib = true } else { inAdlib = false }

        // ASR rendering of this word.
        if sim.rng.chance(sc.asr.insertion) { segFinal.append(sim.rng.pick(fillerWords)); segVolatile.append(nil) }
        var final = u.text
        if sim.rng.chance(sc.asr.drop) { final = "" }
        else if sim.rng.chance(sc.asr.substitution) { final = sim.corrupt(u.text) }
        segFinal.append(final)
        var vol: String? = nil
        if sim.rng.chance(sc.asr.volatile) {
            vol = sim.rng.chance(0.5) && final.count > 4 ? String(final.prefix(final.count - 2)) : sim.corrupt(u.text)
        }
        segVolatile.append(vol)
        time += 0.36 + sim.rng.unit() * 0.12

        partialCountdown -= 1
        let endOfSegment = segFinal.count >= segLen
        if endOfSegment {
            if !segFinal.isEmpty { feed(render(volatileTail: false), final: true, truth: u.truth) }
            segFinal = []; segVolatile = []
            segLen = sim.rng.int(sc.asr.segment)
        } else if partialCountdown <= 0 {
            feed(render(volatileTail: true), final: false, truth: u.truth)
            partialCountdown = sim.rng.int(sc.asr.partialEvery)
        } else {
            unitIndex += 1
            continue
        }

        // Score this update.
        let err = tracker.position - u.truth
        m.absErrors.append(Double(abs(err)))
        if inAdlib { m.adlibDrift = max(m.adlibDrift, tracker.position - adlibHold) }
        if let e = eventStartUnit {
            if abs(err) <= 2 { recoveredStreak += 1 } else { recoveredStreak = 0 }
            if recoveredStreak >= 2 {
                m.recoveries.append(max(0, unitIndex - e - 1)); eventStartUnit = nil
            }
        } else {
            if !inAdlib { m.steadyErrors.append(Double(abs(err))) }
            if abs(err) > 8 && !inAdlib { m.wrongJumps += 1 }
        }
        unitIndex += 1
    }
    finalize()
    if eventStartUnit != nil {
        if let last = units.last, abs(tracker.position - last.truth) <= 2 { m.recoveries.append(units.count - eventStartUnit!) }
        else { m.unrecovered += 1 }
    }
    m.finalError = abs(tracker.position - (units.last?.truth ?? 0))
    return m
}

struct FollowSummary {
    var name: String
    var meanErr = 0.0, steadyErr = 0.0, p95 = 0.0, within2 = 0.0
    var recoveryMax = 0, recoveryMean = 0.0, unrecovered = 0
    var adlibDrift = 0, finalErr = 0.0, wrongJumps = 0.0
    var ingestMeanUs = 0.0, ingestMaxUs = 0.0
    var passed = true
    var why: [String] = []
}

func summarize(_ sc: FollowScenario, seeds: [UInt64], make: (String) -> Follower) -> FollowSummary {
    var all: [Double] = [], steady: [Double] = [], recs: [Int] = [], ns: [UInt64] = []
    var s = FollowSummary(name: sc.name)
    var finals = 0.0, wrong = 0.0
    for seed in seeds {
        let m = runFollow(sc, seed: seed, make: make)
        all += m.absErrors; steady += m.steadyErrors; recs += m.recoveries; ns += m.ingestNanos
        s.unrecovered += m.unrecovered
        s.adlibDrift = max(s.adlibDrift, m.adlibDrift)
        finals += Double(m.finalError); wrong += Double(m.wrongJumps)
    }
    let sorted = all.sorted()
    s.steadyErr = steady.isEmpty ? 0 : steady.reduce(0, +) / Double(steady.count)
    s.meanErr = all.isEmpty ? 0 : all.reduce(0, +) / Double(all.count)
    s.p95 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
    s.within2 = all.isEmpty ? 1 : Double(all.filter { $0 <= 2 }.count) / Double(all.count)
    s.recoveryMax = recs.max() ?? 0
    s.recoveryMean = recs.isEmpty ? 0 : Double(recs.reduce(0, +)) / Double(recs.count)
    s.finalErr = finals / Double(seeds.count)
    s.wrongJumps = wrong / Double(seeds.count)
    s.ingestMeanUs = ns.isEmpty ? 0 : Double(ns.reduce(0, +)) / Double(ns.count) / 1000
    s.ingestMaxUs = Double(ns.max() ?? 0) / 1000
    if s.steadyErr > sc.maxMeanError { s.passed = false; s.why.append(String(format: "steady err %.2f > %.2f", s.steadyErr, sc.maxMeanError)) }
    if s.recoveryMax > sc.maxRecoveryWords { s.passed = false; s.why.append("recovery \(s.recoveryMax) > \(sc.maxRecoveryWords) words") }
    if s.unrecovered > 0 { s.passed = false; s.why.append("\(s.unrecovered) events never recovered") }
    if s.adlibDrift > sc.maxAdlibDrift { s.passed = false; s.why.append("ad-lib drift \(s.adlibDrift) > \(sc.maxAdlibDrift)") }
    if s.finalErr > Double(sc.maxFinalError) { s.passed = false; s.why.append(String(format: "final err %.1f", s.finalErr)) }
    if s.wrongJumps > sc.maxWrongJumps { s.passed = false; s.why.append(String(format: "wrong jumps %.2f/run", s.wrongJumps)) }
    return s
}

func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }
func lpad(_ s: String, _ n: Int) -> String { s.count >= n ? s : String(repeating: " ", count: n - s.count) + s }

/// `HALO_TRACE="scenario name"` (and optionally `HALO_SEED=n`) prints every update for debugging.
func traceEnabled(_ name: String, _ seed: UInt64) -> Bool {
    let env = ProcessInfo.processInfo.environment
    guard let t = env["HALO_TRACE"], name.hasPrefix(t) else { return false }
    if let s = env["HALO_SEED"], UInt64(s) != seed { return false }
    return true
}
