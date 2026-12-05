import AppKit
import SwiftUI

/// `--snapshot-launch=DIR`: renders the opening animation as the main window would show it, on a plain dark
/// desktop: key frames (`launch-full-t0.00.png` …, `launch-short-…`) at 2×, and, at 30 fps, a frame sequence
/// under DIR/frames-<mode>/ that is turned into `launch-full.mp4` / `.gif` when ffmpeg is installed.
/// The window's content under the launch is the real main window (sample library), captured once.
/// `--launch-times=0.3,0.6` renders only those key frames; `--launch-no-movie` skips the sequences. Exits when done.
@MainActor
enum LaunchSnapshots {
    static func runIfRequested() {
        guard let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot-launch=") }) else { return }
        let dir = URL(fileURLWithPath: String(arg.dropFirst("--snapshot-launch=".count)), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task { @MainActor in await run(dir) }
    }

    static let margin: CGFloat = 56
    static let desktop = Color(red: 0.11, green: 0.11, blue: 0.12)

    private static func run(_ dir: URL) async {
        try? await Task.sleep(for: .milliseconds(300))
        for w in NSApp.windows where w.isVisible { w.orderOut(nil) }
        let size = MainWindow.defaultSize
        let home = await homeImage(size: size, dir: dir)
        let args = CommandLine.arguments
        let only = args.first { $0.hasPrefix("--launch-times=") }
            .map { $0.dropFirst(15).split(separator: ",").compactMap { Double($0) } }

        for mode in [LaunchTimeline.Mode.full, .short] {
            let times = only ?? (mode == .full ? LaunchTimeline.keyFrames : [0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6])
            for t in times {
                write(frame(t, mode: mode, size: size, home: home), scale: 2,
                      to: dir.appendingPathComponent("launch-\(mode.rawValue)-t\(String(format: "%.2f", t)).png"))
            }
        }
        if only == nil, !args.contains("--launch-no-movie") {
            for mode in [LaunchTimeline.Mode.full, .short] {
                let frames = dir.appendingPathComponent("frames-\(mode.rawValue)", isDirectory: true)
                try? FileManager.default.removeItem(at: frames)
                try? FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
                // A beat of the finished window either side, so the preview reads as a launch.
                let fps = 30.0
                let lead = 8, tail = 18
                let count = Int((LaunchTimeline.total(mode) * fps).rounded())
                for i in 0..<(lead + count + 1 + tail) {
                    let t = Double(i - lead) / fps
                    let img = i < lead ? frame(nil, mode: mode, size: size, home: home)
                                       : frame(min(t, LaunchTimeline.total(mode)), mode: mode, size: size, home: home)
                    write(img, scale: 1.5, to: frames.appendingPathComponent(String(format: "f%04d.png", i)))
                }
                encode(frames: frames, to: dir.appendingPathComponent("launch-\(mode.rawValue)"))
            }
        }
        print("launch snapshots written to \(dir.path)")
        fflush(stdout)
        exit(0)
    }

    /// The main window with the sample library, as the content under the launch.
    private static func homeImage(size: NSSize, dir: URL) async -> NSImage? {
        ScriptNotes.shared.ephemeral = true
        let docs = HomeSnapshots.sampleDocs()
        AppModel.shared.documents = docs
        AppModel.shared.selectedID = docs.first?.id
        ReadingProgress.shared.overrideForSnapshot([:])
        HomeStore.shared.overrideForSnapshot(docs: docs, slideApp: nil, mic: nil)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("halo-launch-home-\(getpid()).png")
        await DesignSnapshots.shot(MainRootView().environmentObject(AppModel.shared), size: size, scheme: .dark,
                                   chrome: true, to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return NSImage(contentsOf: url)
    }

    /// One frame: the window (content under the launch overlay) on the desktop. `t == nil`: no launch (the
    /// window before it opens is simply not there).
    private static func frame(_ t: Double?, mode: LaunchTimeline.Mode, size: NSSize, home: NSImage?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return ZStack {
            desktop
            if let t {
                let r = CGFloat(LaunchTimeline.reveal(t, mode))
                ZStack(alignment: .topLeading) {
                    LightColor.void
                    Group {
                        if let home { Image(nsImage: home).resizable().interpolation(.high) } else { Color.gray }
                    }
                    .frame(width: size.width, height: size.height)
                    .blur(radius: mode == .reduced ? 0 : LaunchTimeline.revealBlur * (1 - r))
                    .offset(y: mode == .reduced ? 0 : LaunchTimeline.revealRise * (1 - r))
                    if t < LaunchTimeline.total(mode) {
                        LaunchStage(t: t, mode: mode)
                    }
                    trafficLights
                }
                .frame(width: size.width, height: size.height)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
            }
        }
        .frame(width: size.width + 2 * margin, height: size.height + 2 * margin)
        .environment(\.colorScheme, .dark)
        .environment(\.haloSnapshot, true)
    }

    /// The real window's traffic lights sit above its content (and so above the launch).
    private static var trafficLights: some View {
        HStack(spacing: 9) {
            ForEach(0..<3) { i in
                Circle().fill([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18),
                               Color(red: 0.16, green: 0.79, blue: 0.25)][i])
                    .frame(width: 14, height: 14)
            }
        }
        .padding(.leading, 9).padding(.top, 9)
    }

    private static func write(_ view: some View, scale: CGFloat, to url: URL) {
        let r = ImageRenderer(content: view)
        r.scale = scale
        guard let cg = r.cgImage else { return }
        let rep = NSBitmapImageRep(cgImage: cg)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// frames → .mp4 + .gif with ffmpeg, if it is installed.
    private static func encode(frames: URL, to base: URL) {
        guard let ffmpeg = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first(where: { FileManager.default.isExecutableFile(atPath: $0) })
        else { print("ffmpeg not found; frames are in \(frames.path)"); return }
        func ff(_ a: [String]) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: ffmpeg)
            p.arguments = ["-y", "-loglevel", "error"] + a
            try? p.run()
            p.waitUntilExit()
        }
        let input = ["-framerate", "30", "-i", frames.appendingPathComponent("f%04d.png").path]
        ff(input + ["-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "16", "-vf", "pad=ceil(iw/2)*2:ceil(ih/2)*2",
                    base.appendingPathExtension("mp4").path])
        ff(input + ["-vf", "scale=720:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128[p];[b][p]paletteuse=dither=bayer",
                    base.appendingPathExtension("gif").path])
    }
}
