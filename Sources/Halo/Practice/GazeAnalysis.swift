import AVFoundation
import Foundation
import Vision

/// Finds the stretches of a practice movie where you looked away from the camera, on this Mac, after the run.
///
/// Reads the movie at about five frames a second (downscaled), asks Vision for the face's yaw and pitch, and keeps
/// stretches of a second or more where the face turned well away or left the frame. If a face is rarely found at
/// all (a dark room, a covered camera), it reports nothing rather than guessing.
enum GazeAnalysis {
    /// Samples per second of movie.
    static let rate: Double = 5
    /// Head turned more than this (radians, ≈ 24°) reads as looking away.
    static let yawLimit: Float = 0.42
    static let pitchLimit: Float = 0.42
    /// Shorter glances don't count.
    static let minimumSpan: Double = 1.2

    static func analyze(_ url: URL) async -> [PracticeTake.Span] {
        await Task.detached(priority: .utility) { await run(url) }.value
    }

    private static func run(_ url: URL) async -> [PracticeTake.Span] {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let reader = try? AVAssetReader(asset: asset) else { return [] }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 360,
        ])
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { return [] }
        reader.add(out)
        guard reader.startReading() else { return [] }

        var samples: [(t: Double, away: Bool?)] = []   // away == nil: no face
        var next = 0.0
        while let buf = out.copyNextSampleBuffer() {
            let t = CMSampleBufferGetPresentationTimeStamp(buf).seconds
            guard t.isFinite, t >= next, let px = CMSampleBufferGetImageBuffer(buf) else { continue }
            next = t + 1 / rate
            let req = VNDetectFaceRectanglesRequest()
            req.revision = VNDetectFaceRectanglesRequestRevision3
            try? VNImageRequestHandler(cvPixelBuffer: px, options: [:]).perform([req])
            // The largest face is the speaker.
            guard let face = (req.results ?? []).max(by: { $0.boundingBox.width < $1.boundingBox.width }) else {
                samples.append((t, nil)); continue
            }
            let yaw = abs(face.yaw?.floatValue ?? 0), pitch = abs(face.pitch?.floatValue ?? 0)
            samples.append((t, yaw > yawLimit || pitch > pitchLimit))
        }
        if ProcessInfo.processInfo.environment["HALO_GAZE_DEBUG"] != nil { print("gaze samples", samples.map { $0.away.map { $0 ? "A" : "." } ?? "-" }.joined()) }
        return spans(samples)
    }

    /// Turns per-frame verdicts into spans. A frame with no face found is neither here nor there: the detector
    /// loses faces in dim light, so a lost face never starts a span (it can sit inside one).
    static func spans(_ samples: [(t: Double, away: Bool?)]) -> [PracticeTake.Span] {
        guard samples.count >= 10 else { return [] }
        let found = samples.filter { $0.away != nil }.count
        guard Double(found) / Double(samples.count) >= 0.6 else { return [] }
        let step = 1 / rate
        var out: [PracticeTake.Span] = []
        var start: Double?
        var last = 0.0
        func close() {
            if let a = start, last + step - a >= minimumSpan { out.append(.init(start: a, end: last + step)) }
            start = nil
        }
        for s in samples {
            switch s.away {
            case true?:
                // A face found looking ahead for under half a second doesn't split a glance in two.
                if start == nil { start = s.t }
                last = s.t
            case false?:
                if start != nil, s.t - last > 0.45 { close() }
            case nil:
                // Too long without a face: whatever this was, stop counting it.
                if start != nil, s.t - last > 2 { close() }
            }
        }
        close()
        // Away for most of the run means the camera sits off to one side (or isn't seeing you), not that you
        // kept looking away: say nothing.
        let span = (samples.last!.t - samples.first!.t) + step
        guard out.reduce(0, { $0 + $1.end - $1.start }) < span * 0.5 else { return [] }
        return out
    }

    /// One plain sentence, or nil: "You looked away twice, near “pricing”."
    static func sentence(_ spans: [PracticeTake.Span], timeline: PracticeTimeline) -> String? {
        guard !spans.isEmpty else { return nil }
        let count = spans.count == 1 ? "once" : spans.count == 2 ? "twice" : "\(spans.count) times"
        // Name the longest one, by its most telling word (the longest word said during it).
        let longest = spans.max { ($0.end - $0.start) < ($1.end - $1.start) }!
        let from = timeline.currentWord(at: longest.start) ?? 0
        if let to = timeline.currentWord(at: longest.end), to >= from {
            let strip = CharacterSet.punctuationCharacters.union(.symbols)
            let w = timeline.words[from...to].map { $0.display.trimmingCharacters(in: strip) }
                .max { $0.count < $1.count } ?? ""
            if !w.isEmpty {
                return spans.count == 1 ? "You looked away once, near \u{201C}\(w)\u{201D}."
                                        : "You looked away \(count), longest near \u{201C}\(w)\u{201D}."
            }
        }
        return "You looked away \(count)."
    }
}
