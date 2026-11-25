import Foundation
import HaloCore

// Minimal check runner: `swift run HaloChecks`. Exits non-zero on failure.
var failures = 0
var passed = 0
func check(_ cond: @autoclosure () -> Bool, _ name: String, file: String = #fileID, line: Int = #line) {
    if cond() { passed += 1 } else { failures += 1; print("FAIL \(name)  (\(file):\(line))") }
}

// Tokenizer
do {
    let w = TextNormalizer.tokenize("Hello, world! This is Halo.\n\n[pause]\nNext paragraph")
    check(w.map(\.normalized) == ["hello", "world", "this", "is", "halo", "next", "paragraph"], "tokenize words + skip stage direction")
    check(w[1].endsSentence && w[4].endsSentence, "sentence ends")
    check(w[5].paragraph == 1, "paragraph index")
}

// Tracker: straight read
do {
    let t = ScriptTracker(script: "the quick brown fox jumps over the lazy dog")
    t.ingest(TranscriptUpdate(text: "the quick brown", isFinal: false, time: 0))
    check(t.position == 3, "partial advances")
    t.ingest(TranscriptUpdate(text: "the quick brown fox jumps", isFinal: true, time: 1))
    check(t.position == 5, "final advances")
}

// Points
do {
    let p = PointsTracker(points: ["Problem: students waste hours planning", "Demo the search feature", "Pricing is free"])
    check(p.states[0].status == .current, "first point current")
    p.ingest(TranscriptUpdate(text: "so students waste so many hours planning their classes", isFinal: true, time: 0))
    check(p.states[0].status == .covered, "point covered by paraphrase")
    check(p.states[1].status == .current, "next point current")
}

// Benchmarks / scenario suites registered by other files can be appended here.

print("\(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
