import Foundation
import HaloCore

// Check runner + voice-follow benchmark: `swift run HaloChecks` (add `-c release` for production timings).
// Flags: --quick (fewer seeds), --baselines (also benchmark the naive and greedy followers).
// Exits non-zero on failure.
var failures = 0
var passed = 0
func check(_ cond: @autoclosure () -> Bool, _ name: String, file: String = #fileID, line: Int = #line) {
    if cond() { passed += 1 } else { failures += 1; print("FAIL \(name)  (\(file):\(line))") }
}
let args = CommandLine.arguments
let quick = args.contains("--quick")
let only = ProcessInfo.processInfo.environment["HALO_ONLY"]   // run only scenarios whose name starts with this
let showBaselines = (args.contains("--baselines") || !quick) && only == nil
func selected(_ name: String) -> Bool { only.map { name.hasPrefix($0) } ?? true }

// MARK: Unit checks

// Tokenizer
do {
    let w = TextNormalizer.tokenize("Hello, world! This is Halo.\n\n[pause]\nNext paragraph")
    check(w.map(\.normalized) == ["hello", "world", "this", "is", "halo", "next", "paragraph"], "tokenize words + skip stage direction")
    check(w[1].endsSentence && w[4].endsSentence, "sentence ends")
    check(w[5].paragraph == 1, "paragraph index")
}

// Spoken-form normalization
do {
    check(SpokenForm.tokens(forText: "20%") == ["twenty", "percent"], "percent")
    check(SpokenForm.tokens(forText: "$5") == ["five", "dollars"], "currency")
    check(SpokenForm.tokens(forText: "don't") == ["do", "not"], "contraction")
    check(SpokenForm.tokens(forText: "Dr. Smith") == ["doctor", "smith"], "abbreviation")
    check(SpokenForm.tokens(forText: "2026") == ["twenty", "twenty", "six"], "year")
    check(SpokenForm.tokens(forText: "2,400") == ["two", "thousand", "four", "hundred"], "thousands")
    check(SpokenForm.tokens(forText: "21st") == ["twenty", "first"], "ordinal")
    check(SpokenForm.tokens(forText: "3.5") == ["three", "point", "five"], "decimal")
    check(SpokenForm.tokens(forText: "um so uh yes") == ["so", "yes"], "fillers dropped")
    check(SpokenForm.tokens(forText: "John's") == SpokenForm.tokens(forText: "Johns"), "possessive")
    check(SpokenForm.phoneticKey("their") == SpokenForm.phoneticKey("there"), "phonetic their/there")
    check(SpokenForm.phoneticKey("night") == SpokenForm.phoneticKey("knight"), "phonetic night/knight")
    check(SpokenForm.similarity(heard: "recieve", script: "receive") >= 0.7, "fuzzy typo")
    check(SpokenForm.similarity(heard: "cat", script: "dog") == 0, "unrelated words")
    check(SpokenForm.similarity(heard: "intern", script: "international") >= 0.7, "volatile prefix")
}

// Non-ASCII numerals (superscripts, fractions, Arabic-Indic digits) must not crash normalization.
do {
    for text in ["4.5²", "3.2¹", "½", "٣", "x² = 4.5² and ½ of ٣"] {
        _ = SpokenForm.tokens(forText: text)
        _ = TextNormalizer.tokenize(text)
        let t = ScriptTracker(script: "The area is \(text) units today.")
        t.ingest(TranscriptUpdate(text: "the area is four point five units", isFinal: true, time: 0))
    }
    check(SpokenForm.tokens(forText: "4.5") == ["four", "point", "five"], "decimal still spoken")
    check(true, "non-ASCII numerals don't crash")
}

// Tracker: basic contract
do {
    let t = ScriptTracker(script: "the quick brown fox jumps over the lazy dog")
    t.ingest(TranscriptUpdate(text: "the quick brown", isFinal: false, time: 0))
    check(t.position == 3, "partial advances")
    t.ingest(TranscriptUpdate(text: "the quick brown fox jumps", isFinal: true, time: 1))
    check(t.position == 5, "final advances")
    t.ingest(TranscriptUpdate(text: "over the lazy dog", isFinal: true, time: 2))
    check(t.isFinished, "finishes")
    t.moveTo(2)
    check(t.position == 2, "moveTo")
    t.reset()
    check(t.position == 0, "reset")
}

