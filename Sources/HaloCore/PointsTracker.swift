import Foundation
import NaturalLanguage

public enum PointStatus: String, Sendable, Equatable {
    case upcoming
    case current
    case covered
    /// Passed over (a later point was covered first) — stays visible so it isn't forgotten.
    case skipped
}

public struct PointState: Sendable, Equatable, Identifiable {
    public let id: Int
    public let text: String
    public var status: PointStatus
    /// 0...1 estimate of how much of this point has been covered.
    public var coverage: Double
}

/// Tracks bullet talking points that the speaker covers in their own words.
///
/// Contract (the app depends on this; keep it stable):
/// - `init(points:)`, `ingest(_:) -> [PointState]` on every recognizer update, `markCovered(_:)`,
///   `focus(_:)` (manual: make a point current), `reset()`.
/// - Exactly one point is `.current` (the first not-covered point after the last covered one), unless all are covered.
///
/// Matching (all on-device):
/// - Points and speech are canonicalized (`SpokenForm`: numbers, contractions) and lemmatized with
///   `NLTagger(.lemma)` ("wasting" -> "waste"), stop words dropped. Each point keyword is IDF-weighted
///   across the points; generic presenter words ("talk", "thing", "today"…) are down-weighted.
/// - Keyword credit for a point = weighted share of its keywords heard in a sliding window of recent
///   speech (exact lemma, recognizer-typo fuzzy match, or a close `NLEmbedding.wordEmbedding` neighbor
///   for partial credit).
/// - When available, `NLEmbedding.sentenceEmbedding(for: .english)` adds a semantic score between the
///   window and the point; if unavailable the tracker falls back to keywords alone.
/// - The current point is preferred; a later point (or a previously skipped one) needs stronger evidence.
///   Covering a later point marks earlier uncovered ones `.skipped`. Speech used to cover a point is
///   consumed, so one sentence can't check off two points by accident.
public final class PointsTracker {
    public private(set) var states: [PointState]

    private struct Keyword { let lemma: String; let prepared: SpokenForm.Prepared; let weight: Double }
    private struct Point { let keywords: [Keyword]; let totalWeight: Double; let vector: [Double]? }
    private struct HeardWord { let lemma: String; let prepared: SpokenForm.Prepared; let raw: String }

    private var points: [Point] = []
    private var history: [HeardWord] = []      // finalized
    private var segment: [HeardWord] = []      // current (revisable) segment
    private var consumedUpTo = 0               // absolute heard index; earlier words can't cover new points
    private var ownedUntil = 0                 // words before this abs index that match `ownedLemmas` still belong
    private var ownedLemmas: Set<String> = []  // to the point just covered (the speaker finishing that thought)
    private var historyBase = 0
    private var semanticCache: [Int: Double] = [:]
    private var semanticWordsAt = -100
    private var lastKey: [String] = []

    private let sentenceEmbedding: NLEmbedding?
    private let wordEmbedding: NLEmbedding?

    // Tuning (chosen with the HaloChecks points benchmark).
    static let windowWords = 45
    static let coverThreshold = 0.4
    static let laterPointExtra = 0.15
    static let semanticBoost = 0.25
    static let semanticWords = 20

    public init(points texts: [String]) {
        states = texts.enumerated().map { PointState(id: $0.offset, text: $0.element, status: .upcoming, coverage: 0) }
        sentenceEmbedding = NLEmbedding.sentenceEmbedding(for: .english)
        wordEmbedding = NLEmbedding.wordEmbedding(for: .english)
        let lemmaLists = texts.map { Self.contentLemmas($0) }
        let df = lemmaLists.reduce(into: [String: Int]()) { acc, l in for w in Set(l) { acc[w, default: 0] += 1 } }
        let n = Double(max(texts.count, 1))
        points = zip(texts, lemmaLists).map { text, lemmas in
            var seen = Set<String>()
            let kws: [Keyword] = lemmas.compactMap { l in
                guard seen.insert(l).inserted else { return nil }
                let idf = log(1 + n / Double(df[l] ?? 1)) / log(1 + n)
                let generic = Self.genericWords.contains(l) ? 0.35 : 1.0
                return Keyword(lemma: l, prepared: SpokenForm.Prepared(l), weight: (0.5 + 0.5 * idf) * generic)
            }
            let vec = sentenceEmbedding?.vector(for: text.lowercased())
            return Point(keywords: kws, totalWeight: kws.reduce(0) { $0 + $1.weight }, vector: vec)
        }
        recomputeStatuses()
    }

