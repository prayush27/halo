import AppKit
import SwiftUI
import HaloCore

/// Builds the main window: Home and the editor live in it (`MainRootView`). Full-size content, hidden title,
/// traffic lights over the content. 1180×780 by default (DESIGN-v2 §7.2), min 980×640.
@MainActor
enum MainWindow {
    private(set) static weak var window: NSWindow?
    static let defaultSize = NSSize(width: 1180, height: 780)

    /// The main window. With `autosave` (the app's one main window) it is created once and reused, so the
    /// launch animation can prepare it (to know its frame) before AppDelegate shows it.
    /// `editorOnly` hosts the bare editor (editor snapshots).
    static func make(autosave: Bool = true, editorOnly: Bool = false) -> NSWindow {
        if autosave, let w = window { return w }
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: defaultSize),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Halo"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        w.backgroundColor = HaloColor.canvasNS
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 980, height: 640)
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.tabbingMode = .disallowed
        if editorOnly {
            let host = NSHostingView(rootView: EditorView().environmentObject(AppModel.shared))
            host.sizingOptions = [.minSize]
            w.contentView = host
        } else {
            ReadingProgress.shared.install()
            _ = MainNavigation.shared
            let host = NSHostingView(rootView: MainRootView().environmentObject(AppModel.shared))
            host.sizingOptions = [.minSize]
            // Let the editor's SwiftUI `.toolbar` (if it adds one) become the window's real toolbar.
            host.sceneBridgingOptions = [.toolbars]
            w.contentView = host
        }
        w.setContentSize(defaultSize)
        w.center()
        if autosave {
            w.setFrameAutosaveName("HaloMainWindow")
            window = w
        }
        return w
    }
}

// MARK: - Snapshots

/// `--snapshot-editor=DIR`: renders the real main window (light + dark) in several states to PNGs with
/// `cacheDisplay`, which (unlike ImageRenderer) draws AppKit-hosted views such as the manuscript NSTextView.
/// Swaps sample scripts into the model in memory only, restores everything, and exits without saving.
@MainActor
enum EditorSnapshots {
    static var requested: Bool { CommandLine.arguments.contains { $0.hasPrefix("--snapshot-editor=") } }

    static func runIfRequested() {
        HomeSnapshots.runIfRequested()   // [Home] --snapshot-home=DIR
        LaunchSnapshots.runIfRequested() // [Launch] --snapshot-launch=DIR
        guard let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot-editor=") }) else { return }
        let dir = URL(fileURLWithPath: String(arg.dropFirst("--snapshot-editor=".count)), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task { @MainActor in await run(dir) }
    }

    static let samples: [ScriptDocument] = [
        ScriptDocument(title: "Welcome to Halo", body: ScriptDocument.welcome.body, updatedAt: Date().addingTimeInterval(-86400 * 3)),
        ScriptDocument(title: "Investor call — opener", body: String(repeating: "We started Halo because every speaker we know reads off a second screen and looks away from the room. ", count: 20),
                       updatedAt: Date().addingTimeInterval(-7200)),
        ScriptDocument(title: "Q3 product update", body: """
        Good morning, everyone. Thanks for making the time today — I know Thursdays are full.

        [smile — slide 1]

        Over the next ten minutes I’ll show you what we built this quarter, what we learned along the way, and the one decision we need from you before Friday.

        Signups doubled after the redesign. Not a typo: doubled. And most of that came in the two weeks after we cut onboarding from five screens to one.

        [pause — let the number land]

        Which brings me to what surprised us.

        We expected the new pricing page to do the heavy lifting. It didn’t. The people who stayed were the ones who wrote a first script in under a minute, and almost all of them pasted something they already had.
        """, updatedAt: Date().addingTimeInterval(-120)),
        ScriptDocument(title: "All-hands talking points", body: """
        - Welcome, and why this quarter mattered
        - Launch numbers: signups doubled after the redesign
        - What surprised us about onboarding drop-off
        - Hiring plan for the platform team
        - Customer story: the keynote that ran 4 minutes short
        - The decision we need from you by Friday
        """, mode: .points, updatedAt: Date().addingTimeInterval(-3600 * 5)),
        ScriptDocument(title: "", body: "", updatedAt: Date().addingTimeInterval(-30)),
    ]

    private static func run(_ dir: URL) async {
        let model = AppModel.shared
        let savedDocs = model.documents, savedSel = model.selectedID, savedSettings = model.settings
        ScriptNotes.shared.ephemeral = true
        for w in NSApp.windows where w.isVisible { w.orderOut(nil) }
        model.documents = samples
        ScriptNotes.shared[samples[2].id] = "For the leadership sync · Thursday"

        let w = MainWindow.make(autosave: false, editorOnly: true)
        w.setContentSize(NSSize(width: 1120, height: 680))
        w.center()
        w.orderFront(nil)

        func shot(_ name: String, select: Int?, docs: [ScriptDocument]? = nil) async {
            if let docs { model.documents = docs }
            model.selectedID = select.map { model.documents[$0].id }
            for scheme in ["light", "dark"] {
                w.appearance = NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
                try? await Task.sleep(for: .milliseconds(700))
                capture(w, to: dir.appendingPathComponent("editor-\(name)-\(scheme).png"))
            }
        }

        await shot("script", select: 2)
        await shot("points", select: 3)
        await shot("empty-script", select: 4)
        await shot("no-selection", select: nil)
        await shot("empty-library", select: nil, docs: [])

        // Live states. Manual follow so no microphone is opened; the prompter shows briefly.
        model.documents = samples
        model.settings.followMode = .manual
        model.selectedID = samples[2].id
        model.start(samples[2])
        model.jump(toWord: 30)
        try? await Task.sleep(for: .seconds(2.2))
        await shot("live", select: 2)
        model.selectedID = samples[3].id
        model.start(samples[3])
        model.markPoint(0); model.markPoint(1); model.markPoint(3)
        try? await Task.sleep(for: .seconds(1.2))
        await shot("live-points", select: 3)
        w.setContentSize(NSSize(width: 980, height: 640))
        await shot("live-points-narrow", select: 3)

        // Restore without saving anything the user would see.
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
