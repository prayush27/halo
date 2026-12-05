import AppKit
import CoreImage
import SwiftUI
import HaloCore

/// `--snapshot-home=DIR`: renders the real main window (`MainRootView`) at 2×, dark (v4 has one look): a script
/// selected, another selected, talking points, a script with practice takes (real movies written to DIR/takes, so
/// the film strip's thumbnails come through AVAssetImageGenerator like the app's), a query typed, a query that
/// matches nothing, a file dragged over, live, filming, and the empty library. Sample scripts (`SampleScripts`)
/// are swapped into the model in memory only; nothing is saved, and the app exits.
/// `--snapshot-only=PREFIX` renders only the states whose names start with PREFIX.
///
/// Liquid Glass can't be captured by `cacheDisplay`; the cluster draws a still stand-in in snapshots.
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

    static let size = NSSize(width: 1040, height: 680)

    private static func run(_ dir: URL) async {
        let model = AppModel.shared
        ScriptNotes.shared.ephemeral = true
        PracticeLibrary.shared.ephemeral = true
        try? await Task.sleep(for: .milliseconds(400))
        for w in NSApp.windows where w.isVisible { w.orderOut(nil) }
        let docs = sampleDocs()
        model.documents = docs
        model.selectedID = docs[0].id
        ReadingProgress.shared.overrideForSnapshot([:])
        HomeStore.shared.overrideForSnapshot(docs: docs, slideApp: nil, mic: nil)
        // Practice takes for the toast: three short movies, so the film strip has real first frames.
        for t in PracticeLibrary.shared.takes { PracticeLibrary.shared.delete(t) }
        let takes = await sampleTakes(for: docs[0], in: dir.appendingPathComponent("takes", isDirectory: true))
        let state = EditorState.shared
        let lens = LensState.shared
        let only = CommandLine.arguments.first { $0.hasPrefix("--snapshot-only=") }.map { String($0.dropFirst(16)) }
        func want(_ name: String) -> Bool { only.map { name.hasPrefix($0) } ?? true }

        let w = window()
        func shot(_ name: String, prepare: () -> Void) async {
            guard want(name) else { return }
            prepare()
            try? await Task.sleep(for: .milliseconds(1100))
            capture(w, to: dir.appendingPathComponent("\(name).png"))
        }

        await shot("home") { model.selectedID = docs[1].id }
        await shot("home-selected") { model.selectedID = docs[2].id }
        await shot("home-points") { model.selectedID = docs[3].id }
        for t in takes.reversed() { PracticeLibrary.shared.add(t) }
        await shot("home-takes") { model.selectedID = docs[0].id }
        await shot("home-search") { model.selectedID = docs[1].id; state.search = "intro" }
        await shot("home-search-none") { state.search = "zebra" }
        state.search = ""
        await shot("home-drop") { model.selectedID = docs[0].id; HomeDrop.shared.targeted = true }
        HomeDrop.shared.targeted = false
        await shot("home-live") {
            model.selectedID = docs[0].id
            HomeStore.shared.overrideLiveForSnapshot(docs[0].id)
            lens.snapshotMode = .live; lens.snapshotLevel = 0.5; lens.snapshotElapsed = 83
        }
        await shot("home-recording") {
            lens.snapshotMode = .recording; lens.snapshotElapsed = 41
        }
        HomeStore.shared.overrideLiveForSnapshot(nil)
        lens.snapshotMode = nil; lens.snapshotElapsed = nil
        await shot("home-empty") {
            model.documents = []
            HomeStore.shared.overrideForSnapshot(docs: [], slideApp: nil, mic: nil)
        }
        print("home snapshots written to \(dir.path)")
        fflush(stdout)
        exit(0)
    }

    // MARK: Takes

    /// Three takes of `doc` over the last week, each a short movie of a slightly different frame (the light
    /// changes through the day; one is framed a little off-centre).
    private static func sampleTakes(for doc: ScriptDocument, in dir: URL) async -> [PracticeTake] {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = CIImage(cgImage: PracticeSnapshots.sampleFrame())
        let ctx = CIContext()
        let extent = base.extent
        let variants: [(CIImage) -> CIImage] = [
            { $0 },
            { $0.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0),
                                                                     "inputTargetNeutral": CIVector(x: 4600, y: 0)])
                .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.35]) },
            { $0.transformed(by: CGAffineTransform(translationX: -extent.width * 0.08, y: 0)).clampedToExtent()
                .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.45]).cropped(to: extent) },
        ]
        let now = Date()
        let ages: [TimeInterval] = [3600 * 3, 86400 + 3600 * 2, 86400 * 4]
        var out: [PracticeTake] = []
        for (i, v) in variants.enumerated() {
            guard let frame = ctx.createCGImage(v(base), from: extent) else { continue }
            let url = dir.appendingPathComponent("take-\(i + 1).mov")
            do { try await PracticeSnapshots.writeMovie(frame, to: url, seconds: 2) } catch { continue }
            var t = PracticeSnapshots.sampleTake(movie: url)
            t.id = UUID()
            t.scriptID = doc.id
            t.title = doc.title
            t.date = now.addingTimeInterval(-ages[i])
            out.append(t)
        }
        return out
    }

    // MARK: Window

    /// A main window like the real one, hosting the real root view.
    static func window(size: NSSize = NSSize(width: 1040, height: 680)) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .darkAqua)
        // Stay on top: an occluded window gets no animation ticks, and the app may show its own windows.
        w.level = .floating
        w.backgroundColor = NSColor(hex: 0x050506)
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