    @discardableResult
    public func ingest(_ update: TranscriptUpdate) -> [PointState] {
        segment = Self.lemmatize(update.text).map { HeardWord(lemma: $0.lemma, prepared: SpokenForm.Prepared($0.lemma), raw: $0.raw) }
        defer {
            if update.isFinal {
                history.append(contentsOf: segment); segment = []
                if history.count > 200 { let d = history.count - 200; history.removeFirst(d); historyBase += d }
            }
        }
        let key = segment.map(\.lemma)
        if key == lastKey && !update.isFinal { return states }
        lastKey = key
        evaluate(force: update.isFinal)
        return states
    }

    public func markCovered(_ id: Int) {
        guard states.indices.contains(id) else { return }
        states[id].status = .covered
        states[id].coverage = 1
        consumeAll()
        recomputeStatuses()
    }

    public func focus(_ id: Int) {
        guard states.indices.contains(id) else { return }
        for i in states.indices where i >= id { states[i].status = .upcoming; states[i].coverage = 0 }
        consumeAll()
        recomputeStatuses()
    }

    public func reset() {
        history = []; segment = []; historyBase = 0; consumedUpTo = 0; lastKey = []
        semanticCache = [:]; semanticWordsAt = -100
        for i in states.indices { states[i].status = .upcoming; states[i].coverage = 0 }
        recomputeStatuses()
    }

    // MARK: Matching

    private func consumeAll() {
        consumedUpTo = historyBase + history.count + segment.count
        semanticCache = [:]
    }

    private func evaluate(force: Bool) {
        let total = historyBase + history.count + segment.count
        let start = max(consumedUpTo, total - Self.windowWords, historyBase)
        guard start < total else { return }
        var window: [HeardWord] = []
        var windowAbs: [Int] = []
        for abs in start..<total {
            let k = abs - historyBase
            let w = k < history.count ? history[k] : segment[k - history.count]
            if abs < ownedUntil && ownedLemmas.contains(w.lemma) { continue }
            window.append(w); windowAbs.append(abs)
        }
        guard window.count >= 3 else { return }

        // Semantic similarity is costlier: refresh on finals or every few new words. Absolute cosines from
        // short, noisy windows are unreliable, so the signal is *relative*: a point only gets semantic credit
        // when it clearly stands out from the other remaining points.
        if sentenceEmbedding != nil && (force || total - semanticWordsAt >= 4) {
            semanticWordsAt = total
            semanticCache = [:]
            let text = window.suffix(Self.semanticWords).map(\.raw).joined(separator: " ")
            if let v = sentenceEmbedding?.vector(for: text) {
                var cos: [(Int, Double)] = []
                for (i, p) in points.enumerated() where states[i].status != .covered {
                    if let pv = p.vector { cos.append((i, Self.cosine(v, pv))) }
                }
                cos.sort { $0.1 > $1.1 }
                if let top = cos.first {
                    let second = cos.count > 1 ? cos[1].1 : top.1 - 0.1
                    semanticCache[top.0] = top.1 >= 0.2 ? min(1, max(0, (top.1 - second) / 0.1)) : 0
                }
            }
        }

        let current = states.firstIndex { $0.status == .current }
        var best: (idx: Int, score: Double, lastHit: Int)?
        for (i, p) in points.enumerated() where states[i].status != .covered && !p.keywords.isEmpty {
            var credit = 0.0, hitScore = 0.0, exactHits = 0, distinctiveHits = 0, lastHit = -1
            // Best one-to-one assignment (greedy by strength): one heard word supports at most one keyword.
            var pairs: [(k: Int, w: Int, s: Double)] = []
            for (ki, kw) in p.keywords.enumerated() {
                for (wi, h) in window.enumerated() {
                    let sc = match(kw, h)
                    if sc > 0 { pairs.append((ki, wi, sc)) }
                }
            }
            pairs.sort { ($0.s, -$0.w) > ($1.s, -$1.w) }
            var usedK = Set<Int>(), usedW = Set<Int>()
            for pr in pairs where !usedK.contains(pr.k) && !usedW.contains(pr.w) {
                usedK.insert(pr.k); usedW.insert(pr.w)
                let kw = p.keywords[pr.k], c = pr.s
                credit += kw.weight * c; lastHit = max(lastHit, pr.w); hitScore += c >= 0.8 ? 1 : 0.5
                if c >= 0.8 { exactHits += 1; if kw.weight >= 0.9 && !Self.everydayWords.contains(kw.lemma) { distinctiveHits += 1 } }
            }
            // Three strong keywords are enough to cover even a long bullet.
            let kwScore = credit / max(min(p.totalWeight, 3.0), 0.0001)
            let sem = semanticCache[i] ?? 0
            let score = kwScore + Self.semanticBoost * sem
            let isCurrent = i == current
            let few = p.keywords.count <= 3
            var need = isCurrent ? Self.coverThreshold : Self.coverThreshold + Self.laterPointExtra
            if !isCurrent, let c = current, i > c + 2 { need += 0.05 }
            // Concrete evidence, not vibes: two distinct keywords (a close synonym counts half), or for short
            // points one keyword the semantics agree with.
            let needHits = isCurrent ? (few ? 1.0 : 2.0) : (few ? 1.5 : 2.5)
            var semOK = !few || sem >= 0.5 || hitScore >= 1.5 || (isCurrent && distinctiveHits >= 1 && sem >= 0.3) || sentenceEmbedding == nil
            // When the meaning doesn't single this point out, keyword evidence must be overwhelming
            // (chatter that happens to reuse two of a bullet's words must not check it off).
            if sentenceEmbedding != nil && sem < 0.3 && hitScore < 3 && kwScore < (isCurrent ? 0.6 : 0.75) { semOK = false }
            // Jumping ahead to a later point needs the meaning to agree too, unless keyword evidence is overwhelming.
            if !isCurrent && sentenceEmbedding != nil && sem < 0.4 && hitScore < 3 { semOK = false }
            // Current point singled out by meaning, anchored by at least one of its keywords.
            // The anchoring keyword must be distinctive: not shared with other bullets, not an everyday noun.
            let semanticCover = isCurrent && sem >= 0.8 && kwScore >= 0.3
                && (distinctiveHits >= 1 || (hitScore >= 1.5 && kwScore >= 0.45))
            if semanticCover && !(score >= need && hitScore >= needHits) {
                let margin = 0.05
                if best == nil || margin > best!.score { best = (i, margin, lastHit) }
                continue
            }
            states[i].coverage = max(states[i].coverage * 0.97, min(0.99, score / need * min(1, hitScore / needHits)))
            guard score >= need, hitScore >= needHits, semOK else { continue }
            let margin = score - need + (isCurrent ? 0.15 : 0)
            if best == nil || margin > best!.score { best = (i, margin, lastHit) }
        }
        if let b = best {
            states[b.idx].status = .covered
            states[b.idx].coverage = 1
            // Consume speech up to the last word that supported this point; its keywords said in the next
            // few words still belong to it.
            consumedUpTo = b.lastHit >= 0 ? windowAbs[b.lastHit] + 1 : total
            ownedUntil = total + 6
            ownedLemmas = Set(points[b.idx].keywords.map(\.lemma))
            semanticCache = [:]
            semanticWordsAt = total
            recomputeStatuses()
        }
    }

