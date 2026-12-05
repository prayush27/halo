import AppKit
import SwiftUI
import HaloCore

/// `--snapshot-editor=DIR`: renders the real main window with the editor open (dark only: the editor is always
/// dark), plus the editor view alone in a window of the same size (`editor-NAME-alone.png`: what the editor
/// itself draws, without Home's chrome over it), through
/// `cacheDisplay` (which, unlike ImageRenderer, draws the AppKit NSTextView). Swaps sample scripts
/// (`SampleScripts`) into the model in memory only and exits without saving anything.
/// Add `--snapshot-only=NAME` to render one state (prefix match: script, points, empty, live…).
@MainActor
enum EditorRenders {
    static var requested: Bool { CommandLine.arguments.contains { $0.hasPrefix("--snapshot-editor=") } }

    static func runIfRequested() {
        guard let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot-editor=") }) else { return }
        let dir = URL(fileURLWithPath: String(arg.dropFirst("--snapshot-editor=".count)), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task { @MainActor in await run(dir) }
    }

    private static func run(_ dir: URL) async {
        let model = AppModel.shared
        ScriptNotes.shared.ephemeral = true
        ReadingPlaces.shared.ephemeral = true
        try? await Task.sleep(for: .milliseconds(400))
        for w in NSApp.windows where w.isVisible { w.orderOut(nil) }
        let docs = SampleScripts.library()
        let blank = ScriptDocument(title: "", body: "", updatedAt: Date().addingTimeInterval(-30))
        model.documents = docs
        model.settings.followMode = .voice
        ReadingProgress.shared.overrideForSnapshot([:])
        HomeStore.shared.overrideForSnapshot(docs: docs, slideApp: nil, mic: nil)
        ReadingPlaces.shared[docs[0].id] = 2
        let only = CommandLine.arguments.first { $0.hasPrefix("--snapshot-only=") }.map { String($0.dropFirst(16)) }
        func want(_ name: String) -> Bool { only.map { name.hasPrefix($0) } ?? true }

        let w = HomeSnapshots.window()
        let nav = MainNavigation.shared
        func shot(_ name: String, open id: UUID) async {
            guard want(name) else { return }
            if nav.editorID != id {
                nav.showHome()
                try? await Task.sleep(for: .milliseconds(700))
                nav.openEditor(id: id)
            }
            w.appearance = NSAppearance(named: .darkAqua)
            try? await Task.sleep(for: .milliseconds(900))
            w.makeFirstResponder(nil)
            HomeSnapshots.capture(w, to: dir.appendingPathComponent("editor-\(name)-dark.png"))
            let a = alone(id)
            try? await Task.sleep(for: .milliseconds(900))
            a.makeFirstResponder(nil)
            HomeSnapshots.capture(a, to: dir.appendingPathComponent("editor-\(name)-alone.png"))
            a.orderOut(nil)
            w.makeKeyAndOrderFront(nil)
        }

        await shot("script", open: docs[0].id)
        await shot("points", open: docs[3].id)
        if want("empty") {
            model.documents = [blank] + docs
            await shot("empty", open: blank.id)
            model.documents = docs
        }

        // Live: manual follow so no microphone opens; the prompter shows briefly.
        if want("live") {
            model.settings.followMode = .manual
            nav.openEditor(id: docs[0].id)
            model.start(docs[0])
            model.jump(toWord: 60)
            try? await Task.sleep(for: .seconds(2))
            await shot("live", open: docs[0].id)
            model.start(docs[3])
            model.markPoint(0); model.markPoint(1)
            try? await Task.sleep(for: .seconds(1.2))
            await shot("live-points", open: docs[3].id)
            model.stop()
        }

        print("editor snapshots written to \(dir.path)")
        fflush(stdout)
        exit(0)
    }

    /// The editor view on its own, in a window like the main one.
    private static func alone(_ id: UUID) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: HomeSnapshots.size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingView(rootView: EditorView(docID: id).environmentObject(AppModel.shared)
            .environment(\.haloSnapshot, true))
        host.sizingOptions = []
        host.safeAreaRegions = []
        w.contentView = host
        w.setContentSize(HomeSnapshots.size)
        w.setFrameOrigin(NSPoint(x: 60, y: 60))
        w.makeKeyAndOrderFront(nil)
        return w
    }
}
