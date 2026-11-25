import Foundation
import HaloCore

// MARK: - Scripts

let launchScript = """
Good morning, everyone. Thanks for joining us today. I'm going to walk you through why we built Halo, what it does, and where we're taking it next.

Every week, millions of people record videos, teach classes, and lead meetings from a laptop. Most of them don't read from a script, because looking down at notes breaks eye contact with the audience. In our survey of 2,400 creators, 63% said they lose their place at least once per recording. That's the problem we set out to solve, and that's exactly why we built Halo.

Halo sits right under your camera. It listens to your voice on your own Mac and follows you word by word. If you pause, it waits. If you skip a sentence, it catches up. If you go back to repeat a line, it goes back with you. Dr. Rivera, a professor in our pilot, told us she forgot the prompter was even there.

We tested Halo with 150 speakers across 12 countries. On average, they recorded 40% fewer retakes and finished their videos 18 minutes faster. Those numbers matter, because time is the one thing creators can't buy more of. And that's exactly why we built Halo.

Privacy is not a feature we added later. Your audio never leaves your computer, and nobody on your screen share can see the script. You don't need an account, and the core app is free forever.

Next year we'll add slide sync, a rehearsal coach, and support for 20 more languages. If you'd like to help us test them, scan the code on the screen or visit our website. Thank you so much for listening, and let's get started.
"""

/// A script with a phrase that repeats close together (the classic wrong-jump trap).
let repeatScript = """
We start with the basics. Remember to breathe, remember to smile, and remember to look at the lens.

Now let's talk about pacing. Speak slowly at first. Remember to breathe, remember to smile, and remember to look at the lens.

Finally, practice once out loud. Then record. Remember to breathe, remember to smile, and remember to look at the lens. You've got this.
"""

