import AppKit
import SwiftUI
import HaloCore

/// Builds the main window: the list and the editor live in it (`MainRootView`). Dark-first, full-size
/// content, hidden title, transparent titlebar (traffic lights only). 880×600 by default (DESIGN-v3).
@MainActor
enum MainWindow {
    private(set) static weak var window: NSWindow?
    static let defaultSize = NSSize(width: 880, height: 600)
    static let minSize = NSSize(width: 640, height: 460)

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
        w.backgroundColor = HaloColor.windowNS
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
            w.setFrameAutosaveName("HaloMainWindowV3")
            window = w
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                MainActor.assumeIsolated { AppModel.shared.store.flushPending() }
            }
        }
        return w
    }
}
