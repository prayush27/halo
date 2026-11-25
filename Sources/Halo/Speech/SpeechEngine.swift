import Foundation
import Speech
import HaloCore

/// Live, on-device speech input. Implementations must never send audio off the device.
///
/// Contract:
/// - `start` requests mic + speech permission if needed, then begins streaming.
/// - `onTranscript` fires on the main actor for every partial and final result. Partial results for the
///   same segment are cumulative (each contains the whole segment so far); after a final, a new segment starts.
/// - `onLevel` fires ~20x/sec on the main actor with input loudness 0...1 (for silence detection / UI meter).
/// - `onError` fires on the main actor with a user-facing message: real errors, but also progress such as
///   "Downloading the on-device speech model… 40%" or "Microphone changed — reconnecting…".
///   An empty string means "the previous message no longer applies" (clear it).
/// - Must coexist with Zoom/Meet/Teams using the same mic (no voice-processing I/O that ducks other apps).
@MainActor
protocol SpeechEngine: AnyObject {
    var onTranscript: ((TranscriptUpdate) -> Void)? { get set }
    var onLevel: ((Float) -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    var isRunning: Bool { get }
    func start(localeIdentifier: String?) async throws
    func stop()
    /// Rare words from the script (names, jargon) used to bias recognition. Takes effect on the next `start`
    /// (and immediately where the engine supports it). Default: ignored.
    func setVocabulary(_ words: [String])
}

extension SpeechEngine {
    func setVocabulary(_ words: [String]) {}
}

/// Placeholder engine (used when no recognizer exists on this Mac).
@MainActor
final class SilentSpeechEngine: SpeechEngine {
    var onTranscript: ((TranscriptUpdate) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onError: ((String) -> Void)?
    private(set) var isRunning = false
    func start(localeIdentifier: String?) async throws { isRunning = true }
    func stop() { isRunning = false }
}

@MainActor
enum SpeechEngineFactory {
    /// Single place that chooses the engine implementation.
    /// SpeechAnalyzer (macOS 26+, on-device by design) when this Mac supports it, else the legacy
    /// SFSpeechRecognizer engine pinned to on-device recognition.
    static func make() -> SpeechEngine {
        if let forced = ProcessInfo.processInfo.environment["HALO_SPEECH_ENGINE"] {
            if forced == "legacy" { return LegacySpeechEngine() }
            if forced == "silent" { return SilentSpeechEngine() }
        }
        if ProcessInfo.processInfo.environment["HALO_SPEECH_MODULE"] == "dictation" {
            // Lower latency + honors vocabulary, but noticeably less accurate in testing.
            return AppleSpeechEngine(options: .init(preferDictation: true))
        }
        if SpeechTranscriber.isAvailable { return AppleSpeechEngine() }
        return LegacySpeechEngine()
    }
}

/// User-facing failures. Every message says what to do about it.
enum SpeechEngineError: LocalizedError {
    case microphoneDenied
    case speechRecognitionDenied
    case noMicrophone
    case microphoneFailed(String)
    case unsupportedLocale(String)
    case onDeviceUnavailable(String)
    case modelDownloadFailed(String)
    case recognizerFailed(String)

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            return "Halo can't hear you: microphone access is off. Open System Settings › Privacy & Security › Microphone, turn on Halo, then press Start again."
        case .speechRecognitionDenied:
            return "Voice follow needs Speech Recognition permission (it runs entirely on this Mac). Open System Settings › Privacy & Security › Speech Recognition and turn on Halo."
        case .noMicrophone:
            return "No microphone found. Connect a mic or headset (or open the lid if your Mac is in clamshell mode) — Halo will pick it up automatically."
        case .microphoneFailed(let detail):
            return "Couldn't start the microphone (\(detail)). Check System Settings › Sound › Input, or reconnect your mic."
        case .unsupportedLocale(let name):
            return "On-device speech recognition isn't available for \(name). Choose another language in Halo Settings."
        case .onDeviceUnavailable(let name):
            return "On-device recognition for \(name) isn't installed. Turn on Dictation in System Settings › Keyboard (and add \(name)), then try again. Halo never uses cloud speech."
        case .modelDownloadFailed(let detail):
            return "Couldn't download the on-device speech model (\(detail)). It's a one-time download — connect to the internet and press Start again."
        case .recognizerFailed(let detail):
            return "Speech recognition stopped unexpectedly (\(detail)). Press Start to try again."
        }
    }
}

/// Picks the best supported locale for a requested identifier (nil = system language).
enum SpeechLocale {
    /// The requested locale, with keyword extensions (`@calendar=…`, `-u-…`) stripped.
    static func requested(_ identifier: String?) -> Locale {
        let raw = identifier ?? Locale.current.identifier
        let base = raw.split(separator: "@").first.map(String.init) ?? raw
        return Locale(identifier: base)
    }

    /// Best match from `supported`: exact language+region, else same language preferring the common region
    /// (handles `en_001`, `en_IN` on a Mac whose recognizer only ships `en-US`, etc.).
    static func bestMatch(for wanted: Locale, in supported: [Locale]) -> Locale? {
        let lang = wanted.language.languageCode?.identifier
        let region = wanted.region?.identifier
        if let exact = supported.first(where: { $0.language.languageCode?.identifier == lang && $0.region?.identifier == region }) {
            return exact
        }
        let sameLanguage = supported.filter { $0.language.languageCode?.identifier == lang }
        let preferredRegions = ["US", "GB", "ES", "FR", "DE", "CN", "JP", "BR", "IN"]
        for r in preferredRegions {
            if let hit = sameLanguage.first(where: { $0.region?.identifier == r }) { return hit }
        }
        return sameLanguage.first
    }

    static func displayName(_ locale: Locale) -> String {
        Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }
}
