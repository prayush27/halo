import Foundation

/// What the last `ingest` did. Useful for UI hints ("re-synced") and for the benchmark.
public enum TrackerEvent: Sendable, Equatable {
    /// Nothing new to align (empty or unchanged input).
    case none
    /// Speech heard but it didn't confidently match the script near the current position (ad-lib, noise): held still.
    case held
    /// Normal word-by-word advance.
    case advanced(from: Int, to: Int)
    /// Speaker skipped ahead; re-acquired with a multi-word match.
    case skippedForward(from: Int, to: Int)
    /// Speaker went back (re-read); re-synced backward.
    case resyncedBack(from: Int, to: Int)
    /// A far jump is being considered and waits for one more agreeing word before committing.
    case pendingJump(to: Int)
}

/// Follows a speaker through a script, word by word.
///
/// Contract (the app depends on this; keep it stable):
/// - `init(script:)` tokenizes the script.
/// - `ingest(_:)` is called for every recognizer update (partial and final). It returns the index into
///   `words` of the next word the speaker is expected to say (0...words.count). It must be cheap (< 2 ms
///   for a 5,000-word script) because it runs on every partial result.
/// - `moveTo(_:)` is a manual override (arrow keys, click, "back a line"). Tracking resumes from there.
/// - `position` is the current index; `confidence` 0...1 reflects how sure the last match was.
///
/// Additional API (optional for the app):
/// - `lastEvent`: what the last `ingest` did (advance / hold / skip / re-sync / pending).
/// - `lookahead`: where the UI may pre-scroll to. Equals `position`, except when the speaker is on the
///   last couple of words of a sentence, where it is the first word of the next sentence.
/// - `currentSentenceRange`: word indices of the sentence containing `position`.
///
/// Algorithm (evidence: `swift run HaloChecks` scenario benchmark):
/// 1. Both script and recognizer text are canonicalized to a "spoken form" (`SpokenForm`): numbers,
///    currency, percent, ordinals, years, contractions and abbreviations expand to words, fillers drop.
/// 2. Each script token gets an IDF weight over sentences (stop words low, rare words high).
/// 3. On every update the recent heard tail (last ~12 tokens across segments; partials are cumulative
///    and may revise earlier words, so the tail is rebuilt from scratch each time) is aligned against a
///    window of the script around the current position with a recency-weighted Smith–Waterman local
///    alignment. Word similarity = max(exact, edit-distance ratio, phonetic key, truncated prefix).
/// 4. Policy: an alignment anchored at the current position advances freely (rate-capped by the
///    gap penalties and a minimum new-evidence weight per word advanced). An alignment detached from the
///    current position (skip ahead / re-read) needs ≥3 matched words, high density and either strong
///    evidence or one more agreeing update. Small backward moves (recognizer revisions) are ignored.
/// 5. If nothing in the window explains the recent words, a bigram index over the whole script proposes
///    far candidates (paragraph skips), verified by the same alignment with stricter thresholds.
///    Among similar candidates the nearest one forward wins (repeated phrases).
public final class ScriptTracker {
    public let words: [ScriptWord]
    public private(set) var position: Int = 0
    public private(set) var confidence: Double = 0
    public private(set) var lastEvent: TrackerEvent = .none

    // MARK: Tuning (internal so HaloChecks can't depend on it; values chosen with the benchmark)
    static let tailLength = 12
    static let recencyTau: Float = 4
    static let windowBack = 60
    static let windowForward = 90
    static let heardGap: Float = 0.35
    static let scriptGap: Float = 0.3
    static let substitution: Float = 0.15
    static let matchFloor: Float = 0.55

    // MARK: Canonical script
    private var canon: [Int32] = []          // vocab id per canonical token
    private var canonWord: [Int32] = []      // owning word index per canonical token
    private var wordFirstCanon: [Int] = []   // first canonical token of each word (count+1 entries)
    private var vocab: [SpokenForm.Prepared] = []
    private var vocabWeight: [Float] = []
    private var vocabIndex: [String: Int32] = [:]
    private var vocabByLength: [[Int32]] = []
    private var bigrams: [UInt64: [Int32]] = [:]     // (v_p, v_p+1) -> p
    private var skipgrams: [UInt64: [Int32]] = [:]   // (v_p, v_p+2) -> p

    // MARK: Heard stream
    private final class SimRow {
        var sims: [Int32: Float] = [:]
        var top: [Int32] = []   // vocab ids with sim >= 0.75, best first (max 4)
    }
    private struct Heard { let text: String; let row: SimRow }
    private var simCache: [String: SimRow] = [:]
    private var history: [Heard] = []
    private var historyBase = 0
    private var segment: [Heard] = []
    private var barrier = 0
    private var lastTailKey: [String] = []

