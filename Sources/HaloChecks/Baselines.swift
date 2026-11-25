import Foundation
import HaloCore

/// The original placeholder: exact match within the next 4 words, consuming new words of the partial.
final class NaiveFollower: Follower {
    let words: [ScriptWord]
    private(set) var position = 0
    private var consumed = 0
    init(script: String) { words = TextNormalizer.tokenize(script) }
    func ingest(_ u: TranscriptUpdate) -> Int {
        let heard = TextNormalizer.words(u.text)
        for w in heard.dropFirst(min(consumed, heard.count)) {
            let end = min(words.count, position + 4)
            if let hit = (position..<end).first(where: { words[$0].normalized == w }) { position = hit + 1 }
        }
        consumed = u.isFinal ? 0 : heard.count
        return position
    }
    func moveTo(_ i: Int) { position = max(0, min(words.count, i)); consumed = 0 }
}

/// A typical open-source approach (greedy, forward-only, word-level fuzzy matching with ±5 word resync,
/// re-run on each cumulative partial from the segment's start position). Written from the description of
/// such matchers, not copied.
final class GreedyFollower: Follower {
    let words: [ScriptWord]
    private(set) var position = 0
    private var segmentStart = 0
    init(script: String) { words = TextNormalizer.tokenize(script) }

    private func fuzzy(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let shorter = min(a.count, b.count)
        if shorter >= 3 && (a.hasPrefix(b) || b.hasPrefix(a)) { return true }
        if shorter <= 2 { return false }
        let d = SpokenFormProxy.distance(a, b)
        return shorter <= 4 ? d <= 1 : shorter <= 8 ? d <= 2 : d <= max(a.count, b.count) / 3
    }

    func ingest(_ u: TranscriptUpdate) -> Int {
        let heard = TextNormalizer.words(u.text)
        var si = segmentStart, ri = 0
        while si < words.count && ri < heard.count {
            if fuzzy(words[si].normalized, heard[ri]) { si += 1; ri += 1; continue }
            var found = false
            for k in 1...5 where ri + k < heard.count {
                if fuzzy(words[si].normalized, heard[ri + k]) { ri += k; found = true; break }
            }
            if found { continue }
            for k in 1...5 where si + k < words.count {
                if fuzzy(words[si + k].normalized, heard[ri]) { si += k; found = true; break }
            }
            if found { continue }
            ri += 1
        }
        position = max(position, si)
        if u.isFinal { segmentStart = position }
        return position
    }
    func moveTo(_ i: Int) { position = max(0, min(words.count, i)); segmentStart = position }
}

enum SpokenFormProxy {
    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a.utf8), y = Array(b.utf8)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var prev = Array(0...y.count), cur = prev
        for i in 1...x.count {
            cur[0] = i
            for j in 1...y.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)) }
            swap(&prev, &cur)
        }
        return prev[y.count]
    }
}
