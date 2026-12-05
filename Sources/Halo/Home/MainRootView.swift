import AppKit
import SwiftUI
import HaloCore

/// The main window's root (DESIGN-v4): `void`, the light the lens casts, Home or the editor slid in over it,
/// and the lens hanging from the top edge, which never moves. The titlebar carries the traffic lights and, on
/// the right, the settings gear (Home) or a "…" menu (editor). Always dark: v4 is one strong look.
struct MainRootView: View {
    @ObservedObject private var nav = MainNavigation.shared
    @ObservedObject private var store = HomeStore.shared
    @ObservedObject private var hidden = HiddenCheck.shared
    @ObservedObject private var tour = TourController.shared

    /// How far the list and the editor travel when they swap.
    static let slide: CGFloat = 56
    /// Vertical centre of the traffic lights (and so of every titlebar control).
    static let titlebarMidY: CGFloat = 16

    var body: some View {
        GeometryReader { geo in
            let editing = nav.editorID != nil
            ZStack(alignment: .top) {
                // The editor keeps its own top fade (solid `void`), so the light stays on Home.
                HomeLight()
                    .opacity(editing ? 0 : 1)
                    .animation(HaloMotion.ui, value: editing)
                HomeView(active: !editing)
                    .offset(x: editing ? -Self.slide : 0)
                    .opacity(editing ? 0 : 1)
                    .allowsHitTesting(!editing)
                    .accessibilityHidden(editing)
                if let id = nav.editorID {
                    EditorView(docID: id)
                        .id(id)
                        .transition(.asymmetric(
                            insertion: .offset(x: Self.slide).combined(with: .opacity).animation(HaloMotion.content),
                            removal: .offset(x: Self.slide).combined(with: .opacity)))
                        .zIndex(1)
                }
                Grain(opacity: 0.018).zIndex(1.5)
                WindowDragStrip().frame(height: 2 * Self.titlebarMidY).zIndex(2)
                titlebar(editing: editing).zIndex(3)
                HomeLens(action: { lensAction(editing: editing) }, enabled: lensEnabled(editing: editing))
                    .tourAnchor(.lens)
                    .zIndex(4)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .ignoresSafeArea()
        .background(VoidBackground())
        .collectTourFrames()
        .overlay { TourLayer() } // [Tour] the first-run spotlight, over everything
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .onChange(of: nav.editorID) { _, id in HomeStore.shared.frozen = id != nil }
    }

    // MARK: Titlebar

    private func titlebar(editing: Bool) -> some View {
        HStack(spacing: 4) {
            if editing {
                TitlebarButton(symbol: "chevron.left", help: "Scripts (⌘[)") { nav.showHome() }
                    .keyboardShortcut("[", modifiers: .command)
                    .padding(.leading, 76)
                    .transition(.haloRise)
            }
            Spacer()
            HStack(spacing: 4) {
                // An exception, not a badge: only when Halo may be visible to screen sharing.
                if hidden.state == .visible || hidden.state == .unknown {
                    TitlebarButton(symbol: "eye.slash", help: hidden.footerText + ". Check again") { hidden.run() }
                }
                if editing {
                    EditorMoreMenu()
                } else {
                    TitlebarButton(symbol: "gearshape", help: "Settings (⌘,)") {
                        SettingsTip().invalidate(reason: .actionPerformed)
                        (NSApp.delegate as? AppDelegate)?.showSettings()
                    }
                    .tourAnchor(.settings)
                    .settingsTip(hidden: tour.active)
                }
            }
            .popover(isPresented: Binding(get: { hidden.presented != nil }, set: { if !$0 { hidden.presented = nil } }),
                     arrowEdge: .bottom) { HiddenCheckResultView().environmentObject(AppModel.shared) }
            .padding(.trailing, 12)
        }
        .frame(height: 28)
        .padding(.top, Self.titlebarMidY - 14)
        .animation(HaloMotion.ui, value: editing)
    }

    // MARK: The lens (go live / stop)

    private func lensEnabled(editing: Bool) -> Bool {
        if store.isLive { return true }
        guard let d = target(editing: editing) else { return false }
        return !ScriptStats(d, wpm: AppModel.shared.deskWPM).isEmpty
    }

    private func target(editing: Bool) -> ScriptDocument? {
        let id = editing ? nav.editorID : store.selectedID
        return AppModel.shared.documents.first { $0.id == id }
    }

    private func lensAction(editing: Bool) {
        let m = AppModel.shared
        if m.isLive { m.stop(); return }
        if let d = target(editing: editing) { HomeView.goLive(d) }
    }
}