    // MARK: Position state
    private var cpos = 0
    private struct Pending { var q: Int; var matches: Int }
    private var pending: Pending?

    public init(script: String) {
        self.words = TextNormalizer.tokenize(script)
        buildCanon()
    }

    public var isFinished: Bool { position >= words.count }

    public var lookahead: Int {
        guard position > 0, position < words.count else { return position }
        let s = words[position].sentence
        var end = position
        while end < words.count, words[end].sentence == s { end += 1 }
        return end - position <= 2 ? end : position
    }

    public var currentSentenceRange: Range<Int> {
        guard !words.isEmpty else { return 0..<0 }
        let i = min(position, words.count - 1)
        let s = words[i].sentence
        var a = i, b = i + 1
        while a > 0, words[a - 1].sentence == s { a -= 1 }
        while b < words.count, words[b].sentence == s { b += 1 }
        return a..<b
    }

    // MARK: Public API

    @discardableResult
    public func ingest(_ update: TranscriptUpdate) -> Int {
        let toks = SpokenForm.tokens(forText: update.text).map { Heard(text: $0, row: row(for: $0)) }
        segment = toks
        defer {
            if update.isFinal {
                history.append(contentsOf: segment)
                segment = []
                if history.count > 64 {
                    let drop = history.count - 64
                    history.removeFirst(drop)
                    historyBase += drop
                }
            }
        }
        // Tail across finalized history + current segment, after the barrier.
        let total = historyBase + history.count + segment.count
        let start = max(barrier, total - Self.tailLength, historyBase)
        var tail: [Heard] = []
        tail.reserveCapacity(Self.tailLength)
        var abs = start
        while abs < total {
            let k = abs - historyBase
            tail.append(k < history.count ? history[k] : segment[k - history.count])
            abs += 1
        }
        let key = tail.map(\.text)
        guard !tail.isEmpty, key != lastTailKey else { lastEvent = .none; return position }
        lastTailKey = key
        decide(tail: tail, tailStartAbs: start)
        return position
    }

    public func moveTo(_ index: Int) {
        let w = max(0, min(words.count, index))
        cpos = wordFirstCanon[w]
        position = w
        barrier = historyBase + history.count + segment.count
        pending = nil
        lastTailKey = []
        lastEvent = .none
    }

    public func reset() {
        history = []; segment = []; historyBase = 0; barrier = 0
        moveTo(0)
        confidence = 0
    }

    // MARK: Setup

    private func buildCanon() {
        var counts: [Int32: Int] = [:]
        var sentenceDF: [Int32: Set<Int>] = [:]
        wordFirstCanon = []
        for (wi, w) in words.enumerated() {
            wordFirstCanon.append(canon.count)
            for t in SpokenForm.tokens(forRaw: w.display) where !SpokenForm.fillers.contains(t) {
                let id: Int32
                if let e = vocabIndex[t] { id = e } else {
                    id = Int32(vocab.count); vocabIndex[t] = id; vocab.append(SpokenForm.Prepared(t))
                }
                canon.append(id); canonWord.append(Int32(wi))
                counts[id, default: 0] += 1
                sentenceDF[id, default: []].insert(w.sentence)
            }
        }
        wordFirstCanon.append(canon.count)
        let sentences = Float((words.last?.sentence ?? 0) + 1)
        let norm = log(1 + sentences)
        vocabWeight = vocab.enumerated().map { (i, p) in
            if Self.stopWords.contains(p.text) { return 0.3 }
            let df = Float(sentenceDF[Int32(i)]?.count ?? 1)
            let idf = log(1 + sentences / df) / max(norm, 0.0001)
            return min(1.2, max(0.45, 0.45 + 0.75 * idf))
        }
        vocabByLength = Array(repeating: [], count: 64)
        for (i, p) in vocab.enumerated() { vocabByLength[min(63, p.bytes.count)].append(Int32(i)) }
        for p in 0..<canon.count {
            if p + 1 < canon.count, !(isStop(canon[p]) && isStop(canon[p + 1])) {
                bigrams[Self.pairKey(canon[p], canon[p + 1]), default: []].append(Int32(p))
            }
            if p + 2 < canon.count, !(isStop(canon[p]) && isStop(canon[p + 2])) {
                skipgrams[Self.pairKey(canon[p], canon[p + 2]), default: []].append(Int32(p))
            }
        }
    }

