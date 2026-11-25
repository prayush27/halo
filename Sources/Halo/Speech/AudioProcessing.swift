import AVFoundation
import Accelerate

/// RMS → 0...1 loudness, smoothed (fast attack, slower release) and throttled to ~20 Hz.
/// Not thread-safe; call from the single audio-delivery thread.
final class LevelMeter: @unchecked Sendable {
    /// dBFS mapped to 0 and 1. Room noise on a MacBook mic sits around -55…-50 dBFS, normal speech -35…-15.
    private let floorDB: Float = -50
    private let ceilingDB: Float = -10
    private var smoothed: Float = 0
    private var lastEmit: UInt64 = 0
    private let interval: UInt64 = 45_000_000 // ns → ≤ ~22 Hz

    /// Returns a value when it's time to publish one.
    func process(_ buffer: AVAudioPCMBuffer) -> Float? {
        guard let rms = Self.rms(buffer) else { return nil }
        let db = 20 * log10(max(rms, 1e-7))
        let target = min(1, max(0, (db - floorDB) / (ceilingDB - floorDB)))
        let k: Float = target > smoothed ? 0.6 : 0.15
        smoothed += k * (target - smoothed)
        let now = DispatchTime.now().uptimeNanoseconds
        guard now &- lastEmit >= interval else { return nil }
        lastEmit = now
        return smoothed
    }

    func reset() { smoothed = 0; lastEmit = 0 }

    /// RMS of channel 0 (float or int16 PCM).
    static func rms(_ buffer: AVAudioPCMBuffer) -> Float? {
        let n = vDSP_Length(buffer.frameLength)
        guard n > 0 else { return nil }
        if let ch = buffer.floatChannelData {
            var r: Float = 0
            vDSP_rmsqv(ch[0], buffer.stride, &r, n)
            return r
        }
        if let ch = buffer.int16ChannelData {
            var sum: Double = 0
            let p = ch[0]
            for i in 0..<Int(n) { let v = Double(p[i * buffer.stride]) / 32768; sum += v * v }
            return Float((sum / Double(n)).squareRoot())
        }
        return nil
    }
}

/// Converts arbitrary input buffers (48 kHz stereo USB mic, 16/24 kHz Bluetooth HFP, …) to the analyzer's
/// format. Rebuilds itself whenever the input format changes (device switch / AirPods connect), so the
/// analyzer never sees a format mismatch. Not thread-safe; call from the audio-delivery thread.
final class BufferConverter: @unchecked Sendable {
    let outputFormat: AVAudioFormat
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?

    init(outputFormat: AVAudioFormat) { self.outputFormat = outputFormat }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format == outputFormat { return buffer }
        if inputFormat != buffer.format || converter == nil {
            converter = AVAudioConverter(from: buffer.format, to: outputFormat)
            // Plain downmix: mic arrays/aggregate devices with >1 channel collapse to mono.
            converter?.downmix = true
            converter?.sampleRateConverterQuality = AVAudioQuality.high.rawValue
            inputFormat = buffer.format
        }
        guard let converter else { return nil }
        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if supplied { inputStatus.pointee = .noDataNow; return nil }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, error == nil, out.frameLength > 0 else { return nil }
        return out
    }
}
