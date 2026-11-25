import Foundation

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
/// NOTE: This is a deliberately naive placeholder. The real aligner (windowed fuzzy/phonetic matching,
/// rate-capped advance, ad-lib hold, skip re-acquire, backward re-sync) replaces the body of `ingest`.
public final class ScriptTracker {
    public let words: [ScriptWord]
    public private(set) var position: Int = 0
    public private(set) var confidence: Double = 0

    private var consumedInSegment = 0

    public init(script: String) {
        self.words = TextNormalizer.tokenize(script)
    }

    public var isFinished: Bool { position >= words.count }

    @discardableResult
    public func ingest(_ update: TranscriptUpdate) -> Int {
        let heard = TextNormalizer.words(update.text)
        let fresh = heard.dropFirst(min(consumedInSegment, heard.count))
        for w in fresh {
            // Look a few words ahead for a match.
            let end = min(words.count, position + 4)
            if let hit = (position..<end).first(where: { words[$0].normalized == w }) {
                position = hit + 1
                confidence = 1
            }
        }
        consumedInSegment = update.isFinal ? 0 : heard.count
        return position
    }

    public func moveTo(_ index: Int) {
        position = max(0, min(words.count, index))
        consumedInSegment = 0
    }

    public func reset() { moveTo(0) }
}
