import SwiftUI

// TEMPORARY SHIM — the integrator deletes this file on merge.
// The Home/launch engineer is adding the real `MainNavigation` in Sources/Halo/Home/. The editor only needs
// `MainNavigation.shared.showHome()` (the "‹ Scripts" back button), so this stand-in lets the editor branch
// build on its own. Delete it as soon as Home/MainNavigation.swift is merged, or the build will fail with a
// duplicate type.
@MainActor final class MainNavigation: ObservableObject {
    static let shared = MainNavigation()
    func showHome() {}
}
