import Foundation

/// Canonical "spoken form" of text, shared by the script side and the recognizer side so the two meet in
/// the middle: "20%" / "twenty percent", "don't" / "do not", "Dr." / "doctor", "$5" / "five dollars",
/// "2026" / "twenty twenty six", "1st" / "first" all canonicalize to the same token sequence.
///
/// Public so the app (and debugging tools) can show exactly what the matcher compares.
public enum SpokenForm {

    /// Canonical tokens for one raw whitespace-delimited token (may expand to several, or to none).
    public static func tokens(forRaw raw: String) -> [String] {
        var s = raw.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        s = s.replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2018}", with: "'")
        // Trim surrounding punctuation, but keep symbols that are spoken.
        let keep: Set<Character> = ["$", "%", "&", "+", "#", "@", "€", "£"]
        while let f = s.first, !(f.isLetter || f.isNumber || keep.contains(f)) { s.removeFirst() }
        while let l = s.last, !(l.isLetter || l.isNumber || keep.contains(l)) { s.removeLast() }
        if s.isEmpty { return [] }

        // Standalone symbols.
        switch s {
        case "&": return ["and"]
        case "+": return ["plus"]
        case "@": return ["at"]
        case "%": return ["percent"]
        case "#": return []
        default: break
        }

        // Currency / percent wrapped numbers.
        var prefixWords: [String] = []
        var suffixWords: [String] = []
        if let f = s.first, f == "$" || f == "€" || f == "£" {
            suffixWords.append(f == "$" ? "dollars" : f == "€" ? "euros" : "pounds")
            s.removeFirst()
        }
        if s.hasSuffix("%") { s.removeLast(); suffixWords.insert("percent", at: 0) }
        if s.hasPrefix("#") { s.removeFirst(); prefixWords.append("number") }
        if s.isEmpty { return prefixWords + suffixWords }

        if let num = numberWords(s) { return prefixWords + num + suffixWords }

        // Inner "&" / "+" ("R&D" -> "r and d", "C++" stays "c").
        if s.contains("&") {
            return Array(s.split(separator: "&").flatMap { tokens(forRaw: String($0)) + ["and"] }.dropLast())
        }

        // Contractions.
        if s.contains("'") {
            if let c = contractions[s] { return c }
            for (suf, rep) in contractionSuffixes where s.hasSuffix(suf) && s.count > suf.count {
                let stem = clean(String(s.dropLast(suf.count)))
                // Possessive / generic 's stays one word ("john's" == "johns"), so either recognizer spelling matches.
                return suf == "'s" ? [stem + "s"] : [stem] + rep
            }
        }