    private func isStop(_ v: Int32) -> Bool { vocabWeight[Int(v)] < 0.31 }
    private static func pairKey(_ a: Int32, _ b: Int32) -> UInt64 { UInt64(UInt32(a)) << 32 | UInt64(UInt32(b)) }

    private func row(for text: String) -> SimRow {
        if let r = simCache[text] { return r }
        let r = SimRow()
        let h = SpokenForm.Prepared(text)
        let lh = h.bytes.count
        var scored: [(Int32, Float)] = []
        // Only lengths that can reach the similarity floor, plus all for phonetic/prefix (cheap checks).
        for len in 0..<vocabByLength.count where !vocabByLength[len].isEmpty {
            let lengthOK = abs(len - lh) <= 3 || (lh >= 4 && len > lh)
            for id in vocabByLength[len] {
                let p = vocab[Int(id)]
                if !lengthOK && p.phon != h.phon { continue }
                let s = Float(SpokenForm.similarity(h, p))
                if s > 0 { r.sims[id] = s; if s >= 0.75 { scored.append((id, s)) } }
            }
        }
        r.top = scored.sorted { $0.1 > $1.1 }.prefix(4).map(\.0)
        if simCache.count > 4096 { simCache.removeAll(keepingCapacity: true) }
        simCache[text] = r
        return r
    }

    // MARK: Alignment

    /// Best local alignment ending at the newest heard tokens, summarized per candidate position.
    private struct Cand {
        var q: Int            // proposed next-expected canonical index (last matched + 1)
        var score: Float      // recency-weighted alignment score
        var start: Int        // first matched script index of the alignment
        var matches: Int      // matched tokens
        var weight: Float     // sum of IDF weight * sim of matches
        var newWeight: Float  // weight of matches at script index >= cpos
        var newMatches: Int   // matches at script index >= cpos
        var newSubs: Int      // substitutions (heard word aligned to a different script word) at index >= cpos
        var firstHeard: Int   // tail index of the first matched heard token
        var lastHeard: Int    // tail index of the last matched heard token
    }

    private struct Cell {
        var score: Float = 0
        var start: Int32 = -1
        var lastJ: Int32 = -1
        var matches: Int16 = 0
        var firstH: Int16 = -1
        var lastH: Int16 = -1
        var weight: Float = 0
        var newWeight: Float = 0
        var newMatches: Int16 = 0
        var newSubs: Int16 = 0
    }

    private func align(tail: [Heard], lo: Int, hi: Int) -> [Cand] {
        let n = tail.count, W = hi - lo
        guard n > 0, W > 0 else { return [] }
        var prev = [Cell](repeating: Cell(), count: W + 1)
        var cur = prev
        var best: [Int: Cand] = [:]
        for i in 0..<n {
            let rec = exp(-Float(n - 1 - i) / Self.recencyTau)
            let sims = tail[i].row.sims
            cur[0] = Cell()
            for jj in 1...W {
                let j = lo + jj - 1
                let v = canon[j]
                var c = Cell()
                // Diagonal: match or substitution.
                let d = prev[jj - 1]
                let s = sims[v] ?? 0
                if s >= Self.matchFloor {
                    let w = vocabWeight[Int(v)] * s
                    let base = d.score > 0 ? d : Cell()
                    c = base
                    c.score = base.score + rec * w
                    if base.start < 0 { c.start = Int32(j); c.firstH = Int16(i) }
                    c.lastJ = Int32(j); c.lastH = Int16(i)
                    c.matches += 1; c.weight += w
                    if j >= cpos { c.newWeight += w; c.newMatches += 1 }
                } else if d.score > 0 {
                    c = d; c.score -= Self.substitution * rec
                    if j >= cpos { c.newSubs += 1 }
                }
                // Heard gap (ad-lib / recognizer insertion).
                let u = prev[jj]
                if u.score - Self.heardGap * rec > c.score { c = u; c.score -= Self.heardGap * rec }
                // Script gap (dropped / skipped word).
                let l = cur[jj - 1]
                if l.score - Self.scriptGap * rec > c.score { c = l; c.score -= Self.scriptGap * rec }
                if c.score <= 0 { c = Cell() }
                cur[jj] = c
            }
            swap(&prev, &cur)
        }
        // prev now holds the last heard row.
        for jj in 1...W {
            let c = prev[jj]
            guard c.score > 0, c.lastJ >= 0 else { continue }
            let q = Int(c.lastJ) + 1
            if let b = best[q], b.score >= c.score { continue }
            best[q] = Cand(q: q, score: c.score, start: Int(c.start), matches: Int(c.matches), weight: c.weight,
                           newWeight: c.newWeight, newMatches: Int(c.newMatches), newSubs: Int(c.newSubs), firstHeard: Int(c.firstH), lastHeard: Int(c.lastH))
        }
        return Array(best.values)
    }

