import AVFoundation
import AppKit
import CoreImage
import HaloCore

/// `--snapshot-practice=DIR`: renders the practice playback window without a camera. Writes a short sample movie
/// (a soft, out-of-focus figure in a dim room, made with AVAssetWriter), invents a run of the best man toast over
/// it (word timings, ums, two long pauses, two glances away), opens the real window at a few moments and saves
/// PNGs. Also runs the looked-away analysis on the sample movie, which has no face in it, so it must find nothing.
/// Nothing is saved to the user's library; the app quits when done.
@MainActor
enum PracticeSnapshots {
    static func runIfRequested() {
        guard let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot-practice=") }) else { return }
        let dir = URL(fileURLWithPath: String(arg.dropFirst("--snapshot-practice=".count)), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task { @MainActor in await run(dir) }
    }

    private static func run(_ dir: URL) async {
        PracticeLibrary.shared.ephemeral = true
        PracticePlaybackWindow.snapshot = true
        try? await Task.sleep(for: .milliseconds(400))
        for w in NSApp.windows where w.isVisible { w.orderOut(nil) }

        let movie = dir.appendingPathComponent("practice-sample.mov")
        let take = sampleTake(movie: movie)
        let duration = take.duration - take.videoOffset
        let frame = sampleFrame()
        do { try await writeMovie(frame, to: movie, seconds: duration) } catch {
            print("practice snapshot: couldn't write the sample movie: \(error)")
            NSApp.terminate(nil); return
        }
        let spans = await GazeAnalysis.analyze(movie)
        print("practice snapshot: looked-away analysis of the sample movie (a drawn figure facing the camera) found \(spans.count) spans (expected 0)")

        PracticeLibrary.shared.add(take)
        let only = CommandLine.arguments.first { $0.hasPrefix("--snapshot-only=") }.map { String($0.dropFirst(16)) }
        let states: [(String, Double, Bool)] = [("practice-playing", 41.5, true), ("practice-start", 0, false),
                                                ("practice-end", duration, false)]
        for (name, t, playing) in states where only.map({ name.contains($0) }) ?? true {
            PracticePlaybackWindow.show(take)
            guard let w = PracticePlaybackWindow.current, let player = PracticePlaybackWindow.player else { continue }
            player.still = frame
            player.seek(t)
            if playing { player.pretendPlaying() }
            try? await Task.sleep(for: .milliseconds(1100))
            capture(w, to: dir.appendingPathComponent("\(name).png"))
            w.close()
        }
        print("practice snapshots written to \(dir.path)")
        NSApp.terminate(nil)
    }

    private static func capture(_ w: NSWindow, to url: URL) {
        guard let view = w.contentView?.superview ?? w.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    // MARK: Sample run

    /// A believable run of the toast: about 150 wpm, a beat at each sentence end, two long pauses (one at the
    /// [pause] cue), a few ums, two glances away.
    static func sampleTake(movie: URL) -> PracticeTake {
        let text = SampleScripts.toast
        let words = TextNormalizer.tokenize(text)
        var positions: [PracticeTake.Sample] = [.init(t: 0, w: 0)]
        var heard: [PracticeTake.HeardWord] = []
        var t = 1.2
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func jitter() -> Double {   // deterministic, so renders compare run to run
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return 0.8 + 0.4 * Double(seed >> 11) / Double(1 << 53)
        }
        for (i, w) in words.enumerated() {
            if i > 0, words[i - 1].paragraph != w.paragraph {
                t += [3, 4].contains(w.paragraph) ? 2.7 : 0.6
            }
            if [9, 41, 77, 118].contains(i) { heard.append(.init(t: t, word: "um")); t += 0.45 }
            if i == 63 { heard.append(.init(t: t, word: "like")); t += 0.3 }
            heard.append(.init(t: t, word: w.normalized))
            t += 60 / 158 * jitter()
            if w.endsSentence { t += 0.35 }
            positions.append(.init(t: t, w: i + 1))
        }
        let total = t + 1.5
        let samples = heard.enumerated().map { (t: $0.element.t, n: $0.offset + 1) }
        var report = RehearsalRecorder.makeReport(title: "Best man toast", mode: .script, duration: total,
                                                  heard: heard.map(\.word), samples: samples, scriptWords: words,
                                                  position: words.count, points: [])
        report.take = 2
        report.date = Date(timeIntervalSince1970: 1_796_479_320)
        return PracticeTake(scriptID: nil, title: "Best man toast", mode: .script, text: text, moviePath: movie.path,
                            date: report.date, duration: total, videoOffset: 0.8, positions: positions, heard: heard,
                            report: StoredReport(report),
                            lookedAway: [.init(start: 23.4, end: 25.6), .init(start: 57.2, end: 60.1)])
    }

    // MARK: Sample movie

    /// One webcam-like frame: a figure against a dim wall with window light from the left, softly out of focus.
    static func sampleFrame(width: Int = 1280, height: Int = 720) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let W = CGFloat(width), H = CGFloat(height)
        func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
        // Wall: warm grey, lit from the left.
        let wall = CGGradient(colorsSpace: cs, colors: [c(0.36, 0.33, 0.30), c(0.20, 0.19, 0.18), c(0.11, 0.11, 0.12)] as CFArray,
                              locations: [0, 0.55, 1])!
        ctx.drawLinearGradient(wall, start: CGPoint(x: 0, y: H * 0.7), end: CGPoint(x: W, y: H * 0.3), options: [])
        // A shelf line and a picture frame behind, for depth.
        ctx.setFillColor(c(0.08, 0.08, 0.09, 0.55)); ctx.fill(CGRect(x: W * 0.68, y: H * 0.52, width: W * 0.22, height: H * 0.26))
        ctx.setFillColor(c(0.42, 0.36, 0.30, 0.35)); ctx.fill(CGRect(x: W * 0.70, y: H * 0.55, width: W * 0.18, height: H * 0.20))
        ctx.setFillColor(c(0.06, 0.06, 0.07, 0.5)); ctx.fill(CGRect(x: 0, y: H * 0.30, width: W * 0.28, height: H * 0.012))
        // The figure: shoulders, neck, head, hair.
        let cx = W * 0.47
        let body = CGMutablePath()
        body.move(to: CGPoint(x: cx - W * 0.25, y: 0))
        body.addCurve(to: CGPoint(x: cx - W * 0.055, y: H * 0.30), control1: CGPoint(x: cx - W * 0.24, y: H * 0.2),
                      control2: CGPoint(x: cx - W * 0.16, y: H * 0.27))
        body.addLine(to: CGPoint(x: cx + W * 0.055, y: H * 0.30))
        body.addCurve(to: CGPoint(x: cx + W * 0.25, y: 0), control1: CGPoint(x: cx + W * 0.16, y: H * 0.27),
                      control2: CGPoint(x: cx + W * 0.24, y: H * 0.2))
        body.closeSubpath()
        ctx.addPath(body); ctx.setFillColor(c(0.14, 0.17, 0.22)); ctx.fillPath()   // navy jumper
        ctx.setFillColor(c(0.62, 0.47, 0.38)); ctx.fill(CGRect(x: cx - W * 0.032, y: H * 0.26, width: W * 0.064, height: H * 0.12))
        ctx.setFillColor(c(0.70, 0.54, 0.44)); ctx.fillEllipse(in: CGRect(x: cx - W * 0.075, y: H * 0.34, width: W * 0.15, height: H * 0.36))
        ctx.setFillColor(c(0.16, 0.12, 0.10)); ctx.fillEllipse(in: CGRect(x: cx - W * 0.082, y: H * 0.55, width: W * 0.164, height: H * 0.19))
        // Window light on the left cheek.
        ctx.setFillColor(c(1, 0.92, 0.82, 0.10)); ctx.fillEllipse(in: CGRect(x: cx - W * 0.075, y: H * 0.38, width: W * 0.07, height: H * 0.26))
        let sharp = ctx.makeImage()!
        // Out of focus, a touch of grain-free softness like a webcam in low light.
        let ci = CIImage(cgImage: sharp).clampedToExtent().applyingGaussianBlur(sigma: 9).cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
        let vignette = ci.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 0.6, kCIInputRadiusKey: 1.6])
        return CIContext().createCGImage(vignette, from: CGRect(x: 0, y: 0, width: W, height: H)) ?? sharp
    }

    /// Writes `frame` as an H.264 movie of `seconds`, one frame a second.
    static func writeMovie(_ frame: CGImage, to url: URL, seconds: Double) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: frame.width, AVVideoHeightKey: frame.height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: frame.width, kCVPixelBufferHeightKey as String: frame.height,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, frame.width, frame.height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &pb)
        guard let pb else { throw CameraRecorder.Failure.cannotRecord }
        CVPixelBufferLockBaseAddress(pb, [])
        let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: frame.width, height: frame.height, bitsPerComponent: 8,
                            bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        ctx?.draw(frame, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        CVPixelBufferUnlockBaseAddress(pb, [])
        for s in 0...Int(seconds) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(s), timescale: 1))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: seconds, preferredTimescale: 600))
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CameraRecorder.Failure.cannotRecord }
    }
}
