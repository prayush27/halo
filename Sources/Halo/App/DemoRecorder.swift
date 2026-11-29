import AppKit
import HaloCore

/// README demo recorder: `Halo --demo --record-demo=DIR [--record-seconds=12] [--record-fps=20]`.
///
/// Goes live with the built-in welcome script, drives it with the speech simulator (`--demo`), and renders
/// the prompter panel's own view to PNG frames. It never captures the screen, so it works even though the
/// prompter is hidden from screen capture, and it never touches the user's own scripts.
/// Turn the frames into a GIF/MP4 with `scripts/demo-gif.sh`.
@MainActor
enum DemoRecorder {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let arg = args.first(where: { $0.hasPrefix("--record-demo=") }) else { return }
        let dir = URL(fileURLWithPath: String(arg.dropFirst("--record-demo=".count)), isDirectory: true)
        let seconds = args.first { $0.hasPrefix("--record-seconds=") }.flatMap { Double($0.dropFirst(17)) } ?? 12
        let fps = args.first { $0.hasPrefix("--record-fps=") }.flatMap { Double($0.dropFirst(13)) } ?? 20
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Let the launch sequence settle, then go live with the welcome script only.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            for w in NSApp.windows where w !== OverlayController.shared.window { w.orderOut(nil) }
            // `--demo` may already be live: tuck it back into the notch first so the recording opens on the
            // prompter growing out of it.
            let settle: TimeInterval = AppModel.shared.isLive ? 0.7 : 0
            if AppModel.shared.isLive { AppModel.shared.stop() }
            DispatchQueue.main.asyncAfter(deadline: .now() + settle) { record(dir: dir, seconds: seconds, fps: fps, args: args) }
        }
    }

    private static func record(dir: URL, seconds: Double, fps: Double, args: [String]) {
        do {
            AppModel.shared.start(ScriptDocument.welcome)
            // `--record-stop-at=S`: end the session S seconds in, to record the retract and the end summary.
            if let stopAt = args.first(where: { $0.hasPrefix("--record-stop-at=") }).flatMap({ Double($0.dropFirst(17)) }) {
                DispatchQueue.main.asyncAfter(deadline: .now() + stopAt) { AppModel.shared.stop() }
            }
            // `--record-pause-at=S`: pause S seconds in (to record the paused state).
            if let pauseAt = args.first(where: { $0.hasPrefix("--record-pause-at=") }).flatMap({ Double($0.dropFirst(18)) }) {
                DispatchQueue.main.asyncAfter(deadline: .now() + pauseAt) { AppModel.shared.togglePause() }
            }
            var frame = 0
            let total = Int(seconds * fps)
            Timer.scheduledTimer(withTimeInterval: 1 / fps, repeats: true) { timer in
                MainActor.assumeIsolated {
                    guard let view = OverlayController.shared.window.contentView else { return }
                    if args.contains("--record-log") {
                        let s = OverlayState.shared
                        print("frame \(frame) grow \(s.grow) chin \(s.chin) pulse \(s.pulse) expanded \(s.expanded)")
                    }
                    let bounds = view.bounds
                    if let rep = view.bitmapImageRepForCachingDisplay(in: bounds) {
                        view.cacheDisplay(in: bounds, to: rep)
                        let url = dir.appendingPathComponent(String(format: "frame-%04d.png", frame))
                        try? rep.representation(using: .png, properties: [:])?.write(to: url)
                    }
                    frame += 1
                    if frame >= total {
                        timer.invalidate()
                        print("demo frames written to \(dir.path) (\(frame) frames at \(Int(fps)) fps)")
                        fflush(stdout)
                        exit(0)
                    }
                }
            }
        }
    }
}
