import AVFoundation
import CoreAudio

enum AudioInputEvent: Sendable {
    /// A user-facing status ("Microphone changed — reconnecting…"); empty clears it.
    case status(String)
    /// Input is gone and couldn't be restarted (no device). The source keeps waiting for a device.
    case unavailable(String)
    /// A finite source (file) delivered its last buffer.
    case ended
}

/// Where audio comes from. Buffers arrive in the source's native format on one background thread at a time.
protocol AudioInput: AnyObject, Sendable {
    func start(buffers: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
               events: @escaping @Sendable (AudioInputEvent) -> Void) throws
    func stop()
}

// MARK: - Microphone

/// Default input device via a plain `AVAudioEngine` input tap.
///
/// - No voice processing (AEC/AGC): it switches the device into a ducking "voice chat" mode that can cut off
///   Zoom/Meet/Teams' own input. We just tap the raw input like any other recording app.
/// - A fresh engine per (re)start: after a device switch, AirPods (A2DP → HFP sample-rate change), USB
///   unplug or clamshell, the old engine's formats are stale. We rebuild on
///   `AVAudioEngineConfigurationChange`, on default-input-device changes, and when a device is plugged in
///   after "no microphone".
final class MicrophoneCapture: AudioInput, @unchecked Sendable {
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var buffers: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private var events: (@Sendable (AudioInputEvent) -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var configObserver: NSObjectProtocol?
    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?
    private var running = false
    private var restartPending = false
    private var waitingForDevice = false

    func start(buffers: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
               events: @escaping @Sendable (AudioInputEvent) -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        guard !running else { return }
        self.buffers = buffers
        self.events = events
        do {
            try startEngineLocked()
        } catch SpeechEngineError.noMicrophone {
            // Clamshell / no mic yet: stay "running" and wait for a device to appear.
            waitingForDevice = true
            events(.unavailable(SpeechEngineError.noMicrophone.errorDescription ?? ""))
        }
        running = true
        installObserversLocked()
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        running = false
        waitingForDevice = false
        teardownEngineLocked()
        let nc = NotificationCenter.default
        observers.forEach { nc.removeObserver($0) }
        observers = []
        if let block = defaultDeviceListener {
            var addr = Self.defaultInputAddress
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, block)
            defaultDeviceListener = nil
        }
        buffers = nil
        events = nil
    }

    // MARK: Engine

    static var hasInputDevice: Bool {
        var addr = defaultInputAddress
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let err = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return err == noErr && id != kAudioObjectUnknown
    }

    private static var defaultInputAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private func startEngineLocked() throws {
        // Touching `inputNode` with no input device can throw an ObjC exception on some systems; check first.
        guard Self.hasInputDevice else { throw SpeechEngineError.noMicrophone }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if input.isVoiceProcessingEnabled { try? input.setVoiceProcessingEnabled(false) }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw SpeechEngineError.noMicrophone }
        let sink = buffers
        // ~21 ms at 48 kHz: low latency to the recognizer and a ≥20 Hz level meter.
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in sink?(buffer) }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw SpeechEngineError.microphoneFailed(error.localizedDescription)
        }
        self.engine = engine
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in self?.scheduleRestart(reason: "Microphone changed — reconnecting…") }
    }

    private func teardownEngineLocked() {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
    }

    private func installObserversLocked() {
        let nc = NotificationCenter.default
        // A device appearing (USB mic plugged in, lid opened, AirPods connected) after "no microphone".
        observers.append(nc.addObserver(forName: AVCaptureDevice.wasConnectedNotification, object: nil, queue: .main) { [weak self] note in
            guard Self.isAudioDevice(note) else { return }
            self?.scheduleRestart(reason: nil)
        })
        observers.append(nc.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: .main) { [weak self] note in
            guard Self.isAudioDevice(note) else { return }
            self?.scheduleRestart(reason: "Microphone disconnected — switching…")
        })
        // The user picked another input in Sound settings / Control Center.
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.scheduleRestart(reason: "Input device changed — reconnecting…")
        }
        var addr = Self.defaultInputAddress
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, block) == noErr {
            defaultDeviceListener = block
        }
    }

    private static func isAudioDevice(_ note: Notification) -> Bool {
        (note.object as? AVCaptureDevice)?.hasMediaType(.audio) ?? true
    }

    /// Debounced: device switches fire several notifications in a burst and formats settle after ~100–300 ms.
    private func scheduleRestart(reason: String?) {
        lock.lock()
        guard running, !restartPending else { lock.unlock(); return }
        // A connect notification while healthy (e.g. a camera plugged in) needs no restart.
        if reason == nil && !waitingForDevice && engine?.isRunning == true { lock.unlock(); return }
        restartPending = true
        let events = self.events
        lock.unlock()
        if let reason { events?(.status(reason)) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.restart() }
    }

    private func restart() {
        lock.lock()
        restartPending = false
        guard running else { lock.unlock(); return }
        teardownEngineLocked()
        let events = self.events
        do {
            try startEngineLocked()
            let wasWaiting = waitingForDevice
            waitingForDevice = false
            lock.unlock()
            events?(.status(wasWaiting ? "Microphone connected." : ""))
            if wasWaiting {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { events?(.status("")) }
            }
        } catch {
            waitingForDevice = true
            lock.unlock()
            events?(.unavailable((error as? LocalizedError)?.errorDescription ?? error.localizedDescription))
        }
    }
}

// MARK: - File (verification / benchmarking)

/// Plays an audio file into the pipeline in ~21 ms chunks, paced in real time like a microphone
/// (or as fast as possible with `realtime: false`).
final class FileAudioInput: AudioInput, @unchecked Sendable {
    private let url: URL
    private let realtime: Bool
    private let chunkSeconds: Double
    private let lock = NSLock()
    private var cancelled = false

    init(url: URL, realtime: Bool = true, chunkSeconds: Double = 1024.0 / 48_000) {
        self.url = url
        self.realtime = realtime
        self.chunkSeconds = chunkSeconds
    }

    func start(buffers: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
               events: @escaping @Sendable (AudioInputEvent) -> Void) throws {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let chunk = AVAudioFrameCount(max(64, (format.sampleRate * chunkSeconds).rounded()))
        let realtime = self.realtime
        let thread = Thread { [weak self] in
            let start = DispatchTime.now().uptimeNanoseconds
            var framesSent: Double = 0
            while true {
                if self?.isCancelled ?? true { return }
                guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { break }
                do { try file.read(into: buf, frameCount: chunk) } catch { break }
                if buf.frameLength == 0 { break }
                if realtime {
                    // Deliver each chunk when its last sample would have been captured by a mic.
                    framesSent += Double(buf.frameLength)
                    let due = start + UInt64(framesSent / format.sampleRate * 1e9)
                    let now = DispatchTime.now().uptimeNanoseconds
                    if due > now { Thread.sleep(forTimeInterval: Double(due - now) / 1e9) }
                }
                buffers(buf)
            }
            events(.ended)
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    func stop() { lock.lock(); cancelled = true; lock.unlock() }
}
