import AppKit
import SwiftUI
import HaloCore

/// `--snapshot-home=DIR`: renders the real main window (`MainRootView`) at 2×, light + dark: the list with a
/// script selected (notch open on its preview), talking points selected, a query typed, a file dragged over,
/// and the empty library. Sample scripts (`SampleScripts`) are swapped into the model in memory only; nothing
/// is saved, and the app exits.
@MainActor
enum HomeSnapshots {
    static func runIfRequested() {
        guard let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot-home=") }) else { return }
        let dir = URL(fileURLWithPath: String(arg.dropFirst("--snapshot-home=".count)), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task { @MainActor in await run(dir) }
    }

    /// Kept for the launch renders.
    static func sampleDocs() -> [ScriptDocument] { SampleScripts.library() }

    static let size = NSSize(width: 880, height: 600)

    private static func run(_ dir: URL) async {
        let model = AppModel.shared
        ScriptNotes.shared.ephemeral = true
        try? await Task.sleep(for: .milliseconds(400))
        for w in NSApp.windows where w.isVisible { w.orderOut(nil) }
        let docs = sampleDocs()
        model.documents = docs
        model.selectedID = docs[0].id
        ReadingProgress.shared.overrideForSnapshot([:])
        HomeStore.shared.overrideForSnapshot(docs: docs, slideApp: nil, mic: nil)
        let state = EditorState.shared
        let only = CommandLine.arguments.first { $0.hasPrefix("--snapshot-only=") }.map { String($0.dropFirst(16)) }
        func want(_ name: String) -> Bool { only.map { name.hasPrefix($0) } ?? true }

        let w = window()
        func shot(_ name: String, prepare: () -> Void) async {
            guard want(name) else { return }
            prepare()
            for scheme in ["dark", "light"] {
                w.appearance = NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
                try? await Task.sleep(for: .milliseconds(900))
                capture(w, to: dir.appendingPathComponent("\(name)-\(scheme).png"))
            }
        }

        await shot("home") { model.selectedID = docs[0].id }
        await shot("home-selected") { model.selectedID = docs[2].id }
        await shot("home-points") { model.selectedID = docs[3].id }
        await shot("home-search") { state.search = "intro" }
        await shot("home-search-none") { state.search = "zebra" }
        state.search = ""
        await shot("home-drop") { HomeDrop.shared.targeted = true }
        HomeDrop.shared.targeted = false
        await shot("home-empty") {
            model.documents = []
            HomeStore.shared.overrideForSnapshot(docs: [], slideApp: nil, mic: nil)
        }
        print("home snapshots written to \(dir.path)")
        fflush(stdout)
        exit(0)
    }

    /// A main window like the real one, hosting the real root view.
    static func window(size: NSSize = NSSize(width: 880, height: 600)) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        w.isReleasedWhenClosed = false
        // Stay on top: an occluded window gets no animation ticks, and the app may show its own windows.
        w.level = .floating
        w.backgroundColor = HaloColor.windowNS
        let host = NSHostingView(rootView: MainRootView().environmentObject(AppModel.shared)
            .environment(\.haloSnapshot, true))
        host.sizingOptions = []
        host.safeAreaRegions = []
        w.contentView = host
        w.setContentSize(size)
        w.setFrameOrigin(NSPoint(x: 40, y: 40))
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        return w
    }

    /// The window's frame view at 2× (traffic lights included).
    static func capture(_ w: NSWindow, to url: URL) {
        guard let v = w.contentView?.superview ?? w.contentView else { return }
        v.layoutSubtreeIfNeeded()
        v.displayIfNeeded()
        let b = v.bounds
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * 2), pixelsHigh: Int(b.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = b.size
        v.cacheDisplay(in: b, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
