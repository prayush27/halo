import AppKit
import HaloCore

/// Launch wiring for Practice on camera: the session observer, the Prompter menu items, the snapshot flag.
@MainActor
enum Practice {
    private static let target = MenuTarget()

    static func didFinishLaunching() {
        PracticeSession.shared.register()
        installMenu()
        PracticeSnapshots.runIfRequested()
    }

    /// Prompter › Practice on camera (⌥⌘↩) under Go live, and Watch last practice beside Last rehearsal.
    private static func installMenu() {
        guard let prompter = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "Prompter" })?.submenu else { return }
        let practice = NSMenuItem(title: "Practice on camera", action: #selector(MenuTarget.practice), keyEquivalent: "\r")
        practice.keyEquivalentModifierMask = [.command, .option]
        practice.target = target
        let goLive = prompter.items.firstIndex { $0.keyEquivalent == "\r" } ?? 0
        prompter.insertItem(practice, at: min(prompter.numberOfItems, goLive + 1))

        let watch = NSMenuItem(title: "Watch last practice", action: #selector(MenuTarget.watch), keyEquivalent: "")
        watch.target = target
        let report = prompter.items.firstIndex { $0.title == "Last rehearsal" }.map { $0 + 1 } ?? prompter.numberOfItems
        prompter.insertItem(watch, at: report)
    }

    /// Practice on camera with the selected script.
    static func practiceSelection() {
        guard let doc = AppModel.shared.selectedDocument else { return }
        PracticeSession.shared.start(doc)
    }

    @MainActor
    final class MenuTarget: NSObject, NSMenuItemValidation {
        @objc func practice() { Practice.practiceSelection() }
        @objc func watch() {
            let lib = PracticeLibrary.shared
            let take = AppModel.shared.selectedID.flatMap { lib.latest(for: $0) } ?? lib.takes.first { $0.movieExists }
            if let take { PracticePlaybackWindow.show(take) }
        }

        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            let m = AppModel.shared
            switch item.action {
            case #selector(practice):
                return !m.isLive && (m.selectedDocument.map { !ScriptStats($0, wpm: m.deskWPM).isEmpty } ?? false)
            case #selector(watch):
                return PracticeLibrary.shared.takes.contains { $0.movieExists }
            default: return true
            }
        }
    }
}