/// Deterministic ~5,000-word script for performance and long-script robustness.
func longScript(words target: Int = 5000) -> String {
    var rng = RNG(seed: 99)
    let subjects = ["our team", "the student", "every creator", "a teacher", "the speaker", "this project", "the audience", "my manager", "the new design", "our research"]
    let verbs = ["builds", "explains", "measures", "improves", "records", "questions", "shares", "reviews", "tests", "describes"]
    let objects = ["the quarterly results", "a simple prototype", "their weekly schedule", "the hardest problem", "a careful experiment",
                   "an honest answer", "the river delta", "seventeen small changes", "the final presentation", "a better microphone",
                   "the morning lecture", "a quiet library", "the budget forecast", "an orange notebook", "the long hallway"]
    let tails = ["before lunch", "with great care", "in the evening", "for the first time", "without any help", "during the winter",
                 "after the meeting", "near the window", "on a Tuesday", "while traveling"]
    var out = ""
    var count = 0
    var sentences = 0
    while count < target {
        let s = "\(rng.pick(subjects).capitalizedFirst) \(rng.pick(verbs)) \(rng.pick(objects)) \(rng.pick(tails))."
        out += s + " "
        count += s.split(separator: " ").count
        sentences += 1
        if sentences % 6 == 0 { out += "\n\n" }
    }
    return out
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - Plan helpers

func sentenceRange(_ words: [ScriptWord], _ s: Int) -> Range<Int> {
    let a = words.firstIndex { $0.sentence == s } ?? words.count
    let b = words.firstIndex { $0.sentence > s } ?? words.count
    return a..<b
}
func paragraphRange(_ words: [ScriptWord], _ p: Int) -> Range<Int> {
    let a = words.firstIndex { $0.paragraph == p } ?? words.count
    let b = words.firstIndex { $0.paragraph > p } ?? words.count
    return a..<b
}
func sentences(_ words: [ScriptWord], _ r: ClosedRange<Int>) -> Range<Int> {
    sentenceRange(words, r.lowerBound).lowerBound..<sentenceRange(words, r.upperBound).upperBound
}

// MARK: - Follow scenarios (add new ones here)

func followScenarios() -> [FollowScenario] {
    [
        FollowScenario(name: "straight read", script: launchScript, plan: { w in [.read(0..<w.count)] }),

        FollowScenario(name: "skip a sentence", script: launchScript, plan: { w in
            // Paragraph 1 (sentences 0-6): read 3 and 4, skip 5, continue.
            [.read(sentences(w, 0...4)), .read(sentences(w, 6...12))]
        }),

        FollowScenario(name: "skip a paragraph", script: launchScript, plan: { w in
            [.read(paragraphRange(w, 0).lowerBound..<paragraphRange(w, 1).upperBound),
             .read(paragraphRange(w, 3).lowerBound..<paragraphRange(w, 4).upperBound)]
        }),

        FollowScenario(name: "skip two paragraphs", script: launchScript, plan: { w in
            [.read(paragraphRange(w, 0)), .pause(1.0), .read(paragraphRange(w, 3).lowerBound..<w.count)]
        }),

        FollowScenario(name: "ad-lib 10 words, return", script: launchScript, plan: { w in
            let r = sentenceRange(w, 6)
            return [.read(0..<r.upperBound),
                    .adlib("honestly I did not expect so many of you to show up today"),
                    .read(r.upperBound..<sentenceRange(w, 12).upperBound)]
        }),

        FollowScenario(name: "ad-lib using script words", script: launchScript, plan: { w in
            let r = sentenceRange(w, 8)
            return [.read(0..<r.upperBound),
                    .adlib("and by the way the survey was really fun for the creators who joined us"),
                    .read(r.upperBound..<sentenceRange(w, 14).upperBound)]
        }),

        FollowScenario(name: "re-read previous sentence", script: launchScript, plan: { w in
            [.read(0..<sentenceRange(w, 9).upperBound), .read(sentenceRange(w, 9).lowerBound..<sentenceRange(w, 14).upperBound)]
        }),

        FollowScenario(name: "go back a paragraph", script: launchScript, plan: { w in
            [.read(0..<paragraphRange(w, 2).upperBound), .pause(1.5), .read(paragraphRange(w, 1).lowerBound..<paragraphRange(w, 2).upperBound)]
        }),

        FollowScenario(name: "restart mid-sentence", script: launchScript, plan: { w in
            let r = sentenceRange(w, 10)
            return [.read(0..<(r.lowerBound + 5)), .adlib("sorry let me"), .read(r.lowerBound..<sentenceRange(w, 15).upperBound)]
        }),

        FollowScenario(name: "repeated phrase script", script: repeatScript, plan: { w in [.read(0..<w.count)] }),

        FollowScenario(name: "repeated phrase, skip ahead", script: repeatScript, plan: { w in
            // Read para 1, skip "Now let's talk about pacing. Speak slowly at first." and read the repeat in para 2.
            [.read(paragraphRange(w, 0)), .read(sentenceRange(w, 3).lowerBound..<w.count)]
        }),

        FollowScenario(name: "numbers & contractions", script: launchScript, plan: { w in
            [.read(paragraphRange(w, 1).lowerBound..<paragraphRange(w, 3).upperBound)]
        }, asr: ASRProfile(spellOut: 0.9)).startingAt(paragraph: 1),

        FollowScenario(name: "noisy ASR (20% errors)", script: launchScript, plan: { w in [.read(0..<w.count)] },
                       asr: .noisy, maxMeanError: 2.0),

        FollowScenario(name: "batched partials", script: launchScript, plan: { w in [.read(0..<w.count)] },
                       asr: .batched, maxMeanError: 2.0),

        FollowScenario(name: "pause mid-read", script: launchScript, plan: { w in
            let r = sentenceRange(w, 7)
            return [.read(0..<(r.lowerBound + 4)), .pause(4), .read((r.lowerBound + 4)..<sentenceRange(w, 12).upperBound)]
        }),

        FollowScenario(name: "manual move then read", script: launchScript, plan: { w in
            let p = paragraphRange(w, 4)
            return [.read(0..<20), .manual(p.lowerBound), .read(p)]
        }),

        FollowScenario(name: "long script (5k words)", script: longScript(), plan: { w in
            let mid = w.firstIndex { $0.paragraph == 30 } ?? 0
            return [.manual(mid), .read(mid..<(mid + 220)), .read((mid + 300)..<(mid + 420))]
        }, maxRecoveryWords: 9),
    ]
}

extension FollowScenario {
    /// Begin with a manual move to a paragraph (scenarios that don't start at word 0).
    func startingAt(paragraph p: Int) -> FollowScenario {
        var s = self
        let base = plan
        s.plan = { w in [.manual(paragraphRange(w, p).lowerBound)] + base(w) }
        return s
    }
}
