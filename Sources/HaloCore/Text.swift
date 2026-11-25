import Foundation

/// One spoken-word unit of a script, with its location in the original text.
public struct ScriptWord: Equatable, Sendable {
    /// Text as written (e.g. "Hello,").
    public let display: String
    /// Normalized form used for matching (lowercased, no punctuation/diacritics, e.g. "hello").
    public let normalized: String
    /// UTF-16 range in the source string (for NSAttributedString highlighting).
    public let range: NSRange
    /// Index of the paragraph / line block this word belongs to.
    public let paragraph: Int
    /// Index of the sentence this word belongs to (global across the script).
    public let sentence: Int
    /// True if this word ends a sentence (., !, ?, or end of paragraph).
    public let endsSentence: Bool

    public init(display: String, normalized: String, range: NSRange, paragraph: Int, sentence: Int, endsSentence: Bool) {
        self.display = display
        self.normalized = normalized
        self.range = range
        self.paragraph = paragraph
        self.sentence = sentence
        self.endsSentence = endsSentence
    }
}

public enum TextNormalizer {
    /// Lowercase, strip diacritics and punctuation. Keeps letters, digits and apostrophes inside words dropped.
    public static func normalize(_ word: String) -> String {
        let folded = word.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let scalars = folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        return String(String.UnicodeScalarView(scalars))
    }

    /// Split arbitrary transcript text into normalized words (drops empties).
    public static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "—" || $0 == "/" })
            .map { normalize(String($0)) }
            .filter { !$0.isEmpty }
    }

    /// Tokenize a script into ScriptWords with source ranges. Lines starting with `[` and ending with `]`
    /// are treated as stage directions (e.g. "[pause]", "[slide 3]") and are not spoken words.
    public static func tokenize(_ text: String) -> [ScriptWord] {
        var result: [ScriptWord] = []
        let ns = text as NSString
        var paragraph = 0
        var sentence = 0
        var lastWasBlankLine = false
        var lineStart = 0
        while lineStart < ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: lineStart, length: 0))
            let line = ns.substring(with: lineRange)
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            defer { lineStart = NSMaxRange(lineRange) }
            if trimmed.isEmpty {
                if !lastWasBlankLine, !result.isEmpty {
                    paragraph += 1
                    if let last = result.popLast() {
                        result.append(ScriptWord(display: last.display, normalized: last.normalized, range: last.range,
                                                 paragraph: last.paragraph, sentence: last.sentence, endsSentence: true))
                        if !last.endsSentence { sentence += 1 }
                    }
                }
                lastWasBlankLine = true
                continue
            }
            lastWasBlankLine = false
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") { continue }

            // Scan words in the line.
            let lineNS = line as NSString
            var i = 0
            while i < lineNS.length {
                while i < lineNS.length, isSpace(lineNS.character(at: i)) { i += 1 }
                let start = i
                while i < lineNS.length, !isSpace(lineNS.character(at: i)) { i += 1 }
                guard i > start else { continue }
                let raw = lineNS.substring(with: NSRange(location: start, length: i - start))
                let norm = normalize(raw)
                guard !norm.isEmpty else { continue }
                let ends = raw.last.map { ".!?…".contains($0) } ?? false
                result.append(ScriptWord(display: raw, normalized: norm,
                                         range: NSRange(location: lineRange.location + start, length: i - start),
                                         paragraph: paragraph, sentence: sentence, endsSentence: ends))
                if ends { sentence += 1 }
            }
        }
        return result
    }

    private static func isSpace(_ c: unichar) -> Bool {
        c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0xA0
    }
}
