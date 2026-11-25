import AppKit

/// `--snapshot=DIR [--snapshot-at=2,6,10]`: renders Halo's own windows to PNGs at the given seconds after
/// launch. Works without Screen Recording permission (it draws the views in-process), which makes it usable
/// for visual checks in CI or from a terminal. The prompter is composited over a stand-in desktop + menu bar.
@MainActor
enum DebugSnapshots {
    static func scheduleIfRequested() {
        guard let dirArg = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot=") }) else { return }
        let dir = URL(fileURLWithPath: String(dirArg.dropFirst("--snapshot=".count)), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let times = CommandLine.arguments.first { $0.hasPrefix("--snapshot-at=") }
            .map { $0.dropFirst("--snapshot-at=".count).split(separator: ",").compactMap { Double($0) } } ?? [3]
        let tag = CommandLine.arguments.first { $0.hasPrefix("--snapshot-tag=") }.map { String($0.dropFirst(15)) } ?? "shot"
        for (i, t) in times.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { capture(to: dir, name: "\(tag)-\(i)") }
        }
    }

    static func capture(to dir: URL, name: String) {
        let overlay = OverlayController.shared.window
        if overlay.isVisible, let img = render(overlay) {
            write(composite(img, frame: overlay.frame, screen: overlay.screen ?? NSScreen.screens[0]),
                  to: dir.appendingPathComponent("\(name)-overlay.png"))
        }
        for w in NSApp.windows where w.isVisible && w !== overlay && w.contentView != nil && w.frame.width > 100 {
            guard let img = render(w) else { continue }
            let title = (w.title.isEmpty ? String(describing: type(of: w.contentView!)) : w.title)
                .replacingOccurrences(of: " ", with: "_").prefix(30)
            write(img, to: dir.appendingPathComponent("\(name)-window-\(title).png"))
        }
    }

    private static func render(_ w: NSWindow) -> CGImage? {
        guard let view = w.contentView?.superview ?? w.contentView else { return nil }
        let rect = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        view.cacheDisplay(in: rect, to: rep)
        return rep.cgImage
    }

    /// Place the overlay image over a fake wallpaper + menu bar slice so it can be judged in context.
    private static func composite(_ img: CGImage, frame: CGRect, screen: NSScreen) -> CGImage {
        let scale = CGFloat(img.width) / frame.width
        let margin: CGFloat = 120
        let w = frame.width + 2 * margin, h = frame.height + 80
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: Int(w * scale), height: Int(h * scale), bitsPerComponent: 8, bytesPerRow: 0,
                            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        let wall = CGGradient(colorsSpace: cs, colors: [CGColor(srgbRed: 0.20, green: 0.24, blue: 0.36, alpha: 1),
                                                        CGColor(srgbRed: 0.42, green: 0.30, blue: 0.40, alpha: 1)] as CFArray,
                              locations: [0, 1])!
        ctx.drawLinearGradient(wall, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
        // Menu bar.
        let barH = max(24, screen.safeAreaInsets.top > 0 ? screen.safeAreaInsets.top : (DebugFlags.fakeNotch ? 32 : 24))
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.28))
        ctx.fill(CGRect(x: 0, y: h - barH, width: w, height: barH))
        // Fake notch hardware (when simulated) sits under the overlay, exactly like the real one.
        if DebugFlags.fakeNotch {
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            let nw: CGFloat = 200
            let path = CGPath(roundedRect: CGRect(x: w / 2 - nw / 2, y: h - 32, width: nw, height: 40), cornerWidth: 10, cornerHeight: 10, transform: nil)
            ctx.addPath(path); ctx.fillPath()
        }
        ctx.draw(img, in: CGRect(x: margin, y: h - frame.height, width: frame.width, height: frame.height))
        return ctx.makeImage()!
    }

    private static func write(_ img: CGImage, to url: URL) {
        let rep = NSBitmapImageRep(cgImage: img)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
