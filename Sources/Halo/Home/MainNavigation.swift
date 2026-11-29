import AppKit
import SwiftUI
import Combine
import HaloCore

/// Which screen the main window shows: Home (the list) or the editor for one script.
///
/// Public hook for the rest of the app:
///   `MainNavigation.shared.showHome()`         back to the list (the editor slides away)
///   `MainNavigation.shared.openEditor(id:)`    open a script in the editor (the list slides away)
/// Both are safe to call from anywhere on the main actor, any number of times.
@MainActor
final class MainNavigation: ObservableObject {
    static let shared = MainNavigation()

    enum Screen: Equatable {
        case home
        case editor(UUID)
    }

    /// Published *after* the change (didSet), not before: a change made inside `withAnimation` can make the
    /// hosting view re-render synchronously, and a willSet-time render would read the old screen and miss it.
    private(set) var screen: Screen = .home { didSet { if screen != oldValue { objectWillChange.send() } } }

    /// Kept for older call sites. The editor always has its own back button in v3.
    @Published var editorHasBackButton = true

    var isHome: Bool { screen == .home }

    var editorID: UUID? {
        if case .editor(let id) = screen { return id }
        return nil
    }

    private var cancellables: Set<AnyCancellable> = []

    private init() {
        let model = AppModel.shared
        // A brand-new blank script (File ▸ New script ⌘N, the titlebar plus) opens straight in the editor: an
        // empty script only exists to be typed in. Imports have text, so they stay in the list.
        model.$documents
            .map { $0.first }
            .removeDuplicates { $0?.id == $1?.id }
            .dropFirst()
            .sink { [weak self] first in
                guard let self, let first, first.body.isEmpty,
                      Date().timeIntervalSince(first.updatedAt) < 2,
                      AppModel.shared.selectedID == first.id else { return }
                DispatchQueue.main.async { self.openEditor(id: first.id) }
            }
            .store(in: &cancellables)
        // The script in the editor was deleted (menu, undo of a create…): back to the list.
        model.$documents
            .sink { [weak self] docs in
                guard let self, let id = self.editorID, !docs.contains(where: { $0.id == id }) else { return }
                DispatchQueue.main.async { self.showHome() }
            }
            .store(in: &cancellables)
    }

    /// Opens `id` in the editor. `from` is ignored (v2 zoomed out of a thumbnail; v3 slides).
    func openEditor(id: UUID, from rect: CGRect? = nil) {
        guard AppModel.shared.documents.contains(where: { $0.id == id }) else { return }
        AppModel.shared.selectedID = id
        if case .editor(let cur) = screen, cur == id { return }
        withAnimation(HaloMotion.ui) { screen = .editor(id) }
    }

    /// Back to the list.
    func showHome() {
        guard screen != .home else { return }
        withAnimation(HaloMotion.ui) { screen = .home }
    }
}
