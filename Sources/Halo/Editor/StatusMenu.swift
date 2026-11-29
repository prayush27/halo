import AppKit
import Combine
import SwiftUI
import HaloCore

/// The menu bar menu (DESIGN-v2 §7.7): native items with SF Symbols, sentence case, no custom header.
///
///     ◉ Q3 product update        0:41      (while live: lit ring, script, elapsed)
///     Stop                         ⌘.
///     Start over                   ⌘↩
///     ───
///     Go live with “Q3 product update”  ⌘↩  (when not live)
///     Recent ▸                     (5 scripts, run time on the right)
///     Follow ▸                     Voice · Steady scroll · Manual
///     Follow slides
///     ───
///     Hidden from screen share ✓
///     Open Halo                    ⌘0
///     Settings…                    ⌘,
///     Quit Halo                    ⌘Q
///
/// Rebuilt each time it opens, so every title is current. The live row's clock keeps ticking while the menu
/// is open (menu tracking runs the run loop in event-tracking mode, so the timer is added for that mode).
@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    static let shared = StatusMenuController()

    private var item: NSStatusItem?
    private var bag: Set<AnyCancellable> = []
    private weak var liveRow: NSMenuItem?
    private var clock: Timer?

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
            let live = NSMenuItem(title: "", action: #selector(openHalo), keyEquivalent: "")
            live.target = self
            live.image = Self.ring(lit: true, size: 14)
            live.attributedTitle = Self.liveTitle(model)
            live.toolTip = "Open Halo"
            menu.addItem(live)
            liveRow = live
            menu.addItem(action("Stop", #selector(stop), key: ".", symbol: "stop.fill"))
            menu.addItem(action("Start over", #selector(startOver), key: "\r", symbol: "arrow.counterclockwise"))
        } else if let doc = model.selectedDocument {
            let name = doc.title.isEmpty ? "Untitled" : doc.title
            let go = action("Go live with “\(Self.clip(name, 30))”", #selector(goLive), key: "\r")
            go.image = Self.ring(lit: false, size: 14)
            go.isEnabled = !ScriptStats(doc, wpm: model.deskWPM).isEmpty
            menu.addItem(go)
        } else {
            let go = action("Go live", #selector(goLive), key: "\r")
            go.image = Self.ring(lit: false, size: 14)
            go.isEnabled = false
            menu.addItem(go)
        }
        menu.addItem(.separator())

        // Recent scripts.
        let recent = NSMenuItem(title: "Recent", action: nil, keyEquivalent: "")
        recent.image = Self.symbol("clock")
        let recentMenu = NSMenu()
        recentMenu.autoenablesItems = false
        for doc in model.documents.sorted(by: { $0.updatedAt > $1.updatedAt }).prefix(5) {
            let i = NSMenuItem(title: "", action: #selector(openScript(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = doc.id
            i.attributedTitle = Self.tabbed(Self.clip(doc.title.isEmpty ? "Untitled" : doc.title, 34),
                                            ScriptStats(doc, wpm: model.deskWPM).runTime)
            i.state = model.isLive(doc.id) ? .on : .off
            if model.isLive(doc.id) { i.onStateImage = Self.ring(lit: true, size: 10) }
            recentMenu.addItem(i)
        }
        if recentMenu.items.isEmpty {
            let none = NSMenuItem(title: "No scripts yet", action: nil, keyEquivalent: "")
            none.isEnabled = false
            recentMenu.addItem(none)
        }
        recent.submenu = recentMenu
        menu.addItem(recent)

        // Follow mode.
        let follow = NSMenuItem(title: "Follow", action: nil, keyEquivalent: "")
        follow.image = Self.symbol("waveform")
        let followMenu = NSMenu()
        followMenu.autoenablesItems = false
        for m in FollowMode.allCases {
            let i = action(m == .voice ? "Voice" : (m == .autoScroll ? "Steady scroll" : "Manual"), #selector(setFollow(_:)))
            i.representedObject = m.rawValue
            i.state = model.settings.followMode == m ? .on : .off
            followMenu.addItem(i)
        }
        follow.submenu = followMenu
        menu.addItem(follow)

        let sync = SlideSync.shared
        let slides = action("Follow slides", #selector(toggleSlides), symbol: "play.rectangle")
        slides.state = sync.isFollowing ? .on : .off
        menu.addItem(slides)
        if sync.isFollowing {
            let s = NSMenuItem(title: Self.slideLine(sync), action: nil, keyEquivalent: "")
            s.isEnabled = false
            s.indentationLevel = 1
            menu.addItem(s)
        }
        menu.addItem(action("Import…", #selector(importScript), symbol: "square.and.arrow.down"))
        menu.addItem(.separator())

        let check = HiddenCheck.shared
        let hidden = action(check.footerText, #selector(checkHidden), symbol: check.footerSymbol)
        hidden.state = check.state == .hidden ? .on : .off
        hidden.toolTip = "Check again"
        menu.addItem(hidden)
        menu.addItem(action("Open Halo", #selector(openHalo), key: "0"))
        menu.addItem(action("Settings…", #selector(settings), key: ","))
        menu.addItem(withTitle: "Quit Halo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    func menuWillOpen(_ menu: NSMenu) {
        clock?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let row = self.liveRow, AppModel.shared.isLive else { return }
                row.attributedTitle = Self.liveTitle(AppModel.shared)
            }
        }
        RunLoop.main.add(t, forMode: .eventTracking)
        RunLoop.main.add(t, forMode: .common)
        clock = t
    }

    func menuDidClose(_ menu: NSMenu) {
        clock?.invalidate(); clock = nil
    }

    private func action(_ title: String, _ sel: Selector, key: String = "", symbol: String? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        if let symbol { i.image = Self.symbol(symbol) }
        return i
    }

    // MARK: Titles

    private static func liveTitle(_ model: AppModel) -> NSAttributedString {
        let title = model.liveDocument.map { $0.title.isEmpty ? "Untitled" : $0.title } ?? "Live"
        let elapsed = model.elapsed
        return tabbed(clip(title, 30), HaloFormat.timecode(elapsed), strong: true)
    }

    private static func clip(_ s: String, _ n: Int) -> String { s.count > n ? String(s.prefix(n - 1)) + "…" : s }

    private static func slideLine(_ sync: SlideSync) -> String {
        if let app = sync.activeApp, let n = sync.currentSlide { return "Following \(app.name), slide \(n)" }
        if let app = SlideApp.allCases.first(where: \.isRunning) { return "\(app.name) is open. Start the slideshow." }
        return "Open Keynote or PowerPoint to start."
    }

    /// Label on the left, value right-aligned at a tab stop in secondary ink with tabular digits.
    private static func tabbed(_ label: String, _ value: String, strong: Bool = false) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.tabStops = [NSTextTab(textAlignment: .right, location: 250)]
        let font = strong ? NSFont.menuFont(ofSize: 0).withWeight(.semibold) : NSFont.menuFont(ofSize: 0)
        let s = NSMutableAttributedString(string: label, attributes: [.font: font, .paragraphStyle: p])
        s.append(NSAttributedString(string: "\t" + value, attributes: [
            .font: HaloType.nsNumeric(NSFont.systemFontSize), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: p]))
        return s
    }

    private static func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
    }

    /// Live mark for menu items: the tally dot while live (not a template), a template outline otherwise.
    static func ring(lit: Bool, size: CGFloat) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            if lit {
                HaloColor.tallyNS.setFill()
                NSBezierPath(ovalIn: r.insetBy(dx: size * 0.25, dy: size * 0.25)).fill()
            } else {
                let ring = NSBezierPath(ovalIn: r.insetBy(dx: size * 0.2, dy: size * 0.2))
                ring.lineWidth = max(1.2, size * 0.1)
                NSColor.black.setStroke()
                ring.stroke()
            }
            return true
        }
        img.isTemplate = !lit
        return img
    }

    /// Menu bar icon (DESIGN-v3): a notch outline, as a template so it follows the menu bar. While live, a
    /// small tally-red dot sits at its lower right (then the image is not a template, so the dot stays red).
    static func icon(live: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 20, height: 16), flipped: true) { _ in
            // The notch hanging from a top rule: concave shoulders, rounded bottom corners.
            let top: CGFloat = 3.5, bottom: CGFloat = 11.5, l: CGFloat = 5, r: CGFloat = 15, s: CGFloat = 1.6, br: CGFloat = 3
            let p = NSBezierPath()
            p.move(to: NSPoint(x: 1.5, y: top))
            p.line(to: NSPoint(x: l - s, y: top))
            p.curve(to: NSPoint(x: l, y: top + s), controlPoint1: NSPoint(x: l - s * 0.4, y: top), controlPoint2: NSPoint(x: l, y: top + s * 0.6))
            p.line(to: NSPoint(x: l, y: bottom - br))
            p.curve(to: NSPoint(x: l + br, y: bottom), controlPoint1: NSPoint(x: l, y: bottom - br * 0.45), controlPoint2: NSPoint(x: l + br * 0.45, y: bottom))
            p.line(to: NSPoint(x: r - br, y: bottom))
            p.curve(to: NSPoint(x: r, y: bottom - br), controlPoint1: NSPoint(x: r - br * 0.45, y: bottom), controlPoint2: NSPoint(x: r, y: bottom - br * 0.45))
            p.line(to: NSPoint(x: r, y: top + s))
            p.curve(to: NSPoint(x: r + s, y: top), controlPoint1: NSPoint(x: r, y: top + s * 0.6), controlPoint2: NSPoint(x: r + s * 0.4, y: top))
            p.line(to: NSPoint(x: 18.5, y: top))
            p.lineWidth = 1.5
            p.lineCapStyle = .round
            p.lineJoinStyle = .round
            (live ? NSColor.labelColor : NSColor.black).setStroke()
            p.stroke()
            if live {
                HaloColor.tallyNS.setFill()
                NSBezierPath(ovalIn: NSRect(x: 8.25, y: 5.75, width: 3.5, height: 3.5)).fill()
            }
            return true
        }
        img.isTemplate = !live
        img.accessibilityDescription = live ? "Halo, live" : "Halo"
        return img
    }

    // MARK: Actions

    @objc func goLive() { AppModel.shared.goLiveWithSelection() }
    @objc func stop() { AppModel.shared.stop() }
    @objc func startOver() { AppModel.shared.restart() }
    @objc func openHalo() { (NSApp.delegate as? AppDelegate)?.showEditor() }
    @objc func openScript(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        AppModel.shared.selectedID = id
        openHalo()
    }
    @objc func setFollow(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let m = FollowMode(rawValue: raw) else { return }
        AppModel.shared.settings.followMode = m
    }
    @objc func toggleSlides() { SlideSync.shared.toggle() }
    @objc func importScript() { IntegrationUI.showImportPanel() }
    @objc func checkHidden() {
        if MainWindow.window?.isVisible == true {
            openHalo()
            HiddenCheck.shared.run()
        } else {
            InvisibilityCheck.runAndPresent()
        }
    }
    @objc func settings() { (NSApp.delegate as? AppDelegate)?.showSettings() }
}

private extension NSFont {
    func withWeight(_ w: NSFont.Weight) -> NSFont { NSFont.systemFont(ofSize: pointSize, weight: w) }
}
