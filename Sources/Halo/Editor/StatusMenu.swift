import AppKit
import Combine
import SwiftUI
import HaloCore

/// The menu-bar menu, per DESIGN.md §10.5: a live header (tally, script, elapsed) while on air, the
/// transport, recent scripts with run times, slides, the share check, and the utility windows.
/// Rebuilt each time it opens, so every title is current.
@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    static let shared = StatusMenuController()

    private var item: NSStatusItem?
    private var bag: Set<AnyCancellable> = []

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.icon(live: false)
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        self.item = item
        AppModel.shared.$isLive.removeDuplicates().sink { [weak self] live in
            self?.item?.button?.image = Self.icon(live: live)
        }.store(in: &bag)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let model = AppModel.shared

        if model.isLive {
            let header = NSMenuItem()
            let host = NSHostingView(rootView: LiveMenuHeader(title: model.liveDocument?.title ?? "Live",
                                                              start: Date().addingTimeInterval(-model.elapsed)))
            host.frame = NSRect(x: 0, y: 0, width: 280, height: 46)
            header.view = host
            menu.addItem(header)
            menu.addItem(.separator())
            menu.addItem(action("Cut", #selector(cut), key: "."))
            menu.addItem(action("From the top", #selector(fromTheTop), key: "\r"))
        } else {
            let go = action("Go live", #selector(goLive), key: "\r")
            go.isEnabled = model.selectedDocument.map { !ScriptStats($0, wpm: model.deskWPM).isEmpty } ?? false
            menu.addItem(go)
        }
        menu.addItem(.separator())

        // Recent scripts.
        if !model.documents.isEmpty {
            menu.addItem(NSMenuItem.sectionHeader(title: "Recent scripts"))
            for doc in model.documents.sorted(by: { $0.updatedAt > $1.updatedAt }).prefix(5) {
                let i = NSMenuItem(title: "", action: #selector(openScript(_:)), keyEquivalent: "")
                i.target = self
                i.representedObject = doc.id
                i.attributedTitle = Self.scriptTitle(doc, wpm: model.deskWPM, live: model.isLive(doc.id))
                i.state = doc.id == model.selectedID ? .on : .off
                menu.addItem(i)
            }
        }
        menu.addItem(action("Scripts…", #selector(openDesk), key: "0"))
        menu.addItem(.separator())

        let sync = SlideSync.shared
        let follow = action("Follow my slides", #selector(toggleFollow))
        follow.state = sync.isFollowing ? .on : .off
        menu.addItem(follow)
        if sync.isFollowing {
            let s = NSMenuItem(title: sync.status, action: nil, keyEquivalent: "")
            s.isEnabled = false
            s.indentationLevel = 1
            menu.addItem(s)
        }
        menu.addItem(action("Import…", #selector(importScript)))
        let notes = NSMenuItem(title: "Pull notes from", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.addItem(action("Keynote", #selector(importKeynote)))
        sub.addItem(action("PowerPoint", #selector(importPowerPoint)))
        notes.submenu = sub
        menu.addItem(notes)
        menu.addItem(action("Am I hidden?", #selector(selfTest)))
        menu.addItem(.separator())

        menu.addItem(action("Calibrate position…", #selector(calibrate)))
        menu.addItem(action("Last rehearsal report", #selector(lastReport)))
        menu.addItem(action("Welcome tour…", #selector(welcome)))
        let keys = NSMenuItem(title: "Shortcuts", action: nil, keyEquivalent: "")
        let keysMenu = NSMenu()
        for a in HotkeyAction.allCases {
            let i = NSMenuItem(title: a.label, action: nil, keyEquivalent: "")
            i.attributedTitle = Self.tabbed(a.label, HotkeyStore.binding(for: a)?.display ?? "—")
            i.isEnabled = false
            keysMenu.addItem(i)
        }
        keys.submenu = keysMenu
        menu.addItem(keys)
        menu.addItem(.separator())
        let settings = action("Settings…", #selector(settings), key: ",")
        menu.addItem(settings)
        menu.addItem(withTitle: "Quit Halo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    private func action(_ title: String, _ sel: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        return i
    }

    // MARK: Titles

    private static func scriptTitle(_ doc: ScriptDocument, wpm: Double, live: Bool) -> NSAttributedString {
        let stats = ScriptStats(doc, wpm: wpm)
        let s = NSMutableAttributedString()
        if live {
            s.append(NSAttributedString(string: "● ", attributes: [.foregroundColor: HaloColor.dynamicNS(light: 0xE0321C, dark: 0xFF4632),
                                                                   .font: NSFont.menuFont(ofSize: 0)]))
        }
        let title = doc.title.isEmpty ? "Untitled" : doc.title
        s.append(tabbed(title.count > 34 ? String(title.prefix(33)) + "…" : title,
                        doc.mode == .points ? "\(stats.points) pts" : stats.runTime))
        return s
    }

    /// Label on the left, mono value right-aligned at a tab stop.
    private static func tabbed(_ label: String, _ value: String) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.tabStops = [NSTextTab(textAlignment: .right, location: 250)]
        let s = NSMutableAttributedString(string: label, attributes: [.font: NSFont.menuFont(ofSize: 0), .paragraphStyle: p])
        s.append(NSAttributedString(string: "\t" + value, attributes: [
            .font: HaloType.nsMono(11.5), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: p]))
        return s
    }

    /// Ring-and-lens template image; while live the ring fills in (template images can't be red).
    static func icon(live: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            NSColor.black.set()
            let ringRect = r.insetBy(dx: 2.6, dy: 2.6)
            let lens = NSRect(x: r.midX - 2.4, y: r.midY - 2.4, width: 4.8, height: 4.8)
            if live {
                let p = NSBezierPath(ovalIn: ringRect.insetBy(dx: -0.9, dy: -0.9))
                p.append(NSBezierPath(ovalIn: lens.insetBy(dx: -1.4, dy: -1.4)))
                p.windingRule = .evenOdd
                p.fill()
                NSBezierPath(ovalIn: lens.insetBy(dx: 0.6, dy: 0.6)).fill()
            } else {
                let ring = NSBezierPath(ovalIn: ringRect)
                ring.lineWidth = 1.9
                ring.stroke()
                NSBezierPath(ovalIn: lens).fill()
            }
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = live ? "Halo, live" : "Halo"
        return img
    }

    // MARK: Actions

    @objc func goLive() { AppModel.shared.goLiveWithSelection() }
    @objc func cut() { AppModel.shared.stop() }
    @objc func fromTheTop() { AppModel.shared.restart() }
    @objc func openDesk() { (NSApp.delegate as? AppDelegate)?.showEditor() }
    @objc func openScript(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        AppModel.shared.selectedID = id
        openDesk()
    }
    @objc func toggleFollow() { SlideSync.shared.toggle() }
    @objc func importScript() { IntegrationUI.showImportPanel() }
    @objc func importKeynote() { Task { await SlideSync.shared.importOpenDeck(from: .keynote) } }
    @objc func importPowerPoint() { Task { await SlideSync.shared.importOpenDeck(from: .powerpoint) } }
    @objc func selfTest() {
        if let w = MainWindow.window, w.isVisible {
            openDesk()
            HiddenCheck.shared.run(from: .header)
        } else {
            InvisibilityCheck.runAndPresent()
        }
    }
    @objc func calibrate() { OverlayController.shared.beginCalibration() }
    @objc func lastReport() { RehearsalReportWindow.showLast() }
    @objc func welcome() { OnboardingWindow.show() }
    @objc func settings() { (NSApp.delegate as? AppDelegate)?.showSettings() }
}

/// Live header row: lit tally, ON AIR, the script, and an elapsed timecode that keeps running while the
/// menu is open (menu tracking pauses default-mode timers, so it keeps its own clock).
private struct LiveMenuHeader: View {
    let title: String
    let start: Date

    var body: some View {
        HStack(spacing: 10) {
            TallyLight(isLive: true, size: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text("ON AIR").font(HaloType.mono(10, .semibold)).tracking(1.4).foregroundStyle(HaloColor.tally)
                Text(title.isEmpty ? "Untitled" : title).font(HaloType.ui(13, .medium)).lineLimit(1)
            }
            Spacer(minLength: 8)
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(HaloFormat.timecode(ctx.date.timeIntervalSince(start)))
                    .font(HaloType.mono(12, .medium)).foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 14)
        .frame(width: 280, height: 46)
    }
}