// Tracker: one coincidental stop word must not jump.
do {
    let t = ScriptTracker(script: "Welcome back to the show. Today we talk about the history of the river and the city that grew beside it.")
    t.ingest(TranscriptUpdate(text: "welcome back to the show", isFinal: true, time: 0))
    let p = t.position
    t.ingest(TranscriptUpdate(text: "and the", isFinal: false, time: 1))
    check(t.position <= p + 1, "stop words don't jump ahead")
    check(t.lastEvent == .held || t.position <= p + 1, "held on stop words")
}

// Tracker: numbers spoken as words match digits in the script.
do {
    let t = ScriptTracker(script: "We grew 40% in 2025 and served 1,200 schools.")
    t.ingest(TranscriptUpdate(text: "we grew forty percent in twenty twenty five and served", isFinal: false, time: 0))
    check(t.position == 7, "spoken numbers match digits (got \(t.position))")
}

// Tracker: revisions of earlier partial words don't break tracking.
do {
    let t = ScriptTracker(script: "Their new product launches next week in four cities.")
    t.ingest(TranscriptUpdate(text: "there knew product", isFinal: false, time: 0))
    t.ingest(TranscriptUpdate(text: "their new product launches next", isFinal: false, time: 1))
    check(t.position == 5, "revised partial (got \(t.position))")
}

// Tracker: lookahead / sentence range.
do {
    let t = ScriptTracker(script: "One two three four. Five six seven.")
    t.ingest(TranscriptUpdate(text: "one two three", isFinal: false, time: 0))
    check(t.lookahead == 4, "lookahead pre-scrolls at sentence end (got \(t.lookahead))")
    check(t.currentSentenceRange == 0..<4, "sentence range")
}

// Points: basic contract
do {
    let p = PointsTracker(points: ["Problem: students waste hours planning", "Demo the search feature", "Pricing is free"])
    check(p.states[0].status == .current, "first point current")
    p.ingest(TranscriptUpdate(text: "so students waste so many hours planning their classes", isFinal: true, time: 0))
    check(p.states[0].status == .covered, "point covered by paraphrase")
    check(p.states[1].status == .current, "next point current")
    p.markCovered(1)
    check(p.states[1].status == .covered && p.states[2].status == .current, "markCovered")
    p.focus(1)
    check(p.states[1].status == .current, "focus")
    p.reset()
    check(p.states.map(\.status) == [.current, .upcoming, .upcoming], "reset")
}

// MARK: Voice-follow benchmark

let seeds: [UInt64] = Array(1...(quick ? 4 : 16))
print("\nVOICE-FOLLOW BENCHMARK  (\(seeds.count) seeds/scenario; simulated recognizer: ~10% substitutions, 4% drops,")
print("2% insertions, homophones, volatile partials that revise, finals every 6-16 words)\n")
print(pad("scenario", 30) + lpad("steady", 8) + lpad("mean|err|", 10) + lpad("p95", 6) + lpad("≤2w", 7) + lpad("recover", 9)
      + lpad("drift", 7) + lpad("final", 7) + lpad("badjump", 9) + lpad("ingest µs", 11) + "  result")
var halo: [FollowSummary] = []
for sc in followScenarios() where selected(sc.name) {
    let s = summarize(sc, seeds: seeds) { ScriptTracker(script: $0) }
    halo.append(s)
    let rec = s.recoveryMax == 0 && s.recoveryMean == 0 ? "-" : String(format: "%.1f/%d", s.recoveryMean, s.recoveryMax)
    print(pad(s.name, 30) + lpad(String(format: "%.2f", s.steadyErr), 8) + lpad(String(format: "%.2f", s.meanErr), 10) + lpad(String(format: "%.0f", s.p95), 6)
          + lpad(String(format: "%.0f%%", s.within2 * 100), 7) + lpad(rec, 9) + lpad("\(s.adlibDrift)", 7)
          + lpad(String(format: "%.1f", s.finalErr), 7) + lpad(String(format: "%.2f", s.wrongJumps), 9)
          + lpad(String(format: "%.0f/%.0f", s.ingestMeanUs, s.ingestMaxUs), 11)
          + "  " + (s.passed ? "PASS" : "FAIL " + s.why.joined(separator: "; ")))
    check(s.passed, "benchmark: \(s.name)")
}
print("steady = mean |error| in words outside recovery windows; mean|err| includes them.")
print("recover = words until within 2 words of truth after a skip/re-read/ad-lib (mean/worst); drift = max forward")
print("movement during ad-libs; badjump = updates >8 words off outside recovery windows, per run.")