    private var neighborCache: [String: Double] = [:]

    private func match(_ kw: Keyword, _ h: HeardWord) -> Double {
        if kw.lemma == h.lemma { return 1 }
        if let syn = Self.synonyms[kw.lemma], syn.contains(h.lemma) { return 0.75 }
        // Recognizer typos only ("planing"/"planning"): spelling distance, not sound. Phonetic look-alikes
        // ("hour"/"hear", "delay"/"deal") are fine for following a script but too loose for paraphrase.
        let longer = max(kw.prepared.bytes.count, h.prepared.bytes.count)
        if min(kw.prepared.bytes.count, h.prepared.bytes.count) >= 4 {
            let d = SpokenForm.editDistance(kw.prepared.bytes, h.prepared.bytes, maxDist: 2)
            let r = 1 - Double(d) / Double(longer)
            if r >= 0.75 && kw.lemma.first == h.lemma.first { return r }
            // Clipped volatile word ("caffei" for "caffeine").
            if h.prepared.bytes.count >= 5, kw.lemma.hasPrefix(h.lemma), Double(h.lemma.count) >= 0.6 * Double(kw.lemma.count) { return 0.85 }
        }
        guard let we = wordEmbedding, h.lemma.count >= 3, !Self.stopWords.contains(h.lemma) else { return 0 }
        let key = kw.lemma + "|" + h.lemma
        if let c = neighborCache[key] { return c }
        let d = we.distance(between: kw.lemma, and: h.lemma)
        // Close neighbors ("cost"/"price") get partial credit only.
        let c = d < 0.85 ? 0.5 : 0
        if neighborCache.count > 20_000 { neighborCache.removeAll() }
        neighborCache[key] = c
        return c
    }