        let c = clean(s)
        if c.isEmpty { return prefixWords + suffixWords }
        if let a = abbreviations[c] { return prefixWords + a + suffixWords }
        // Letter/digit mixes: "covid19" -> "covid nineteen", "5g" -> "five g", "mp3" stays split.
        if c.contains(where: \.isNumber), c.contains(where: \.isLetter) {
            var parts: [String] = []
            var cur = ""
            var curIsNum = c.first!.isNumber
            for ch in c {
                if ch.isNumber != curIsNum { parts.append(cur); cur = ""; curIsNum = ch.isNumber }
                cur.append(ch)
            }
            parts.append(cur)
            // Keep ordinals ("21st") that numberWords didn't take.
            // Magnitude suffixes: "500k" -> "five hundred thousand", "2m" -> "two million".
            if parts.count == 2, parts[0].first!.isNumber, let mag = ["k": "thousand", "m": "million", "bn": "billion", "b": "billion"][parts[1]],
               let num = numberWords(parts[0]) {
                return prefixWords + num + [mag] + suffixWords
            }
            return prefixWords + parts.flatMap { p in p.first!.isNumber ? (numberWords(p) ?? [p]) : [p] } + suffixWords
        }
        return prefixWords + [c] + suffixWords
    }

    /// Canonical tokens for free text (recognizer output or a script line). Drops filler sounds.
    public static func tokens(forText text: String) -> [String] {
        var out: [String] = []
        for raw in text.split(whereSeparator: isSplitter) {
            for t in tokens(forRaw: String(raw)) where !fillers.contains(t) { out.append(t) }
        }
        return out
    }

    static func isSplitter(_ c: Character) -> Bool {
        c.isWhitespace || c == "-" || c == "\u{2014}" || c == "\u{2013}" || c == "/" || c == "…"
    }

    /// Letters and digits only.
    static func clean(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    /// Recognizer filler sounds that are never script words.
    public static let fillers: Set<String> = ["uh", "um", "umm", "uhm", "er", "erm", "ah", "hmm", "mm", "mhm", "uhh"]

    static let contractions: [String: [String]] = [
        "can't": ["can", "not"], "won't": ["will", "not"], "shan't": ["shall", "not"], "ain't": ["is", "not"],
        "let's": ["let", "us"], "it's": ["it", "is"], "that's": ["that", "is"], "what's": ["what", "is"],
        "there's": ["there", "is"], "here's": ["here", "is"], "he's": ["he", "is"], "she's": ["she", "is"],
        "who's": ["who", "is"], "where's": ["where", "is"], "how's": ["how", "is"], "y'all": ["you", "all"],
        "o'clock": ["oclock"], "i'm": ["i", "am"],
    ]
    static let contractionSuffixes: [(String, [String])] = [
        ("n't", ["not"]), ("'re", ["are"]), ("'ve", ["have"]), ("'ll", ["will"]), ("'d", ["would"]), ("'m", ["am"]), ("'s", ["s"]),
    ]
    static let abbreviations: [String: [String]] = [
        "dr": ["doctor"], "mr": ["mister"], "mrs": ["missus"], "ms": ["miss"], "vs": ["versus"],
        "etc": ["etcetera"], "approx": ["approximately"], "ok": ["okay"], "cannot": ["can", "not"],
        "gonna": ["going", "to"], "wanna": ["want", "to"], "gotta": ["got", "to"], "prof": ["professor"],
        "jr": ["junior"], "sr": ["senior"], "dept": ["department"], "govt": ["government"], "km": ["kilometers"],
        "kg": ["kilograms"], "hrs": ["hours"], "mins": ["minutes"], "min": ["minutes"], "pct": ["percent"],
        "alright": ["all", "right"], "percents": ["percent"],
    ]

    // MARK: Numbers

    static let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                       "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
    static let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]

    /// "25" -> ["twenty","five"], "3.5" -> ["three","point","five"], "1,000" -> ["one","thousand"],
    /// "2026" -> ["twenty","twenty","six"], "21st" -> ["twenty","first"], "1990s" -> ["nineteen","nineties"].
    static func numberWords(_ s: String) -> [String]? {
        // ASCII digits only: Character.isNumber is also true for "²", "½" and Arabic-Indic digits.
        let isDigit: (Character) -> Bool = { $0.isASCII && $0.isWholeNumber }
        guard let f = s.first, isDigit(f) else { return nil }
        var body = s
        var ordinal = false
        var plural = false
        for suf in ["st", "nd", "rd", "th"] where body.hasSuffix(suf) {
            body.removeLast(2); ordinal = true; break
        }
        if !ordinal, body.hasSuffix("s") { body.removeLast(); plural = true }
        guard !body.isEmpty, body.allSatisfy({ isDigit($0) || $0 == "," || $0 == "." }) else { return nil }
        let parts = body.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }
        let intDigits = parts[0].filter(isDigit)
        guard !intDigits.isEmpty, intDigits.count <= 15, let n = Int(intDigits) else { return nil }
        var words: [String]
        let isYearLike = parts.count == 1 && !parts[0].contains(",") && intDigits.count == 4 && n >= 1100 && n <= 2099
            && !(n >= 2000 && n <= 2009) && !ordinal
        if isYearLike {
            let hi = n / 100, lo = n % 100
            words = cardinal(hi) + (lo == 0 ? ["hundred"] : lo < 10 ? ["oh"] + cardinal(lo) : cardinal(lo))
        } else {
            words = cardinal(n)
        }
        if parts.count == 2 {
            let frac = parts[1].filter(isDigit)
            if !frac.isEmpty { words += ["point"] + frac.compactMap { $0.wholeNumberValue.map { ones[$0] } } }
        }
        if ordinal, let last = words.popLast() { words.append(ordinalize(last)) }
        if plural, let last = words.popLast() {
            words.append(last.hasSuffix("y") ? String(last.dropLast()) + "ies" : last + "s")
        }
        return words
    }

    static func cardinal(_ n: Int) -> [String] {
        if n < 20 { return [ones[n]] }
        if n < 100 { return [tens[n / 10]] + (n % 10 == 0 ? [] : [ones[n % 10]]) }
        if n < 1000 { return [ones[n / 100], "hundred"] + (n % 100 == 0 ? [] : cardinal(n % 100)) }
        for (scale, name) in [(1_000_000_000_000, "trillion"), (1_000_000_000, "billion"), (1_000_000, "million"), (1000, "thousand")] where n >= scale {
            return cardinal(n / scale) + [name] + (n % scale == 0 ? [] : cardinal(n % scale))
        }
        return [String(n)]
    }

    static func ordinalize(_ w: String) -> String {
        switch w {
        case "one": return "first"
        case "two": return "second"
        case "three": return "third"
        case "five": return "fifth"
        case "eight": return "eighth"
        case "nine": return "ninth"
        case "twelve": return "twelfth"
        default:
            if w.hasSuffix("y") { return String(w.dropLast()) + "ieth" }
            return w + "th"
        }
    }

    // MARK: Phonetics

    /// A compact Metaphone-style phonetic key (consonant skeleton). Homophones and common recognizer
    /// confusions share keys: "their"/"there", "to"/"two", "write"/"right", "night"/"knight", "phone"/"fone".
    public static func phoneticKey(_ word: String) -> String {
        let w = Array(word.lowercased().unicodeScalars.filter { $0.value >= 97 && $0.value <= 122 }.map { Character($0) })
        if w.isEmpty { return word }
        var i = 0
        var out: [Character] = []
        func at(_ k: Int) -> Character? { k >= 0 && k < w.count ? w[k] : nil }
        func isVowel(_ c: Character?) -> Bool { c.map { "aeiou".contains($0) } ?? false }
        // Silent initial letters.
        if w.count > 1 {
            let two = String(w[0...1])
            if ["kn", "gn", "pn", "wr", "ps"].contains(two) { i = 1 }
            if w[0] == "x" { out.append("S"); i = 1 }
            if two == "wh" { out.append("W"); i = 2 }
        }
        if i == 0, isVowel(w[0]) { out.append("A"); i = 1 }
        while i < w.count {
            let c = w[i]
            let n = at(i + 1)
            let p = at(i - 1)
            if c == p && c != "c" { i += 1; continue }
            switch c {
            case "a", "e", "i", "o", "u": break
            case "b": if !(p == "m" && i == w.count - 1) { out.append("B") }
            case "c":
                if n == "i" && at(i + 2) == "a" { out.append("X") }
                else if n == "h" { out.append(p == "s" ? "K" : "X"); i += 1 }
                else if n == "i" || n == "e" || n == "y" { if p != "s" { out.append("S") } }
                else { out.append("K"); if n == "k" { i += 1 } }
            case "d":
                if n == "g", let m = at(i + 2), "eiy".contains(m) { out.append("J"); i += 2 }
                else { out.append("T") }
            case "g":
                if n == "h" && !(i + 2 >= w.count || isVowel(at(i + 2))) { i += 1 }
                else if n == "h" && i + 2 >= w.count { i += 1 }              // "night", "though"
                else if n == "n" && (i + 2 == w.count || (at(i + 2) == "e" && at(i + 3) == "d" && i + 4 == w.count)) { }
                else if let m = n, "eiy".contains(m), p != "g" { out.append("J") }
                else { out.append("K") }
            case "h":
                if isVowel(n) && !(p.map { "csptg".contains($0) } ?? false) { out.append("H") }
            case "k": if p != "c" { out.append("K") }
            case "p": if n == "h" { out.append("F"); i += 1 } else { out.append("P") }
            case "q": out.append("K")
            case "s":
                if n == "h" { out.append("X"); i += 1 }
                else if n == "i", let m = at(i + 2), m == "o" || m == "a" { out.append("X") }
                else { out.append("S") }
            case "t":
                if n == "i", let m = at(i + 2), m == "o" || m == "a" { out.append("X") }
                else if n == "h" { out.append("0"); i += 1 }
                else if !(n == "c" && at(i + 2) == "h") { out.append("T") }
            case "v": out.append("F")
            case "w", "y": if isVowel(n) { out.append(c == "w" ? "W" : "Y") }
            case "x": out.append("K"); out.append("S")
            case "z": out.append("S")
            default: out.append(Character(c.uppercased()))
            }
            i += 1
        }
        // Collapse duplicates produced by the rules.
        var collapsed: [Character] = []
        for ch in out where collapsed.last != ch { collapsed.append(ch) }
        return String(collapsed)
    }

    // MARK: Similarity

    /// Levenshtein distance on byte arrays with an early cut-off (returns > maxDist when exceeded).
    static func editDistance(_ a: [UInt8], _ b: [UInt8], maxDist: Int) -> Int {
        let n = a.count, m = b.count
        if abs(n - m) > maxDist { return maxDist + 1 }
        if n == 0 { return m }
        if m == 0 { return n }
        var prev = Array(0...m)
        var cur = [Int](repeating: 0, count: m + 1)
        for i in 1...n {
            cur[0] = i
            var rowMin = cur[0]
            let ai = a[i - 1]
            for j in 1...m {
                let cost = ai == b[j - 1] ? 0 : 1
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
                rowMin = min(rowMin, cur[j])
            }
            if rowMin > maxDist { return maxDist + 1 }
            swap(&prev, &cur)
        }
        return prev[m]
    }

    /// Word similarity 0...1 combining exact, edit distance, phonetic key, and truncated-prefix evidence
    /// (volatile partial results often show a word cut short). `heard` is the recognizer token.
    public static func similarity(heard: String, script: String) -> Double {
        similarity(Prepared(heard), Prepared(script))
    }

    /// A word with precomputed matching features.
    struct Prepared {
        let text: String
        let bytes: [UInt8]
        let phon: String
        init(_ t: String) { text = t; bytes = Array(t.utf8); phon = phoneticKey(t) }
    }

    static func similarity(_ h: Prepared, _ s: Prepared) -> Double {
        if h.text == s.text { return 1 }
        let lh = h.bytes.count, ls = s.bytes.count
        let shorter = min(lh, ls), longer = max(lh, ls)
        var best = 0.0
        // Phonetic: homophones ("their"/"there", "two"/"to"). Short keys are weak evidence.
        if !h.phon.isEmpty && h.phon == s.phon {
            best = h.phon.count >= 2 ? 0.85 : 0.7
        }
        if shorter == 2, longer == 3, s.text.hasPrefix(h.text) || h.text.hasPrefix(s.text) { best = max(best, 0.6) } // "an"/"and"
        if shorter >= 3 {
            let maxD = longer <= 5 ? 1 : longer <= 8 ? 2 : 3
            let d = editDistance(h.bytes, s.bytes, maxDist: maxD)
            if d <= maxD {
                let r = 1 - Double(d) / Double(longer)
                best = max(best, r)
            }
            // Truncated volatile word: "intern" for "international".
            if lh >= 4, lh < ls, s.text.hasPrefix(h.text) { best = max(best, 0.6 + 0.3 * Double(lh) / Double(ls)) }
        }
        return best >= 0.55 ? best : 0
    }
}
