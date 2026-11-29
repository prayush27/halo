import AppKit
import SwiftUI

// MARK: - Launch hook

/// One call at launch. The v2 mockup board (`--design-snapshot=DIR`) is retired: it drifted from the real
/// views. Render the shipping screens instead with `--snapshot-home=DIR` and `--snapshot-editor=DIR`.
@MainActor
enum HaloDesign {
    static func launch() {
        HaloFonts.register()
        guard CommandLine.arguments.contains(where: { $0.hasPrefix("--design-snapshot=") }) else { return }
        print("--design-snapshot is retired. Use --snapshot-home=DIR or --snapshot-editor=DIR (real views).")
        fflush(stdout)
        exit(0)
    }
}

/// Renders a view through a real window to a 2× PNG (used by the launch renders).
@MainActor
enum DesignSnapshots {
    /// Hosts `view` in a real window (titled, full-size content, transparent titlebar → real traffic lights),
    /// waits for layout, and captures the window's frame view.
    static func shot<V: View>(_ view: V, size: CGSize, scheme: ColorScheme, chrome: Bool = true, to url: URL) async {
        let style: NSWindow.StyleMask = chrome ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.borderless]
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        w.backgroundColor = HaloColor.canvasNS
        let host = NSHostingView(rootView: view
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, scheme)
            .environment(\.haloSnapshot, true))
        host.sizingOptions = []
        host.safeAreaRegions = []   // draw under the transparent titlebar, like the real full-size-content windows
        w.contentView = host
        w.setContentSize(size)
        w.setFrameOrigin(NSPoint(x: 40, y: 40))
        NSApp.activate()
        if chrome { w.makeKeyAndOrderFront(nil) } else { w.orderFrontRegardless() }
        try? await Task.sleep(for: .milliseconds(700))
        guard let v = w.contentView?.superview ?? w.contentView else { return }
        v.layoutSubtreeIfNeeded()
        v.displayIfNeeded()
        // Always 2× (Retina) regardless of the display the window happens to be on.
        let b = v.bounds
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * 2), pixelsHigh: Int(b.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = b.size
        v.cacheDisplay(in: b, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        w.orderOut(nil)
    }
}
