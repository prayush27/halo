import AppKit
import SwiftUI
import Combine
import HaloCore

/// Which screen the main window shows: Home (the scripts gallery) or the editor for one script.
///
/// Public hook for the rest of the app:
///   `MainNavigation.shared.showHome()`         back to Home with the reverse zoom (the editor's "‹ Scripts")
///   `MainNavigation.shared.openEditor(id:)`    open a script in the editor, zooming out of its sheet
/// Both are safe to call from anywhere on the main actor, any number of times.
@MainActor
final class MainNavigation: ObservableObject {
    static let shared = MainNavigation()

    enum Screen: Equatable {
        case home
        case editor(UUID)
    }

    @Published private(set) var screen: Screen = .home

    /// Set to true once the editor draws its own "‹ Scripts" button; hides the temporary one that
    /// `MainRootView` overlays so navigation works on its own.
    @Published var editorHasBackButton = true  // the editor toolbar has its own "‹ Scripts"

    var isHome: Bool { screen == .home }

    /// Where each script's sheet is on Home, in the root view's coordinate space. Written by Home's layout,
    /// read by the zoom. Not published: changing it must never re-render anything.
    var sheetFrames: [UUID: CGRect] = [:]
    /// The hero page ("Continue where you left off"), which also zooms into the editor.
    var heroFrame: (id: UUID, rect: CGRect)?
    /// The rect the current editor zoomed out of (the reverse zoom flies back into it if nothing better).
    private(set) var zoomSource: CGRect?
    /// Hero or tile: which one the user clicked, so the reverse zoom goes back to the same object.
    private var cameFromHero = false

    private var cancellables: Set<AnyCancellable> = []

    private init() {
        // A brand-new blank script made from Home (File ▸ New Script ⌘N, the "New script" sheet) opens
        // straight in the editor: an empty sheet only exists to be typed on. Imports have text, so they stay
        // on Home as a new sheet.
        AppModel.shared.$documents
            .map { $0.first }
            .removeDuplicates { $0?.id == $1?.id }
            .dropFirst()
            .sink { [weak self] first in
                guard let self, self.isHome, let first, first.body.isEmpty,
                      Date().timeIntervalSince(first.updatedAt) < 2,
                      AppModel.shared.selectedID == first.id else { return }
                DispatchQueue.main.async { self.openEditor(id: first.id) }
            }
            .store(in: &cancellables)
    }

    /// Opens `id` in the editor. `from` is the on-screen rect of the thing clicked (root coordinates); when
    /// nil, the sheet's last known frame is used.
    func openEditor(id: UUID, from rect: CGRect? = nil) {
        guard AppModel.shared.documents.contains(where: { $0.id == id }) else { return }
        AppModel.shared.selectedID = id
        if case .editor(let cur) = screen, cur == id { return }
        cameFromHero = rect != nil && rect == heroFrame?.rect
        zoomSource = rect ?? sheetFrames[id] ?? (heroFrame?.id == id ? heroFrame?.rect : nil)
        screen = .editor(id)
    }

    /// Back to Home (reverse zoom into the script's sheet).
    func showHome() {
        guard screen != .home else { return }
        screen = .home
    }

    /// The rect the editor should shrink back into when going home with `id` selected.
    func returnTarget(for id: UUID?) -> CGRect? {
        if let id {
            if cameFromHero, let h = heroFrame, h.id == id { return h.rect }
            if let r = sheetFrames[id] { return r }
            if let h = heroFrame, h.id == id { return h.rect }
        }
        return zoomSource
    }
}
