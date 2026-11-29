import AppKit
import SwiftUI
import HaloCore

/// `--snapshot-editor=DIR`: renders the real main window with the editor open (light + dark) through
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
            for scheme in ["dark", "light"] {
                w.appearance = NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
                try? await Task.sleep(for: .milliseconds(900))
                w.makeFirstResponder(nil)
                HomeSnapshots.capture(w, to: dir.appendingPathComponent("editor-\(name)-\(scheme).png"))
            }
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
}
