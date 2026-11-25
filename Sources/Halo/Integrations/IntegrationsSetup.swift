import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Entry point: AppDelegate calls `HaloIntegrations.register()` once before `Integrations.didLaunch()`.
@MainActor
enum HaloIntegrations {
    static func register() {
        Integrations.launchHooks.append {
            GlobalHotkeys.shared.install()
            CommandLineHooks.handle(CommandLine.arguments)
        }
    }
}

/// Small shared UI helpers.
@MainActor
enum IntegrationUI {
    static func alert(_ title: String, _ text: String) {
        if CommandLineHooks.isHeadless { print("\(title): \(text)"); return }
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate()
        a.runModal()
    }

    /// NSOpenPanel for any importable file; each picked file becomes a new script.
    static func showImportPanel() {
        let panel = NSOpenPanel()
        panel.title = "Import Script"
        panel.prompt = "Import"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = ScriptImporter.allowedContentTypes
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task { for u in urls { await ScriptImporter.importAsNewScript(u) } }
    }

    /// Handles file drops on the editor. Returns true if any file was accepted.
    static func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        for p in fileProviders {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    guard ScriptImporter.supportedExtensions.contains(url.pathExtension.lowercased()) else {
                        alert("Can't import \(url.lastPathComponent)",
                              "Halo imports text, Markdown, Word, RTF, OpenDocument, HTML, PDF, PowerPoint (.pptx) and Keynote files.")
                        return
                    }
                    await ScriptImporter.importAsNewScript(url)
                }
            }
        }
        return true
    }
}

// MARK: - Menu items

/// Adds integration items to the status-bar menu and the main menu bar.
@MainActor
final class IntegrationMenu: NSObject, NSMenuDelegate {
    static let shared = IntegrationMenu()

    private weak var followItem: NSMenuItem?
    private weak var followStatusItem: NSMenuItem?

    /// Status-bar menu items.
    func addItems(to menu: NSMenu) {
        let follow = NSMenuItem(title: "Follow My Slides", action: #selector(toggleFollow), keyEquivalent: "")
        follow.target = self
        menu.addItem(follow)
        followItem = follow
        let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        status.isEnabled = false
        status.isHidden = true
        menu.addItem(status)
        followStatusItem = status
        menu.addItem(item("Import Script…", #selector(importScript)))
        let deck = NSMenuItem(title: "Import Slide Notes", action: nil, keyEquivalent: "")
        let deckMenu = NSMenu()
        deckMenu.addItem(item("From Open Keynote Presentation", #selector(importKeynote)))
        deckMenu.addItem(item("From Open PowerPoint Presentation", #selector(importPowerPoint)))
        deck.submenu = deckMenu
        menu.addItem(deck)
        menu.addItem(item("Am I Hidden? Run Self-Test", #selector(selfTest)))
        let keys = NSMenuItem(title: "Global Shortcuts", action: nil, keyEquivalent: "")
        let keysMenu = NSMenu()
        for a in HotkeyAction.allCases {
            let i = NSMenuItem(title: "\(HotkeyStore.binding(for: a)?.display ?? "—")   \(a.label)", action: nil, keyEquivalent: "")
            i.isEnabled = false
            keysMenu.addItem(i)
        }
        keys.submenu = keysMenu
        menu.addItem(keys)
        menu.delegate = self
    }

    /// Main menu: a File menu with Import (⌘O) and a "Slides" section.
    func installMainMenu(_ main: NSMenu) {
        let fileItem = NSMenuItem()
        let file = NSMenu(title: "File")
        file.addItem(item("New Script", #selector(newScript), key: "n"))
        file.addItem(item("Import Script…", #selector(importScript), key: "o"))
        file.addItem(.separator())
        file.addItem(item("Import Notes from Keynote", #selector(importKeynote)))
        file.addItem(item("Import Notes from PowerPoint", #selector(importPowerPoint)))
        file.addItem(.separator())
        let f = item("Follow My Slides", #selector(toggleFollow), key: "f")
        f.keyEquivalentModifierMask = [.command, .shift]
        file.addItem(f)
        file.addItem(item("Am I Hidden? Run Self-Test", #selector(selfTest)))
        file.delegate = self
        fileItem.submenu = file
        main.insertItem(fileItem, at: min(1, main.numberOfItems))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let sync = SlideSync.shared
        for i in menu.items where i.action == #selector(toggleFollow) { i.state = sync.isFollowing ? .on : .off }
        followStatusItem?.title = sync.status
        followStatusItem?.isHidden = !sync.isFollowing
    }

    @objc func toggleFollow() { SlideSync.shared.toggle() }
    @objc func importScript() { IntegrationUI.showImportPanel() }
    @objc func importKeynote() { Task { await SlideSync.shared.importOpenDeck(from: .keynote) } }
    @objc func importPowerPoint() { Task { await SlideSync.shared.importOpenDeck(from: .powerpoint) } }
    @objc func selfTest() { InvisibilityCheck.runAndPresent() }
    @objc func newScript() { AppModel.shared.newDocument() }
}

// MARK: - Editor controls

/// Toolbar controls for the editor: Import, Follow-my-slides toggle, self-test.
struct IntegrationToolbarButtons: View {
    @ObservedObject var sync = SlideSync.shared

    var body: some View {
        Button { IntegrationUI.showImportPanel() } label: { Label("Import", systemImage: "square.and.arrow.down") }
            .help("Import a script from a text, Markdown, Word, PDF, PowerPoint or Keynote file")
        Toggle(isOn: Binding(get: { sync.isFollowing }, set: { $0 ? sync.start() : sync.stop() })) {
            Label("Follow My Slides", systemImage: "rectangle.on.rectangle.angled")
        }
        .help(sync.isFollowing ? sync.status : "Follow my slides: show the current Keynote/PowerPoint slide's presenter notes")
        Button { InvisibilityCheck.runAndPresent() } label: { Label("Am I Hidden?", systemImage: "eye.slash") }
            .help("Check that the prompter is hidden from screen sharing on this Mac")
    }
}

/// One-line status shown under the editor while following slides.
struct SlideSyncStatusView: View {
    @ObservedObject var sync = SlideSync.shared

    var body: some View {
        if sync.isFollowing {
            HStack(spacing: 6) {
                Image(systemName: sync.currentSlide == nil ? "rectangle.on.rectangle.slash" : "rectangle.on.rectangle.angled")
                Text(sync.status).lineLimit(1)
                Spacer()
                Button("Stop following") { sync.stop() }.buttonStyle(.link)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}
