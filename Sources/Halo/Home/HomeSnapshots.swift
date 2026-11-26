import AppKit
import SwiftUI
import HaloCore

/// `--snapshot-home=DIR`: renders the real Home (light + dark; notch hover; empty library; zoom frames) through
/// a real window with `cacheDisplay` at 2×. Sample scripts are swapped into the model in memory only, nothing
/// is saved, and the app exits.
@MainActor
enum HomeSnapshots {
    static func runIfRequested() {
        guard let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot-home=") }) else { return }
        let dir = URL(fileURLWithPath: String(arg.dropFirst("--snapshot-home=".count)), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task { @MainActor in await run(dir) }
    }

    static func sampleDocs() -> [ScriptDocument] {
        let now = Date()
        let q3 = ScriptDocument(title: "Q3 product update", body: """
        Good morning, everyone. Thanks for making the time today — I know Thursdays are full.

        [smile — slide 1]

        Over the next ten minutes I’ll show you what we built this quarter, what we learned, and the one decision we need from you before Friday.

        Signups doubled after the redesign. Not a typo: doubled.

        [pause — let the number land]

        Which brings me to what surprised us. We expected the new pricing page to do the heavy lifting. It didn’t.

        The people who stayed were the ones who wrote a first script in under a minute, and almost all of them pasted something they already had.
        """, updatedAt: now.addingTimeInterval(-120))
        let offsets: [TimeInterval] = [-86400 * 1.1, -86400 * 2.2, -86400 * 13, -86400 * 16, -86400 * 23, -86400 * 28, -86400 * 36]
        var docs = [q3]
        for (i, d) in Sample.recents.enumerated() {
            let body = d.points ? d.lines.map { "- \($0)" }.joined(separator: "\n") + "\n- Customer story: the keynote that ran short\n- The decision we need by Friday"
                                : d.lines.joined(separator: "\n\n") + "\n\n" + String(repeating: "And then a little more to say, so the run time reads true. ", count: 20 + i * 9)
            docs.append(ScriptDocument(title: d.title, body: body, mode: d.points ? .points : .script,
                                       updatedAt: now.addingTimeInterval(offsets[i % offsets.count])))
        }
        return docs
    }

    private static func run(_ dir: URL) async {
        let model = AppModel.shared
        ScriptNotes.shared.ephemeral = true
        for w in NSApp.windows where w.isVisible { w.orderOut(nil) }
        let docs = sampleDocs()
        model.documents = docs
        ScriptNotes.shared[docs[0].id] = "For the leadership sync on Thursday"
        let words = TextNormalizer.tokenize(docs[0].body)
        let over = words.firstIndex { $0.display == "Over" } ?? 0
        ReadingProgress.shared.overrideForSnapshot([docs[0].id: .init(word: over, total: Int(Double(over) / 0.41), at: Date())])
        HomeStore.shared.overrideForSnapshot(docs: docs, slideApp: .keynote, mic: "MacBook Pro Microphone")

        for scheme in ["light", "dark"] {
            await shot(dir.appendingPathComponent("home-\(scheme).png"), scheme: scheme)
            HomeView.forceNotchOpen = true
            await shot(dir.appendingPathComponent("home-notch-hover-\(scheme).png"), scheme: scheme)
            HomeView.forceNotchOpen = false
            // Zoom frames: Home → editor, from the second sheet.
            for p in [0.0, 0.25, 0.5, 0.8] {
                MainRootView.debugZoom = (docs[1].id, p)
                await shot(dir.appendingPathComponent("zoom-\(Int(p * 100))-\(scheme).png"), scheme: scheme, wait: 1100)
            }
            MainRootView.debugZoom = nil
        }
        // Small window, and the empty library.
        await shot(dir.appendingPathComponent("home-min-light.png"), scheme: "light", size: NSSize(width: 980, height: 640))
        model.documents = []
        HomeStore.shared.overrideForSnapshot(docs: [], slideApp: nil, mic: "MacBook Pro Microphone")
        for scheme in ["light", "dark"] {
            await shot(dir.appendingPathComponent("home-empty-\(scheme).png"), scheme: scheme)
        }
        print("home snapshots written to \(dir.path)")
        fflush(stdout)
        exit(0)
    }

    static func shot(_ url: URL, scheme: String, size: NSSize = NSSize(width: 1180, height: 780), wait: Int = 800) async {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        w.isReleasedWhenClosed = false
        w.backgroundColor = HaloColor.canvasNS
        w.appearance = NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: MainRootView().environmentObject(AppModel.shared)
            .environment(\.haloSnapshot, true))
        host.sizingOptions = []
        w.contentView = host
        w.setContentSize(size)
        w.setFrameOrigin(NSPoint(x: 40, y: 40))
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(wait))
        capture(w, to: url)
        w.orderOut(nil)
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
