import Foundation
import HaloCore

/// A talking-points scenario: a deck of points and a sequence of utterances, each optionally covering one point.
struct PointsScenario {
    var name: String
    var points: [String]
    var utterances: [(text: String, covers: Int?)]
    var asr: ASRProfile = .normal
    /// Final statuses expected (nil = don't check).
    var expectedFinal: [PointStatus]? = nil
    /// Informational rows are reported but don't fail the run (known limitation, tracked over time).
    var gated = true
}

let pitchDeck = [
    "Problem: students waste hours planning their schedules",
    "Demo the search feature",
    "Pricing is free for students",
    "Our team: three engineers from UW Madison",
    "The ask: we're raising $500k",
]
let pitchSay = [
    "so here's the thing every semester students lose like a whole weekend just trying to plan out their class schedule and it's a huge waste of time",
    "let me show you the search you type a course name and it instantly finds every section that fits",
    "and the best part is it costs nothing it's completely free for any student",
    "we are three engineers who met at UW Madison in a computer science class",
    "so we're raising five hundred thousand dollars to grow the team",
]
let sleepDeck = [
    "Most adults need seven to nine hours of sleep",
    "Caffeine stays in your body for about six hours",
    "Screens before bed delay melatonin",
    "Keep a consistent wake-up time, even on weekends",
]
let sleepSay = [
    "research keeps showing that grown ups really need somewhere between seven and nine hours of rest every night",
    "that afternoon coffee is still in your system six hours later because caffeine lingers",
    "scrolling on your phone in bed pushes back the melatonin your brain releases",
    "try to wake up at the same time every day yes even on saturday and sunday",
]
let chatter = "can everyone hear me okay let me just fix the microphone great thanks for coming the weather today is wonderful and I had a really nice lunch with some friends"
/// Off-topic but reuses point vocabulary (students, free, time, team, search) without making any point.
let trickyChatter = "back when I was one of the students here we had so much free time and our soccer team would search the whole campus for pizza"
/// Realistic off-topic aside that brushes against single point words.
let asideChatter = "quick story my roommate is an engineer and he spends hours every weekend fixing his old bike which is honestly a great feature of college life"
let chatter2 = "sorry one second my laptop is asking for an update I will deal with that later anyway where was I"

func pointsScenarios() -> [PointsScenario] {
    [
        PointsScenario(name: "paraphrased pitch", points: pitchDeck,
                       utterances: pitchSay.enumerated().map { ($0.element, $0.offset) },
                       expectedFinal: Array(repeating: .covered, count: 5)),
        PointsScenario(name: "paraphrased sleep talk", points: sleepDeck,
                       utterances: sleepSay.enumerated().map { ($0.element, $0.offset) },
                       expectedFinal: Array(repeating: .covered, count: 4)),
        PointsScenario(name: "skip a point", points: pitchDeck,
                       utterances: [(pitchSay[0], 0), (pitchSay[2], 2), (pitchSay[3], 3)],
                       expectedFinal: [.covered, .skipped, .covered, .covered, .current]),
        PointsScenario(name: "off-topic chatter", points: pitchDeck,
                       utterances: [(chatter, nil), (chatter2, nil)],
                       expectedFinal: [.current, .upcoming, .upcoming, .upcoming, .upcoming]),
        PointsScenario(name: "aside touching point words", points: pitchDeck,
                       utterances: [(asideChatter, nil)],
                       expectedFinal: [.current, .upcoming, .upcoming, .upcoming, .upcoming]),
        PointsScenario(name: "adversarial chatter (info)", points: pitchDeck,
                       utterances: [(trickyChatter, nil)],
                       expectedFinal: [.current, .upcoming, .upcoming, .upcoming, .upcoming], gated: false),
        PointsScenario(name: "chatter between points", points: sleepDeck,
                       utterances: [(chatter, nil), (sleepSay[0], 0), (sleepSay[1], 1), (chatter2, nil), (sleepSay[2], 2), (sleepSay[3], 3)],
                       expectedFinal: Array(repeating: .covered, count: 4)),
        PointsScenario(name: "silence", points: sleepDeck, utterances: [],
                       expectedFinal: [.current, .upcoming, .upcoming, .upcoming]),
        PointsScenario(name: "noisy ASR paraphrases", points: pitchDeck,
                       utterances: pitchSay.enumerated().map { ($0.element, $0.offset) }, asr: .noisy),
    ]
}

struct PointsSummary {
    var name: String
    var expected = 0, hit = 0, falseChecks = 0, finalOK = 0, runs = 0
    var latencyPct: [Double] = []
    var passed = true
    var why: [String] = []
}

func runPoints(_ sc: PointsScenario, seeds: [UInt64]) -> PointsSummary {
    var s = PointsSummary(name: sc.name)
    for seed in seeds {
        s.runs += 1
        let tracker = PointsTracker(points: sc.points)
        var sim = RecognizerSimulator(profile: sc.asr, rng: RNG(seed: seed))
        var time = 0.0
        var allowed = Set<Int>()   // points whose utterance has started
        var coveredAt: [Int: (utt: Int, word: Int)] = [:]
        for (ui, u) in sc.utterances.enumerated() {
            if let c = u.covers { allowed.insert(c) }
            let words = u.text.split(separator: " ").map(String.init)
            var seg: [String] = []
            var segLen = sim.rng.int(sc.asr.segment)
            func observe(_ wi: Int) {
                for st in tracker.states where st.status == .covered && coveredAt[st.id] == nil {
                    coveredAt[st.id] = (ui, wi)
                    if !allowed.contains(st.id) { s.falseChecks += 1 }
                }
            }
            for (wi, w) in words.enumerated() {
                var out = w
                if sim.rng.chance(sc.asr.drop) { out = "" } else if sim.rng.chance(sc.asr.substitution) { out = sim.corrupt(w) }
                seg.append(out)
                time += 0.4
                let final = seg.count >= segLen || wi == words.count - 1
                tracker.ingest(TranscriptUpdate(text: seg.filter { !$0.isEmpty }.joined(separator: " "), isFinal: final, time: time))
                observe(wi)
                if final { seg = []; segLen = sim.rng.int(sc.asr.segment) }
            }
            time += 1.0
            if traceEnabled(sc.name, seed) {
                print("  utt \(ui) covers \(u.covers.map(String.init) ?? "-"): " + tracker.states.map { "\($0.status.rawValue.prefix(4)) \(String(format: "%.2f", $0.coverage))" }.joined(separator: " | "))
            }
            if let c = u.covers {
                s.expected += 1
                if let at = coveredAt[c], at.utt == ui {
                    s.hit += 1
                    s.latencyPct.append(Double(at.word + 1) / Double(words.count))
                }
            }
        }
        if let exp = sc.expectedFinal, tracker.states.map(\.status) == exp { s.finalOK += 1 }
        else if sc.expectedFinal == nil { s.finalOK += 1 }
    }
    let recall = s.expected == 0 ? 1 : Double(s.hit) / Double(s.expected)
    let isNoisy = sc.asr.substitution > 0.15
    if recall < (isNoisy ? 0.8 : 0.9) { s.passed = false; s.why.append(String(format: "recall %.0f%%", recall * 100)) }
    if s.falseChecks > 0 { s.passed = false; s.why.append("\(s.falseChecks) false check-offs") }
    if s.finalOK < s.runs * (isNoisy ? 7 : 8) / 10 { s.passed = false; s.why.append("final statuses wrong in \(s.runs - s.finalOK)/\(s.runs)") }
    if !sc.gated { s.passed = true; s.why = ["info only"] }
    return s
}
