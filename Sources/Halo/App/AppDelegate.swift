import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var editorWindow: NSWindow?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        HaloDesign.launch() // [Design] register bundled fonts; --design-snapshot=DIR renders the design board
        _ = OverlayController.shared
        setUpMenuBar()
        setUpMainMenu()
        LaunchSequence.run { [weak self] in self?.showEditor() } // [Launch] opening animation, then the main window (Home)
        HaloIntegrations.register() // [Integrations] hotkeys, CLI flags (--self-test, --integration-checks, --import)
        Integrations.didLaunch()
        HaloLaunch.didFinishLaunching()
        EditorSnapshots.runIfRequested() // [Editor] --snapshot-editor=DIR renders the script desk in light/dark states
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showEditor(); return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) { AppModel.shared.saveDocuments() }

    // MARK: Windows

    @objc func showEditor() {
        if editorWindow == nil { editorWindow = MainWindow.make() }
        NSApp.activate()
        editorWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func showSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 560),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "Halo Settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView().environmentObject(AppModel.shared))
            w.center()
            settingsWindow = w
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func toggleLive() {
        let m = AppModel.shared
        m.isLive ? m.stop() : m.goLiveWithSelection()
    }

    /// ⌘↩: go live with the selected script, or "from the top" while live.
    @objc func goLiveOrRestart() {
        let m = AppModel.shared
        m.isLive ? m.restart() : m.goLiveWithSelection()
    }

    @objc func cut() { AppModel.shared.stop() }

    @objc func newScript() {
        showEditor()
        AppModel.shared.newDocument(title: "")
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let m = AppModel.shared
        switch item.action {
        case #selector(goLiveOrRestart):
            item.title = m.isLive ? "From the top" : "Go live"
            return m.isLive || (m.selectedDocument.map { !ScriptStats($0, wpm: m.deskWPM).isEmpty } ?? false)
        case #selector(cut): return m.isLive
        default: return true
        }
    }

    // MARK: Menus

    private func setUpMenuBar() {
        StatusMenuController.shared.install()
    }

    private func setUpMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Halo", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settings = appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Halo", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Halo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        let findItem = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
        let find = NSMenu(title: "Find")
        for (title, key, mods, action) in [("Find…", "f", NSEvent.ModifierFlags.command, NSTextFinder.Action.showFindInterface),
                                           ("Find and Replace…", "f", [.command, .option], .showReplaceInterface),
                                           ("Find Next", "g", .command, .nextMatch),
                                           ("Find Previous", "g", [.command, .shift], .previousMatch),
                                           ("Use Selection for Find", "e", .command, .setSearchString)] {
            let i = find.addItem(withTitle: title, action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.tag = action.rawValue
        }
        findItem.submenu = find
        edit.addItem(findItem)
        editItem.submenu = edit

        // Show: the transport, with the same keys the console bar advertises.
        let showItem = NSMenuItem(); main.addItem(showItem)
        let show = NSMenu(title: "Show")
        let go = show.addItem(withTitle: "Go live", action: #selector(goLiveOrRestart), keyEquivalent: "\r")
        go.target = self
        let cut = show.addItem(withTitle: "Cut", action: #selector(cut), keyEquivalent: ".")
        cut.target = self
        show.addItem(.separator())
        let desk = show.addItem(withTitle: "Scripts", action: #selector(showEditor), keyEquivalent: "0")
        desk.target = self
        show.autoenablesItems = true
        showItem.submenu = show

        let windowItem = NSMenuItem(); main.addItem(windowItem)
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.miniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = win
        IntegrationMenu.shared.installMainMenu(main) // [Integrations] File menu: Import (⌘O), slide notes, self-test
        NSApp.windowsMenu = win
        NSApp.mainMenu = main
    }
}

/// Hook point for integrations (hotkeys, slide sync, …) to register themselves at launch.
@MainActor
enum Integrations {
    static var launchHooks: [() -> Void] = []
    static func didLaunch() { launchHooks.forEach { $0() } }
}
