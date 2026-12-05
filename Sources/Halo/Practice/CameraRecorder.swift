import AVFoundation
import Foundation

/// Records the built-in camera and the default microphone to a movie file while a practice run is live.
///
/// Runs its own `AVCaptureSession` beside the speech engine's `AVAudioEngine` tap (macOS lets several clients
/// read the microphone). There is no preview: the notch's tally dot is the only sign it's recording, plus the
/// system's own camera indicator. The movie is written as the camera sees you, unmirrored, the way others do.
final class CameraRecorder: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    enum Failure: LocalizedError {
        case noCamera, cannotRecord
        var errorDescription: String? {
            switch self {
            case .noCamera: "No camera found."
            case .cannotRecord: "The camera couldn't start recording."
            }
        }
    }

    /// Called on the main queue when the first frame is being written (the movie's time zero).
    var onStarted: (@MainActor @Sendable (Date) -> Void)?
    /// Called on the main queue when the file is closed. `ok` is false if nothing usable was written.
    var onFinished: (@MainActor @Sendable (_ url: URL, _ ok: Bool) -> Void)?

    private let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "halo.practice.camera", qos: .userInitiated)
    private var stopRequested = false

    /// The camera Halo records with: the built-in one if there is one (the camera above the notch, where the
    /// prompter is), otherwise the system default.
    static var camera: AVCaptureDevice? {
        let builtIn = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera], mediaType: .video,
                                                       position: .unspecified).devices
        return builtIn.first ?? AVCaptureDevice.default(for: .video)
    }

    /// Configures the session and starts writing to `url`, off the main thread. Throws only for a missing camera;
    /// later failures arrive through `onFinished(url, false)`.
    func start(to url: URL) throws {
        guard let camera = Self.camera else { throw Failure.noCamera }
        queue.async { [self] in
            session.beginConfiguration()
            session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
            if let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) {
                session.addInput(input)
            }
            if let mic = AVCaptureDevice.default(for: .audio),
               let input = try? AVCaptureDeviceInput(device: mic), session.canAddInput(input) {
                session.addInput(input)
            }
            guard session.canAddOutput(output) else {
                session.commitConfiguration()
                finish(url, ok: false)
                return
            }
            session.addOutput(output)
            if let video = output.connection(with: .video) {
                output.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.h264], for: video)
                // Recorded as others see you; playback never mirrors.
                if video.isVideoMirroringSupported {
                    video.automaticallyAdjustsVideoMirroring = false
                    video.isVideoMirrored = false
                }
            }
            session.commitConfiguration()
            session.startRunning()
            guard session.isRunning, output.connection(with: .video) != nil, !stopRequested else {
                session.stopRunning()
                finish(url, ok: false)
                return
            }
            output.startRecording(to: url, recordingDelegate: self)
        }
    }

    func stop() {
        queue.async { [self] in
            stopRequested = true
            if output.isRecording { output.stopRecording() } else if session.isRunning { session.stopRunning() }
        }
    }

    // MARK: AVCaptureFileOutputRecordingDelegate

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        let now = Date()
        let cb = onStarted
        DispatchQueue.main.async { MainActor.assumeIsolated { cb?(now) } }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        // An "error" can still mean the file finished fine (disk full after the last frame, for instance).
        var ok = error == nil
        if let e = error as NSError?, let done = e.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool { ok = done }
        ok = ok && FileManager.default.fileExists(atPath: outputFileURL.path)
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
            finish(outputFileURL, ok: ok)
        }
    }

    private func finish(_ url: URL, ok: Bool) {
        let cb = onFinished
        DispatchQueue.main.async { MainActor.assumeIsolated { cb?(url, ok) } }
    }
}
