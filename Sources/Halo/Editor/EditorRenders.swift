import AppKit
import SwiftUI
import HaloCore

/// `--snapshot-editor=DIR`: renders the real editor (light + dark) in its main states to PNGs through a real
/// window and `cacheDisplay` (which, unlike ImageRenderer, draws the AppKit manuscript NSTextView). Swaps
/// sample scripts into the model in memory only and exits without saving anything.
/// Add `--snapshot-only=NAME` to render one state (prefix match: script, points, live, empty, drop…).
///
/// Supersedes the v1 `EditorSnapshots` in MainWindow.swift (left untouched for the window owner; it is no
/// longer called).
@MainActor
enum EditorRenders {
    static var requested: Bool { CommandLine.arguments.contains { $0.hasPrefix("--snapshot-editor=") } }

    static func runIfRequested() {
        guard let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot-editor=") }) else { return }
        let dir = URL(fileURLWithPath: String(arg.dropFirst("--snapshot-editor=".count)), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task { @MainActor in await run(dir) }
    }

    static let size = CGSize(width: 1180, height: 780)

    static let samples: [ScriptDocument] = [
        ScriptDocument(title: "Q3 product update", body: """
        Good morning, everyone. Thanks for making the time today — I know Thursdays are full.

        [smile — slide 1]

        Over the next ten minutes I’ll show you what we built this quarter, what we learned along the way, and the one decision we need from you before Friday.

        Signups doubled after the redesign. Not a typo: doubled. And most of that came in the two weeks after we cut onboarding from five screens to one.

        [pause — let the number land]

        Which brings me to what surprised us.

        We expected the new pricing page to do the heavy lifting. It didn’t. The people who stayed were the ones who wrote a first script in under a minute, and almost all of them pasted something they already had.
        """ + "\n\n" + String(repeating: "So the plan for next quarter is simple: make that first minute even shorter, and get out of the way after it. ", count: 34),
                       updatedAt: Date().addingTimeInterval(-125)),
        ScriptDocument(title: "Investor call — opener", body: String(repeating: "We started Halo because every speaker we know reads off a second screen and looks away from the room. ", count: 20),
                       updatedAt: Date().addingTimeInterval(-7200)),
        ScriptDocument(title: "All-hands talking points", body: """
        - Why this quarter mattered
        - Launch numbers: signups doubled after the redesign
        - What surprised us about onboarding drop-off
        - Hiring plan for the platform team
        - Customer story: the keynote that ran 4 minutes short
        - The decision we need from you by Friday
        """, mode: .points, updatedAt: Date().addingTimeInterval(-3600 * 5)),
        ScriptDocument(title: "Wedding toast", body: "For those who don't know me, I'm the one who introduced them, and I'd like that on the record. " + String(repeating: "There is a story about a borrowed umbrella I promised not to tell. ", count: 46),
                       updatedAt: Date().addingTimeInterval(-86400)),
        ScriptDocument(title: "Podcast intro, ep. 41", body: "Welcome back. Today's guest builds instruments out of things people throw away, and she brought one with her. " + String(repeating: "Stay with us. ", count: 60),
                       updatedAt: Date().addingTimeInterval(-86400 * 2)),
        ScriptDocument(title: "Welcome to Halo", body: ScriptDocument.welcome.body, updatedAt: Date().addingTimeInterval(-86400 * 3)),
        ScriptDocument(title: "Thesis defense — intro", body: "Thank you to the committee. " + String(repeating: "This work asks one question about how people read aloud while looking somewhere else. ", count: 55),
                       updatedAt: Date().addingTimeInterval(-86400 * 6)),
        ScriptDocument(title: "", body: "", updatedAt: Date().addingTimeInterval(-30)),
    ]

    private static func run(_ dir: URL) async {
        let model = AppModel.shared
        let savedDocs = model.documents, savedSel = model.selectedID, savedSettings = model.settings
        ScriptNotes.shared.ephemeral = true
        ReadingPlaces.shared.ephemeral = true
        for w in NSApp.windows where w.isVisible { w.orderOut(nil) }
        model.documents = Array(samples.prefix(7))
        model.settings.followMode = .voice
        ScriptNotes.shared[samples[0].id] = "For the leadership sync on Thursday"
        ScriptNotes.shared[samples[2].id] = "Friday all-hands, 10 minutes"
        ReadingPlaces.shared[samples[0].id] = 2
        let only = CommandLine.arguments.first { $0.hasPrefix("--snapshot-only=") }.map { String($0.dropFirst(16)) }
        func want(_ name: String) -> Bool { only.map { name.hasPrefix($0) } ?? true }

        var drop = false
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        w.isReleasedWhenClosed = false
        w.backgroundColor = HaloColor.canvasNS
        func host() {
            let h = NSHostingView(rootView: EditorView(showDropOverlay: drop)
                .environmentObject(model)
                .environment(\.haloSnapshot, true))
            h.sizingOptions = []
            h.safeAreaRegions = []
            w.contentView = h
        }
        host()
        w.setContentSize(size)
        w.setFrameOrigin(NSPoint(x: 40, y: 40))
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .seconds(1))

        func shot(_ name: String, select: Int?, docs: [ScriptDocument]? = nil) async {
            guard want(name) else { return }
            if let docs { model.documents = docs }
            model.selectedID = select.map { model.documents[$0].id }
            for scheme in ["light", "dark"] {
                w.appearance = NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
                try? await Task.sleep(for: .milliseconds(700))
                w.makeFirstResponder(nil)
                capture(w, to: dir.appendingPathComponent("editor-\(name)-\(scheme).png"))
            }
        }

        await shot("script", select: 0)
        await shot("points", select: 2)
        await shot("empty-script", select: 0, docs: [samples[7]] + Array(samples.prefix(7)))
        model.documents = Array(samples.prefix(7))
        await shot("no-selection", select: nil)
        await shot("empty-library", select: nil, docs: [])
        model.documents = Array(samples.prefix(7))

        drop = true; host()
        await shot("drop", select: 0)
        drop = false; host()

        w.setContentSize(NSSize(width: 980, height: 640))
        await shot("narrow", select: 0)
        w.setContentSize(size)

        // Live states. Manual follow so no microphone opens; the prompter shows briefly.
        if want("live") {
            model.settings.followMode = .manual
            model.selectedID = samples[0].id
            model.start(samples[0])
            model.jump(toWord: 40)
            try? await Task.sleep(for: .seconds(2.2))
            await shot("live", select: 0)
            model.selectedID = samples[2].id
            model.start(samples[2])
            model.markPoint(0); model.markPoint(1); model.markPoint(3)
            try? await Task.sleep(for: .seconds(1.2))
            await shot("live-points", select: 2)
            model.stop()
        }

        model.documents = savedDocs
        model.selectedID = savedSel
        model.settings = savedSettings
        print("editor snapshots written to \(dir.path)")
        fflush(stdout)
        exit(0)
    }

    static func capture(_ w: NSWindow, to url: URL) {
        guard let view = w.contentView?.superview ?? w.contentView else { return }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let rect = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return }
        view.cacheDisplay(in: rect, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
