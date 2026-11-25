import Foundation

public enum PromptMode: String, Codable, CaseIterable, Sendable {
    /// Full script, word-by-word voice follow.
    case script
    /// Bullet talking points that check off as you cover them in your own words.
    case points
}

public struct ScriptDocument: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var body: String
    public var mode: PromptMode
    public var updatedAt: Date

    public init(id: UUID = UUID(), title: String, body: String, mode: PromptMode = .script, updatedAt: Date = Date()) {
        self.id = id
        self.title = title
        self.body = body
        self.mode = mode
        self.updatedAt = updatedAt
    }

    /// Talking points: one per non-empty line, leading bullet markers ("-", "*", "•", "1.") stripped.
    public var points: [String] {
        body.components(separatedBy: .newlines)
            .map { line -> String in
                var s = line.trimmingCharacters(in: .whitespaces)
                for marker in ["- ", "* ", "• ", "– "] where s.hasPrefix(marker) { s.removeFirst(marker.count) }
                if let dot = s.firstIndex(of: "."), s[s.startIndex..<dot].allSatisfy(\.isNumber), !s[s.startIndex..<dot].isEmpty {
                    s = String(s[s.index(after: dot)...]).trimmingCharacters(in: .whitespaces)
                }
                return s
            }
            .filter { !$0.isEmpty }
    }

    public static let welcome = ScriptDocument(
        title: "Welcome to Halo",
        body: """
        Hi, I'm Halo. I sit right under your camera, so when you read me, it looks like you're looking at your audience.

        Start talking and I'll follow your voice, word by word. Stop, and I'll wait for you. Skip a sentence, and I'll catch up.

        [this line is a stage direction — Halo won't wait for you to say it]

        Nobody on your screen share can see me. Press the eye button any time to check.

        Write your own script in the editor, press Start, and you're live.
        """
    )
}

/// One chunk of speech-recognition output.
public struct TranscriptUpdate: Sendable, Equatable {
    /// The recognized text for the current utterance segment.
    public var text: String
    /// True when the recognizer has finalized this segment (it won't change again).
    public var isFinal: Bool
    /// Seconds since session start.
    public var time: TimeInterval

    public init(text: String, isFinal: Bool, time: TimeInterval) {
        self.text = text
        self.isFinal = isFinal
        self.time = time
    }
}
