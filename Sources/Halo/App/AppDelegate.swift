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
        HaloTips.configure() // [Tour] TipKit (before the main window exists): the settings tip the second time Home opens
        LaunchSequence.run { [weak self] in self?.showEditor() } // [Launch] opening animation, then the main window (Home)
        HaloIntegrations.register() // [Integrations] hotkeys, CLI flags (--self-test, --integration-checks, --import)
        Integrations.didLaunch()
        LaunchSequence.afterLaunch { HaloLaunch.didFinishLaunching() } // onboarding etc. after the opening animation
        TourController.shared.install() // [Tour] the first-run tour after the first launch; Help ▸ Replay tour
        TourSnapshots.runIfRequested() // [Tour] --snapshot-tour=DIR renders the tour's steps
        EditorRenders.runIfRequested() // [Editor] --snapshot-editor=DIR renders the editor in light/dark states
        HomeSnapshots.runIfRequested() // [Home] --snapshot-home=DIR renders Home in light/dark states
        LaunchSnapshots.runIfRequested() // [Launch] --snapshot-launch=DIR renders launch frames
        DemoRecorder.runIfRequested() // --demo --record-demo=DIR renders the live prompter to frames for the README
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showEditor(); return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.saveDocuments()
        AppModel.shared.store.waitForWrites()
    }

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

    /// ⌘↩: go live with the selected script, or start over while live.
    @objc func goLiveOrRestart() {
        let m = AppModel.shared
        m.isLive ? m.restart() : m.goLiveWithSelection()
    }

    @objc func stopLive() { AppModel.shared.stop() }
    /// Kept for older callers; same as Stop.
    @objc func cut() { AppModel.shared.stop() }

    @objc func newScript() {
        showEditor()
        ScriptActions.newScript()
    }

    @objc func newTalkingPoints() {
        showEditor()
        ScriptActions.newScript(mode: .points)
    }

    @objc func importScript() { IntegrationUI.showImportPanel() }
    @objc func importKeynote() { Task { await SlideSync.shared.importOpenDeck(from: .keynote) } }
    @objc func importPowerPoint() { Task { await SlideSync.shared.importOpenDeck(from: .powerpoint) } }
    @objc func toggleSlides() { SlideSync.shared.toggle() }
    @objc func checkHidden() { showEditor(); HiddenCheck.shared.run() }
    @objc func findScript() { showEditor(); EditorState.shared.focusSearch = true }
    @objc func calibrate() { OverlayController.shared.beginCalibration() }
    @objc func lastReport() { RehearsalReportWindow.showLast() }
    @objc func welcome() { OnboardingWindow.show() }
    @objc func replayTour() { TourController.shared.start() }
    @objc func setFollow(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let m = FollowMode(rawValue: raw) else { return }
        AppModel.shared.settings.followMode = m
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let m = AppModel.shared
        switch item.action {
        case #selector(goLiveOrRestart):
            item.title = m.isLive ? "Start over" : "Go live"
            return m.isLive || (m.selectedDocument.map { !ScriptStats($0, wpm: m.deskWPM).isEmpty } ?? false)
        case #selector(stopLive), #selector(cut): return m.isLive
        case #selector(setFollow(_:)):
            item.state = (item.representedObject as? String) == m.settings.followMode.rawValue ? .on : .off
            return true
        case #selector(toggleSlides):
            item.state = SlideSync.shared.isFollowing ? .on : .off
            return true
        default: return true
        }
    }

    // MARK: Menus

    private func setUpMenuBar() {
        StatusMenuController.shared.install()
    }

    private func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ key: String = "",
                     _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let i = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.target = target ?? (action.map { responds(to: $0) } == true ? self : nil)
        return i
    }

    /// The main menu, in sentence case like the rest of Halo (DESIGN-v2 §3.3).
    private func setUpMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem(); main.addItem(appItem)
        let app = NSMenu()
        _ = add(app, "About Halo", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), target: NSApp)
        app.addItem(.separator())
        _ = add(app, "Settings…", #selector(showSettings), ",")
        _ = add(app, "Show the introduction", #selector(welcome))
        app.addItem(.separator())
        _ = add(app, "Hide Halo", #selector(NSApplication.hide(_:)), "h", target: NSApp)
        _ = add(app, "Hide others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option], target: NSApp)
        _ = add(app, "Show all", #selector(NSApplication.unhideAllApplications(_:)), target: NSApp)
        app.addItem(.separator())
        _ = add(app, "Quit Halo", #selector(NSApplication.terminate(_:)), "q", target: NSApp)
        appItem.submenu = app

        let fileItem = NSMenuItem(); main.addItem(fileItem)
        let file = NSMenu(title: "File")
        _ = add(file, "New script", #selector(newScript), "n")
        _ = add(file, "New talking points", #selector(newTalkingPoints), "n", [.command, .shift])
        _ = add(file, "Import…", #selector(importScript), "o")
        let notes = file.addItem(withTitle: "Import notes from", action: nil, keyEquivalent: "")
        let notesMenu = NSMenu()
        _ = add(notesMenu, "Keynote", #selector(importKeynote))
        _ = add(notesMenu, "PowerPoint", #selector(importPowerPoint))
        notes.submenu = notesMenu
        file.addItem(.separator())
        let close = file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        close.target = nil
        fileItem.submenu = file

        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select all", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        let findItem = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
        let find = NSMenu(title: "Find")
        for (title, key, mods, action) in [("Find…", "f", NSEvent.ModifierFlags.command, NSTextFinder.Action.showFindInterface),
                                           ("Find and replace…", "f", [.command, .option], .showReplaceInterface),
                                           ("Find next", "g", .command, .nextMatch),
                                           ("Find previous", "g", [.command, .shift], .previousMatch),
                                           ("Use selection for find", "e", .command, .setSearchString)] {
            let i = find.addItem(withTitle: title, action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.tag = action.rawValue
        }
        find.addItem(.separator())
        _ = add(find, "Search scripts", #selector(findScript), "f", [.command, .control])
        findItem.submenu = find
        edit.addItem(findItem)
        edit.addItem(.separator())
        let spelling = NSMenuItem(title: "Spelling", action: nil, keyEquivalent: "")
        let spellMenu = NSMenu(title: "Spelling")
        spellMenu.addItem(withTitle: "Check spelling while typing", action: #selector(NSTextView.toggleContinuousSpellChecking(_:)), keyEquivalent: "")
        spellMenu.addItem(withTitle: "Show spelling and grammar", action: #selector(NSText.showGuessPanel(_:)), keyEquivalent: ":")
        spelling.submenu = spellMenu
        edit.addItem(spelling)
        editItem.submenu = edit

        // Prompter: going live and how the prompter moves.
        let prompterItem = NSMenuItem(); main.addItem(prompterItem)
        let prompter = NSMenu(title: "Prompter")
        _ = add(prompter, "Go live", #selector(goLiveOrRestart), "\r")
        _ = add(prompter, "Stop", #selector(stopLive), ".")
        prompter.addItem(.separator())
        for m in FollowMode.allCases {
            let title = m == .voice ? "Follow voice" : (m == .autoScroll ? "Steady scroll" : "Manual")
            let i = add(prompter, title, #selector(setFollow(_:)))
            i.representedObject = m.rawValue
        }
        _ = add(prompter, "Follow slides", #selector(toggleSlides), "f", [.command, .shift])
        prompter.addItem(.separator())
        _ = add(prompter, "Adjust position…", #selector(calibrate))
        _ = add(prompter, "Check if Halo is hidden", #selector(checkHidden))
        _ = add(prompter, "Last rehearsal", #selector(lastReport))
        prompterItem.submenu = prompter

        let windowItem = NSMenuItem(); main.addItem(windowItem)
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.miniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        win.addItem(.separator())
        _ = add(win, "Halo", #selector(showEditor), "0")
        windowItem.submenu = win
        // [Integrations] Import, slide notes and Follow slides now live in File and Prompter above
        // (IntegrationMenu.installMainMenu is no longer called; its items were title case and duplicated these).
        NSApp.windowsMenu = win

        let helpItem = NSMenuItem(); main.addItem(helpItem)
        let help = NSMenu(title: "Help")
        _ = add(help, "Replay tour", #selector(replayTour))
        helpItem.submenu = help
        NSApp.helpMenu = help
        NSApp.mainMenu = main
    }
}

/// Hook point for integrations (hotkeys, slide sync, …) to register themselves at launch.
@MainActor
enum Integrations {
    static var launchHooks: [() -> Void] = []
    static func didLaunch() { launchHooks.forEach { $0() } }
}
