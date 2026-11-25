import Foundation
import HaloCore

/// Live, on-device speech input. Implementations must never send audio off the device.
///
/// Contract:
/// - `start` requests mic + speech permission if needed, then begins streaming.
/// - `onTranscript` fires on the main actor for every partial and final result. Partial results for the
///   same segment are cumulative (each contains the whole segment so far); after a final, a new segment starts.
/// - `onLevel` fires ~20x/sec on the main actor with input loudness 0...1 (for silence detection / UI meter).
/// - Must coexist with Zoom/Meet/Teams using the same mic (no voice-processing I/O that ducks other apps).
@MainActor
protocol SpeechEngine: AnyObject {
    var onTranscript: ((TranscriptUpdate) -> Void)? { get set }
    var onLevel: ((Float) -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    var isRunning: Bool { get }
    func start(localeIdentifier: String?) async throws
    func stop()
}

/// Placeholder engine used until the real one is wired in.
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
    static func make() -> SpeechEngine { SilentSpeechEngine() }
}
