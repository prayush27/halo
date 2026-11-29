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
            AppModel.shared.start(ScriptDocument.welcome)
            var frame = 0
            let total = Int(seconds * fps)
            Timer.scheduledTimer(withTimeInterval: 1 / fps, repeats: true) { timer in
                MainActor.assumeIsolated {
                    guard let view = OverlayController.shared.window.contentView else { return }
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
