import AppKit

/// Picks the words in a script that a recognizer is likely to miss: names, acronyms, product names, jargon.
/// They're passed as contextual strings to bias recognition toward the script's own spelling.
enum SpeechVocabulary {
    @MainActor
    static func candidates(from script: String, limit: Int = 100) -> [String] {
        // Drop stage directions ("[pause]").
        let text = script.replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression)
        var out: [String] = []
        var seen = Set<String>()
        func add(_ s: String) {
            let key = s.lowercased()
            guard s.count >= 2, !seen.contains(key) else { return }
            seen.insert(key); out.append(s)
        }

        let spell = NSSpellChecker.shared
        for sentence in sentences(text) {
            let raw = sentence.split(whereSeparator: { $0.isWhitespace })
            let tokens = raw.map {
                $0.trimmingCharacters(in: CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "-'&+.")))
                  .trimmingCharacters(in: CharacterSet(charactersIn: ".'"))
            }
            var run: [String] = []
            func flushRun() {
                if run.count >= 2 { add(run.joined(separator: " ")) }   // "Jane Street", "New York Times"
                run.removeAll()
            }
            for (i, w) in tokens.enumerated() where !w.isEmpty {
                let letters = w.filter(\.isLetter)
                let isCapitalized = w.first?.isUppercase == true
                let isAcronym = letters.count >= 2 && letters.allSatisfy(\.isUppercase)
                let hasInnerCaps = w.dropFirst().contains(where: \.isUppercase) && w.contains(where: \.isLowercase) // iPhone, McKinsey
                let hasDigit = w.contains(where: \.isNumber) && !letters.isEmpty                              // GPT-4, M4
                let midSentenceName = isCapitalized && i > 0 && w != "I" && !w.hasPrefix("I'")
                if midSentenceName || (isCapitalized && i == 0 && isUnknown(w, spell)) { run.append(w) } else { flushRun() }
                if isAcronym || hasInnerCaps || hasDigit || midSentenceName {
                    add(w)
                } else if letters.count >= 4, isUnknown(w, spell) {
                    add(w)                                                                          // jargon / names
                }
                if let last = raw[i].last, ",;:!?)\"”".contains(last) { flushRun() }   // a name run ends at punctuation
                if out.count >= limit { return out }
            }
            flushRun()
        }
        return Array(out.prefix(limit))
    }

    private static func sentences(_ text: String) -> [String] {
        var result: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { s, _, _, _ in
            if let s { result.append(s) }
        }
        return result
    }

    @MainActor
    private static func isUnknown(_ word: String, _ spell: NSSpellChecker) -> Bool {
        let r = spell.checkSpelling(of: word, startingAt: 0, language: nil, wrap: false,
                                    inSpellDocumentWithTag: 0, wordCount: nil)
        return r.location != NSNotFound
    }
}
