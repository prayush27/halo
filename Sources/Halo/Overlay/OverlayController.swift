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
        acceptsMouseMovedEvents = true
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Debug switches (command-line flags) used for development and screenshots.
enum DebugFlags {
    static let args = Set(CommandLine.arguments)
    /// Keep the overlay visible to screen capture regardless of settings (for screenshots).
    static let captureVisible = args.contains("--capture-visible")
    /// Pretend the screen has a MacBook notch (for developing on displays without one).
    static let fakeNotch = args.contains("--fake-notch")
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

    static func notchRect(_ screen: NSScreen) -> CGRect? {
        let f = screen.frame
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return CGRect(x: f.minX + left.maxX, y: f.maxY - screen.safeAreaInsets.top,
                          width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
        }
        if DebugFlags.fakeNotch, screen == NSScreen.screens.first {
            return CGRect(x: f.midX - 100, y: f.maxY - 32, width: 200, height: 32)
        }
        return nil
    }

    static func `for`(_ screen: NSScreen, placement: Placement) -> CameraAnchor {
        let f = screen.frame
        let notch = notchRect(screen)
        let cx = (notch?.midX ?? f.midX) + placement.dx
        return CameraAnchor(screen: screen, notch: placement.dy > 2 ? nil : notch, centerX: cx, top: f.maxY - placement.dy)
    }
}

/// View-facing overlay state (separate from AppModel so the overlay can animate on its own).
@MainActor
final class OverlayState: ObservableObject {
    static let shared = OverlayState()
    /// Shape grown out of the notch (true) or tucked into it (false).
    @Published var expanded = false
    @Published var metrics = PrompterMetrics(settings: .default, notch: .zero, floating: false)
    /// Drag-to-place mode.
    @Published var calibrating = false
    @Published var screenName = ""
}

@MainActor
final class OverlayController {
    static let shared = OverlayController()

    private let panel = PrompterPanel()
    private var observers: [NSObjectProtocol] = []
    private var hideGeneration = 0
    /// Placement being dragged during calibration (committed on Done).
    private var draft: Placement?
    private var dragStart: (mouse: CGPoint, placement: Placement)?

    let state = OverlayState.shared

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
        hideGeneration += 1
        layout()
        panel.orderFrontRegardless()
        if let v = panel.contentView { FrameProbe.shared.attach(to: v) }
        // Grow out of the notch on the next frame so the collapsed state renders first.
        DispatchQueue.main.async { [state] in
            withAnimation(.spring(response: 0.52, dampingFraction: 0.76)) { state.expanded = true }
        }
    }

    func hide() {
        if state.calibrating { return }
        hideGeneration += 1
        let gen = hideGeneration
        withAnimation(.spring(response: 0.34, dampingFraction: 0.95)) { state.expanded = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { [weak self] in
            guard let self, self.hideGeneration == gen else { return }
            self.panel.orderOut(nil)
        }
    }

    /// Hidden from screen sharing / recording. macOS honors this for most capture paths, but Apple does not
    /// guarantee it — the in-app self-test verifies it on the user's machine.
    func applySharing() {
        let hide = AppModel.shared.settings.hideFromScreenShare && !DebugFlags.captureVisible
        panel.sharingType = hide ? .none : .readOnly
    }

    /// Screen the prompter should appear on: the chosen display if connected; otherwise the display with the
    /// built-in camera (notch, then built-in panel); otherwise the menu-bar display. Never "whichever is key".
    func targetScreen() -> NSScreen {
        let s = AppModel.shared.settings
        let screens = NSScreen.screens
        if let id = s.displayID, let screen = screens.first(where: { $0.displayID == id }) { return screen }
        if let notched = screens.first(where: { CameraAnchor.notchRect($0) != nil }) { return notched }
        if let builtIn = screens.first(where: { $0.isBuiltIn }) { return builtIn }
        return screens.first ?? NSScreen.main!
    }

    func layout() {
        let model = AppModel.shared
        let s = model.settings
        let screen = targetScreen()
        let placement = draft ?? s.placements[screen.uuidString] ?? Placement()
        let anchor = CameraAnchor.for(screen, placement: placement)
        let metrics = PrompterMetrics(settings: s, notch: anchor.notch?.size ?? .zero, floating: placement.dy > 2)
        let size = metrics.panelSize
        let frame = CGRect(x: (anchor.centerX - size.width / 2).rounded(), y: anchor.top - size.height,
                           width: size.width, height: size.height)
        if metrics != state.metrics { state.metrics = metrics }
        state.screenName = screen.localizedName
        panel.setFrame(frame, display: true)
        let notchH = anchor.notch?.height ?? 0
        if model.notchHeight != notchH { model.notchHeight = notchH }
    }

    // MARK: Calibration

    /// Show the prompter in drag-to-place mode on the target display.
    func beginCalibration() {
        let screen = targetScreen()
        draft = AppModel.shared.settings.placements[screen.uuidString] ?? Placement()
        state.calibrating = true
        show()
    }

    func calibrationDragChanged() {
        guard let draft else { return }
        let mouse = NSEvent.mouseLocation
        if dragStart == nil { dragStart = (mouse, draft) }
        guard let start = dragStart else { return }
        var p = start.placement
        p.dx = (start.placement.dx + (mouse.x - start.mouse.x)).rounded()
        p.dy = max(0, (start.placement.dy - (mouse.y - start.mouse.y)).rounded())
        if p.dy < 8 { p.dy = 0 }                 // snap back to the top edge
        if abs(p.dx) < 6 { p.dx = 0 }            // snap to the notch / screen centre
        self.draft = p
        layout()
    }

    func calibrationDragEnded() { dragStart = nil }

    func resetCalibration() { draft = Placement(); layout() }

    func endCalibration(save: Bool) {
        let screen = targetScreen()
        if save, let draft { AppModel.shared.settings.placements[screen.uuidString] = draft }
        draft = nil
        dragStart = nil
        state.calibrating = false
        layout()
        if !AppModel.shared.isLive { hide() }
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
    var isBuiltIn: Bool { displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false }
    var hasNotch: Bool { CameraAnchor.notchRect(self) != nil }
}