    // MARK: Policy

    private func decide(tail: [Heard], tailStartAbs: Int) {
        let n = tail.count
        let C = canon.count
        let from = cpos
        let lo = max(0, cpos - Self.windowBack), hi = min(C, cpos + Self.windowForward)
        // Three separate alignments so a jump path can never borrow matches from the current position:
        // continuity (around here), forward jump (strictly ahead), backward re-read (strictly behind).
        let cands = align(tail: tail, lo: max(0, cpos - 12), hi: min(C, cpos + 40))
        let ahead = cpos + 3 < hi ? align(tail: tail, lo: cpos + 3, hi: hi) : []
        let behind = lo < cpos - 2 ? align(tail: tail, lo: lo, hi: cpos - 2) : []
        let stayScore = cands.filter { $0.q <= cpos && $0.q >= cpos - 2 }.map(\.score).max() ?? 0
        // Best explanation of the speech anchored where we are. Jumps must beat it clearly, so a
        // repeated phrase elsewhere can't win on the same words the local alignment explains.
        let nearScore = cands.filter { $0.q >= cpos - 3 && $0.q <= cpos + 8 && $0.start <= cpos + 3 }.map(\.score).max() ?? 0

        // 1) Continuity: alignment anchored at (or just after) the current position.
        var bestCont: Cand?
        for c in cands where c.q > cpos && c.start <= cpos + 3 && c.lastHeard >= n - 3 {
            let adv = c.q - cpos
            // Evidence per word advanced: one stop word may advance one word; bigger steps need content
            // words or several agreeing matches (multi-word agreement).
            let need: Float = adv <= 1 ? 0.25 : min(1.0, 0.2 * Float(adv))
            guard c.newWeight >= need || c.newMatches >= 3 else { continue }
            // Rate cap: each advanced word needs a heard word, allowing an occasional dropped word.
            let subs = min(c.newSubs, c.newMatches)
            guard adv - c.newMatches - subs <= 1 + c.newMatches / 3 else { continue }
            if bestCont == nil || c.score - 0.004 * Float(adv) > bestCont!.score - 0.004 * Float(bestCont!.q - cpos) {
                bestCont = c
            }
        }

        // 2) Jumps inside the wide window: skip ahead or re-read behind.
        var bestJump: Cand?
        for c in ahead + behind where jumpEvidence(c, n: n, global: false) {
            let adjusted = c.score - jumpDistancePenalty(c.q)
            if bestJump == nil || adjusted > bestJump!.score - jumpDistancePenalty(bestJump!.q) { bestJump = c }
        }
        let contScore = bestCont?.score ?? stayScore
        if let j = bestJump, j.score <= max(contScore, stayScore, nearScore) + 0.5 { bestJump = nil }

        // 3) Global re-acquire when nothing local explains the latest words.
        if bestJump == nil && bestCont == nil && recentUnexplained(cands + ahead + behind, n: n) {
            bestJump = globalSearch(tail: tail, excluding: lo..<hi, stayScore: max(stayScore, nearScore))
        }

        if let j = bestJump {
            let strong = j.matches >= 5 && j.weight >= 3.2 && Float(j.matches) / Float(n - j.firstHeard) >= 0.7
            if strong || confirmsPending(j) {
                commitJump(j, tailStartAbs: tailStartAbs, from: from)
                return
            }
            pending = Pending(q: j.q, matches: j.matches)
            lastEvent = .pendingJump(to: wordIndex(j.q))
            // Keep following locally while a jump is pending.
        }

        if let c = bestCont {
            cpos = c.q
            position = wordIndex(cpos)
            confidence = Double(min(1, 0.35 + c.score / 2.2))
            if case .pendingJump = lastEvent {} else { lastEvent = .advanced(from: wordIndex(from), to: position) }
            if let p = pending, p.q <= cpos { pending = nil }
            return
        }
        if bestJump == nil {
            // Hold. Speech that matches nothing near here lowers confidence; matches at the current spot keep it.
            let recentHit = cands.contains { $0.q == cpos && $0.lastHeard >= n - 2 }
            confidence = recentHit ? max(confidence, 0.6) : confidence * 0.75
            lastEvent = .held
            if let p = pending, !cands.contains(where: { abs($0.q - p.q) <= 6 && $0.lastHeard >= n - 2 }) { pending = nil }
        }
    }

