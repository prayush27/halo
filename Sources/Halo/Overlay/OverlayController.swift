import AppKit
import SwiftUI

/// A borderless, non-activating panel that hangs from the top of the screen like an extension of the notch.
final class PrompterPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        // Above the menu bar so it can sit right under the camera, and over fullscreen apps.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        becomesKeyOnlyIfNeeded = true
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Geometry of the camera area on a screen.
struct CameraAnchor {
    let screen: NSScreen
    /// Rect of the notch in screen coordinates, if the display has one.
    let notch: CGRect?
    /// Horizontal center the prompter should align to.
    var centerX: CGFloat
    /// Y (screen coords, bottom-left origin) of the top edge the prompter hangs from.
    var top: CGFloat

    static func `for`(_ screen: NSScreen, placement: Placement) -> CameraAnchor {
        let f = screen.frame
        var notch: CGRect?
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            notch = CGRect(x: f.minX + left.maxX, y: f.maxY - screen.safeAreaInsets.top,
                           width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
        }
        let cx = (notch?.midX ?? f.midX) + placement.dx
        return CameraAnchor(screen: screen, notch: notch, centerX: cx, top: f.maxY - placement.dy)
    }
}

@MainActor
final class OverlayController {
    static let shared = OverlayController()

    private let panel = PrompterPanel()
    private var observers: [NSObjectProtocol] = []

    private init() {
        let host = NSHostingView(rootView: PrompterView().environmentObject(AppModel.shared))
        host.sizingOptions = []
        panel.contentView = host
        applySharing()
        AppModel.shared.onSettingsChanged = { [weak self] in self?.applySharing(); self?.layout() }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.layout() }
            })
    }

    var window: NSWindow { panel }
    var isVisible: Bool { panel.isVisible }

    func show() {
        layout()
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil) }

    /// Hidden from screen sharing / recording. macOS honors this for most capture paths, but Apple does not
    /// guarantee it — the in-app self-test verifies it on the user's machine.
    func applySharing() {
        panel.sharingType = AppModel.shared.settings.hideFromScreenShare ? .none : .readOnly
    }

    /// Screen the prompter should appear on.
    func targetScreen() -> NSScreen {
        let s = AppModel.shared.settings
        if let id = s.displayID, let screen = NSScreen.screens.first(where: { $0.displayID == id }) { return screen }
        return NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens[0]
    }

    func layout() {
        let s = AppModel.shared.settings
        let screen = targetScreen()
        let anchor = CameraAnchor.for(screen, placement: s.placements[screen.uuidString] ?? Placement())
        let notchH = anchor.notch?.height ?? 0
        let lineH = s.fontSize * 1.35
        let height = notchH + lineH * CGFloat(s.visibleLines) + 28
        let width = max(s.width, (anchor.notch?.width ?? 0) + 40)
        let frame = CGRect(x: anchor.centerX - width / 2, y: anchor.top - height, width: width, height: height)
        panel.setFrame(frame, display: true)
        AppModel.shared.notchHeight = notchH
    }
}

extension NSScreen {
    var displayID: UInt32? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
    var uuidString: String {
        guard let id = displayID, let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return localizedName }
        return CFUUIDCreateString(nil, uuid) as String
    }
}