    static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in 0..<min(a.count, b.count) { dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i] }
        return dot / max(1e-9, (na.squareRoot() * nb.squareRoot()))
    }

    /// Map raw cosine similarity to 0...1. Calibrated on Apple's English sentence embedding, where
    /// paraphrases land around cos 0.05–0.15 and unrelated speech around −0.15–0.
    static func semanticScore(cosine: Double) -> Double {
        min(1, max(0, (cosine + 0.12) / 0.3))
    }

    // MARK: Text processing

    private nonisolated(unsafe) static var lemmaCache: [String: String] = [:]
    private static let lemmaLock = NSLock()

    static func lemma(_ word: String) -> String {
        lemmaLock.lock(); defer { lemmaLock.unlock() }
        if let l = lemmaCache[word] { return l }
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = word
        var out = word
        let (tag, _) = tagger.tag(at: word.startIndex, unit: .word, scheme: .lemma)
        if let t = tag?.rawValue.lowercased(), !t.isEmpty { out = t }
        // Context-free lemmatization sometimes leaves plurals ("weekends"); strip a regular plural.
        if out == word, word.count > 4, word.hasSuffix("s"), !word.hasSuffix("ss"), !word.hasSuffix("us"), !word.hasSuffix("is") {
            out = word.hasSuffix("ies") ? String(word.dropLast(3)) + "y" : String(word.dropLast())
        }
        if lemmaCache.count > 50_000 { lemmaCache.removeAll() }
        lemmaCache[word] = out
        return out
    }

    static func lemmatize(_ text: String) -> [(raw: String, lemma: String)] {
        SpokenForm.tokens(forText: text).map { ($0, lemma($0)) }
    }

    static func contentLemmas(_ text: String) -> [String] {
        lemmatize(text).map(\.lemma).filter { !stopWords.contains($0) && ($0.count >= 3 || $0.allSatisfy(\.isNumber)) }
    }

    static let stopWords: Set<String> = ScriptTracker.stopWords.union([
        "be", "have", "do", "go", "get", "our", "your", "their", "its", "his", "her", "them", "there", "then",
        "because", "while", "where", "why", "should", "shall", "may", "might", "must", "any", "each", "every",
        "more", "most", "other", "such", "only", "own", "same", "too", "again", "once", "both", "few", "off",
        "yeah", "right", "kind", "sort", "actually", "basically", "literally", "gonna", "let", "say", "said",
        "one", "thing", "things",
    ])

    /// Presenter vocabulary that word embeddings don't link well (keyword lemma -> spoken alternatives).
    static let synonyms: [String: Set<String>] = [
        "demo": ["show", "demonstrate", "walkthrough", "walk"], "demonstrate": ["show", "demo"],
        "price": ["cost", "pay", "charge", "dollar", "free"], "pricing": ["cost", "pay", "charge", "price", "free"],
        "cost": ["price", "pay", "charge", "dollar"], "free": ["nothing", "zero"], "raise": ["raising", "fundraise", "funding"],
        "team": ["we", "cofounder", "founder"], "problem": ["issue", "pain", "struggle"], "goal": ["aim", "target"],
        "customer": ["user", "client"], "user": ["customer", "people"], "revenue": ["sale", "income"],
        "adult": ["grownup", "grown"], "weekend": ["saturday", "sunday"], "screen": ["phone", "tablet", "tv"],
        "delay": ["postpone"], "consistent": ["same", "regular"], "fast": ["quick", "quickly"],
    ]

    /// Everyday nouns too common in casual speech to anchor a check-off on their own.
    static let everydayWords: Set<String> = [
        "hour", "day", "week", "weekend", "time", "year", "month", "minute", "night", "morning", "people", "life",
        "home", "school", "college", "class", "friend", "family", "money", "phone", "food", "game", "team",
    ]

    /// Common presenter words that alone say little about which point is being covered.
    static let genericWords: Set<String> = [
        "talk", "today", "show", "look", "make", "want", "need", "know", "think", "use", "way", "lot", "good",
        "great", "new", "people", "time", "work", "year", "point", "first", "next", "last", "really", "start",
        "problem", "idea", "part", "important", "see", "come", "take", "give", "help", "feature", "slide",
    ]

    private func recomputeStatuses() {
        let lastCovered = states.lastIndex(where: { $0.status == .covered }) ?? -1
        var currentSet = false
        for i in states.indices where states[i].status != .covered {
            if i < lastCovered { states[i].status = .skipped }
            else if !currentSet { states[i].status = .current; currentSet = true }
            else { states[i].status = .upcoming }
        }
    }
}
