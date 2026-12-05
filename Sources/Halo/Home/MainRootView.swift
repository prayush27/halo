import AppKit
import SwiftUI
import HaloCore

/// The main window's root (DESIGN-v3): the list, or the editor slid in over it, under one window notch
/// that never moves. The notch is the go-live control on both screens. The titlebar carries the traffic
/// lights and, on the right, a gear and a plus (Home) or a "…" menu (editor). Nothing else.
struct MainRootView: View {
    @ObservedObject private var nav = MainNavigation.shared
    @ObservedObject private var store = HomeStore.shared
    @ObservedObject private var state = EditorState.shared
    @ObservedObject private var progress = ReadingProgress.shared
    @ObservedObject private var drop = HomeDrop.shared
    @ObservedObject private var hidden = HiddenCheck.shared

    /// How far the list and the editor travel when they swap.
    static let slide: CGFloat = 56
    /// Vertical centre of the traffic lights (and so of every titlebar control).
    static let titlebarMidY: CGFloat = 16

    var body: some View {
        GeometryReader { geo in
            let column = HomeView.column(for: geo.size.width)
            let editing = nav.editorID != nil
            ZStack(alignment: .top) {
                HaloColor.window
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
                WindowDragStrip().frame(height: 2 * Self.titlebarMidY).zIndex(2)
                titlebar(editing: editing).zIndex(3)
                WindowNotch(state: HomeView.notchState(store: store, query: state.search, progress: progress,
                                                       editing: editing, dropTargeted: drop.targeted),
                            openWidth: WindowNotch.openWidth(column: column),
                            enabled: notchEnabled(editing: editing),
                            action: { notchAction(editing: editing) })
                    .zIndex(4)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .ignoresSafeArea()
        .background(HaloColor.window)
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
                if hidden.state == .visible || hidden.state == .unknown {
                    TitlebarButton(symbol: "eye.slash", help: hidden.footerText + ". Check again") { hidden.run() }
                }
                if editing {
                    EditorMoreMenu()
                } else {
                    TitlebarButton(symbol: "gearshape", help: "Settings (⌘,)") {
                        (NSApp.delegate as? AppDelegate)?.showSettings()
                    }
                    TitlebarButton(symbol: "plus", help: "New script (⌘N)") { ScriptActions.newScript() }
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

    // MARK: Notch

    private func notchEnabled(editing: Bool) -> Bool {
        if store.isLive { return true }
        guard let d = target(editing: editing) else { return false }
        return !ScriptStats(d, wpm: AppModel.shared.deskWPM).isEmpty
    }

    private func target(editing: Bool) -> ScriptDocument? {
        let id = editing ? nav.editorID : store.selectedID
        return AppModel.shared.documents.first { $0.id == id }
    }

    private func notchAction(editing: Bool) {
        let m = AppModel.shared
        if m.isLive { m.stop(); return }
        if let d = target(editing: editing) { HomeView.goLive(d) }
    }
}