    private func jumpEvidence(_ c: Cand, n: Int, global: Bool) -> Bool {
        let span = n - c.firstHeard
        guard c.lastHeard >= n - 2, span > 0 else { return false }
        let density = Float(c.matches) / Float(span)
        if global { return c.matches >= 4 && c.weight >= 2.6 && density >= 0.65 }
        return c.matches >= 3 && c.weight >= 1.9 && density >= 0.6
    }

    private func jumpDistancePenalty(_ q: Int) -> Float {
        q >= cpos ? 0.003 * Float(q - cpos) : 0.008 * Float(cpos - q)
    }

    private func confirmsPending(_ j: Cand) -> Bool {
        guard let p = pending else { return false }
        return j.q >= p.q - 1 && j.q <= p.q + 6 && j.matches > p.matches
    }

    private func recentUnexplained(_ cands: [Cand], n: Int) -> Bool {
        guard n >= 4 else { return false }
        // Latest words have no decent local alignment ending at them.
        return !cands.contains { $0.lastHeard >= n - 2 && $0.matches >= 2 && $0.weight >= 1.2 }
    }

    private func globalSearch(tail: [Heard], excluding local: Range<Int>, stayScore: Float) -> Cand? {
        let n = tail.count
        let first = max(0, n - 8)
        var votes: [Int: Int] = [:]   // diagonal bucket (script index - heard index) / 4 -> votes
        func vote(_ i: Int, _ gap: Int, _ index: [UInt64: [Int32]]) {
            for a in tail[i].row.top.prefix(3) {
                for b in tail[i + gap].row.top.prefix(3) {
                    guard let ps = index[Self.pairKey(a, b)], ps.count <= 40 else { continue }
                    for p in ps { votes[(Int(p) - i) >> 2, default: 0] += 1 }
                }
            }
        }
        for i in first..<n {
            if i + 1 < n { vote(i, 1, bigrams) }
            if i + 2 < n { vote(i, 2, skipgrams) }
        }
        let top = votes.filter { $0.value >= 2 }.sorted { $0.value > $1.value }.prefix(4)
        var best: Cand?
        var bestAdj: Float = -.infinity
        var runnerUp: Float = -.infinity
        for (bucket, _) in top {
            let center = bucket << 2
            let lo = max(0, center - 4), hi = min(canon.count, center + n + 8)
            guard lo < hi, !(local.contains(lo) && local.contains(hi - 1)) else { continue }
            for c in align(tail: tail, lo: lo, hi: hi) where c.q != cpos && jumpEvidence(c, n: n, global: true) {
                guard c.score > stayScore + 0.5 else { continue }
                let adj = c.score - (c.q >= cpos ? 0.0005 : 0.001) * Float(abs(c.q - cpos))
                if adj > bestAdj { runnerUp = bestAdj; bestAdj = adj; best = c }
                else if adj > runnerUp, let b = best, abs(c.q - b.q) > n { runnerUp = adj }
            }
        }
        // Ambiguous repeated phrase far away: wait for more words rather than guess.
        if best != nil, bestAdj - runnerUp < 0.3 { return nil }
        return best
    }

    private func commitJump(_ j: Cand, tailStartAbs: Int, from: Int) {
        cpos = min(canon.count, j.q)
        position = wordIndex(cpos)
        barrier = tailStartAbs + max(0, j.firstHeard)
        lastTailKey = []
        pending = nil
        confidence = Double(min(1, 0.3 + j.score / 3))
        lastEvent = j.q > from ? .skippedForward(from: wordIndex(from), to: position)
                               : .resyncedBack(from: wordIndex(from), to: position)
    }

    private func wordIndex(_ c: Int) -> Int {
        c >= canon.count ? words.count : Int(canonWord[c])
    }

    static let stopWords: Set<String> = [
        "a", "an", "the", "and", "or", "but", "if", "of", "to", "in", "on", "at", "by", "for", "with", "from",
        "as", "is", "are", "was", "were", "be", "been", "am", "it", "its", "this", "that", "these", "those",
        "i", "you", "he", "she", "we", "they", "me", "him", "her", "us", "them", "my", "your", "our", "their",
        "so", "do", "does", "did", "not", "no", "yes", "just", "will", "would", "can", "could", "have", "has",
        "had", "there", "here", "what", "which", "who", "how", "when", "then", "than", "up", "out", "about",
        "into", "over", "s", "all", "some", "very", "really", "like", "well", "okay", "oh", "now", "also",
    ]
}
