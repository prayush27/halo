import AppKit
import SwiftUI
import HaloCore

/// Builds the main window: the list and the editor live in it (`MainRootView`). Dark-first, full-size
/// content, hidden title, transparent titlebar (traffic lights only). 1040×680 by default (DESIGN-v4), always dark.
@MainActor
enum MainWindow {
    private(set) static weak var window: NSWindow?
    static let defaultSize = NSSize(width: 1040, height: 680)
    static let minSize = NSSize(width: 780, height: 520)

    /// The main window. With `autosave` (the app's one main window) it is created once and reused, so the
    /// launch animation can prepare it (to know its frame) before AppDelegate shows it.
    static func make(autosave: Bool = true) -> NSWindow {
        if autosave, let w = window { return w }
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: defaultSize),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Halo"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        w.backgroundColor = NSColor(hex: 0x050506)
        // v4 is dark-first and has one look: the main window is always dark.
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        w.minSize = minSize
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.tabbingMode = .disallowed
        ReadingProgress.shared.install()
        _ = MainNavigation.shared
        let host = NSHostingView(rootView: MainRootView().environmentObject(AppModel.shared))
        host.sizingOptions = [.minSize]
        host.safeAreaRegions = []
        w.contentView = host
        w.setContentSize(defaultSize)
        w.center()
        if autosave {
            w.setFrameAutosaveName("HaloMainWindowV4")
            window = w
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                MainActor.assumeIsolated { AppModel.shared.store.flushPending() }
            }
        }
        return w
    }
}