if showBaselines {
    print("\nBASELINES (same scenarios, same seeds): mean |error| in words / scenarios passed")
    let makers: [(String, (String) -> Follower)] = [
        ("Halo ScriptTracker", { ScriptTracker(script: $0) }),
        ("greedy fuzzy forward-only", { GreedyFollower(script: $0) }),
        ("naive exact (old placeholder)", { NaiveFollower(script: $0) }),
    ]
    for (name, make) in makers {
        let sums = name.hasPrefix("Halo") ? halo : followScenarios().map { summarize($0, seeds: seeds, make: make) }
        let mean = sums.map(\.meanErr).reduce(0, +) / Double(sums.count)
        let within = sums.map(\.within2).reduce(0, +) / Double(sums.count)
        print("  " + pad(name, 32) + String(format: "mean|err| %6.2f   ≤2 words %3.0f%%   passed %2d/%d",
                                             mean, within * 100, sums.filter(\.passed).count, sums.count))
    }
}

// MARK: Performance: 5,000-word script

if only == nil {
    let script = longScript()
    let t = ScriptTracker(script: script)
    let w = t.words
    var sim = RecognizerSimulator(profile: .normal, rng: RNG(seed: 7))
    let start = w.firstIndex { $0.paragraph == 40 } ?? 0
    t.moveTo(start)
    // Straight read + far skip + ad-lib to exercise local, global and hold paths.
    let units = sim.units(for: [.read(start..<(start + 300)), .adlib("so anyway where was I let me think about that for a second"),
                                .read((start + 1500)..<(start + 1600))], words: w)
    var seg: [String] = []
    var ns: [UInt64] = []
    for (i, u) in units.enumerated() {
        seg.append(sim.rng.chance(0.1) ? sim.corrupt(u.text) : u.text)
        let final = seg.count >= 12
        let t0 = DispatchTime.now().uptimeNanoseconds
        t.ingest(TranscriptUpdate(text: seg.joined(separator: " "), isFinal: final, time: Double(i) * 0.4))
        ns.append(DispatchTime.now().uptimeNanoseconds - t0)
        if final { seg = [] }
    }
    let sorted = ns.sorted()
    let mean = Double(ns.reduce(0, +)) / Double(ns.count) / 1e6
    let p99 = Double(sorted[Int(Double(sorted.count) * 0.99)]) / 1e6
    let mx = Double(sorted.last!) / 1e6
    #if DEBUG
    let build = "debug"
    let budget = 6.0   // debug builds are ~3-5x slower; release must be < 2 ms
    #else
    let build = "release"
    let budget = 2.0
    #endif
    print(String(format: "\nPERF (%d words, %@ build): ingest mean %.3f ms, p99 %.3f ms, max %.3f ms  (budget p99 < %.1f ms)",
                 w.count, build, mean, p99, mx, budget))
    print("  ended at word \(t.position), truth \(units.last!.truth)")
    check(p99 < budget, "ingest p99 under budget on 5k-word script")
    check(abs(t.position - units.last!.truth) <= 3, "5k script far-skip re-acquired")
}

// MARK: Talking-points benchmark

print("\nTALKING-POINTS BENCHMARK (\(seeds.count) seeds; paraphrased speech through the same recognizer model)\n")
print(pad("scenario", 28) + lpad("recall", 8) + lpad("false", 7) + lpad("final ok", 10) + lpad("latency", 9) + "  result")
for sc in pointsScenarios() where selected(sc.name) {
    let s = runPoints(sc, seeds: seeds)
    let recall = s.expected == 0 ? "-" : String(format: "%.0f%%", Double(s.hit) / Double(s.expected) * 100)
    let lat = s.latencyPct.isEmpty ? "-" : String(format: "%.0f%%", s.latencyPct.reduce(0, +) / Double(s.latencyPct.count) * 100)
    print(pad(s.name, 28) + lpad(recall, 8) + lpad("\(s.falseChecks)", 7) + lpad("\(s.finalOK)/\(s.runs)", 10) + lpad(lat, 9)
          + "  " + (s.why == ["info only"] ? "INFO (not gated)" : s.passed ? "PASS" : "FAIL " + s.why.joined(separator: "; ")))
    check(s.passed, "points benchmark: \(s.name)")
}
print("latency = share of the point's utterance heard before it checked off.")

print("\n\(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
