import AppKit
import AVFoundation
import Speech

/// Microphone + speech-recognition authorization.
enum SpeechPermissions {
    /// Requests mic access if undetermined. Throws a friendly error if denied/restricted.
    static func ensureMicrophone() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return
        case .notDetermined:
            if await AVCaptureDevice.requestAccess(for: .audio) { return }
            throw SpeechEngineError.microphoneDenied
        default:
            throw SpeechEngineError.microphoneDenied
        }
    }

    /// Requests speech-recognition authorization if undetermined. Throws if denied/restricted.
    static func ensureSpeechRecognition() async throws {
        switch await currentOrRequestedSpeechStatus() {
        case .authorized: return
        default: throw SpeechEngineError.speechRecognitionDenied
        }
    }

    static func currentOrRequestedSpeechStatus() async -> SFSpeechRecognizerAuthorizationStatus {
        let status = SFSpeechRecognizer.authorizationStatus()
        guard status == .notDetermined else { return status }
        return await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
    }

    /// Opens the matching System Settings privacy pane (for an "Open Settings" button next to the error).
    @MainActor
    static func openSettings(for error: SpeechEngineError) {
        let pane: String
        switch error {
        case .microphoneDenied: pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .speechRecognitionDenied: pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"
        case .onDeviceUnavailable: pane = "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
        case .noMicrophone, .microphoneFailed: pane = "x-apple.systempreferences:com.apple.Sound-Settings.extension?input"
        default: return
        }
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }
}
