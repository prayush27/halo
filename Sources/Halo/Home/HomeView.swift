import AppKit
import SwiftUI
import HaloCore

/// Home (DESIGN-v4 "Light"): the lens at the top, the library down the left, the selected script typeset on the
/// stage in the light the lens casts, and the glass cluster floating at the bottom. Typing anywhere filters
/// (Raycast); ↑/↓ moves the selection, Return goes live, ⌘E or a double-click edits, ⌘N makes a new script,
/// ⌘⌫ deletes. The lens and its light are drawn by `MainRootView` (they stay put when the editor slides in);
/// a still picture of Home (`interactive: false`, the launch animation) draws its own.
struct HomeView: View {
    /// False inside the launch animation: a still picture of Home (no hover, no keyboard).
    var interactive = true
    /// False while the editor covers Home: no focus, no shortcuts.
    var active = true

    @ObservedObject private var store = HomeStore.shared
    @ObservedObject private var state = EditorState.shared
    @ObservedObject private var practice = PracticeLibrary.shared
    @ObservedObject private var drop = HomeDrop.shared
    @FocusState private var focused: Bool
    @State private var dropTargeted = false

    private let nav = MainNavigation.shared

    /// Home's coordinate space (the window's content area): the stage measures its light from the lens in it.
    static let space = "halo.home"
    /// Width of the library column.
    static let library: CGFloat = 260
    /// Where the library and the stage start (under the titlebar).
    static let top: CGFloat = 56
    /// The cluster floats this far above the bottom edge.
    static let clusterInset: CGFloat = 24
    /// Where the lens is: top centre, the middle of the notch.
    static func lens(in size: CGSize) -> CGPoint { CGPoint(x: size.width / 2, y: NotchMetrics.collapsed.height / 2) }

    var body: some View {
        let scripts = filtered
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if !interactive {
                    VoidBackground()
                    HomeLight()
                }
                HStack(spacing: 0) {
                    library(scripts)
                        .frame(width: Self.library)
                        .opacity(store.isLive ? 0.45 : 1)
                        .animation(HaloMotion.ui, value: store.isLive)
                        .tourAnchor(.library)
                    stage(width: geo.size.width)
                }
                .padding(.top, Self.top)
                if let d = clusterDoc {
                    HomeCluster(doc: d, live: store.isLive,
                                onGoLive: { Self.goLive(store.isLive ? (AppModel.shared.liveDocument ?? d) : d) },
                                onPractice: { PracticeSession.shared.start(d) },
                                onEdit: { edit(d) })
                        .allowsHitTesting(interactive)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, Self.clusterInset)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
                }
                if let d = state.lastDeleted, interactive {
                    UndoToast(text: "“\(d.doc.title.isEmpty ? "Untitled" : d.doc.title)” deleted") { ScriptActions.undoDelete() }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, Self.clusterInset + HomeCluster.height + 16)
                        .transition(.haloRise)
                }
                if !interactive {
                    LensNotch(mode: .awake)
                        .frame(maxWidth: .infinity, alignment: .top)
                }
                hiddenShortcuts(scripts)
            }
            .coordinateSpace(.named(Self.space))
            .onContinuousHover(coordinateSpace: .named(Self.space)) { phase in
                guard interactive, active else { return }
                switch phase {
                case .active(let p): LensState.shared.pointer(p, in: geo.size)
                case .ended: LensState.shared.pointer(nil, in: geo.size)
                }
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .focusable(interactive && active)
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { press in interactive && active ? handleKey(press, scripts) : .ignored }
        .onPasteCommand(of: [.plainText, .utf8PlainText]) { _ in pasteNewScript() }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { IntegrationUI.handleDrop($0) }
        .onChange(of: dropTargeted) { _, t in HomeDrop.shared.targeted = t }
        .onAppear {
            guard interactive else { return }
            focused = active
            ensureSelection(scripts)
        }
        .onChange(of: active) { _, a in if a { focused = true; ensureSelection(filtered) } }
        .onChange(of: state.search) { _, _ in ensureSelection(filtered, preferFirst: true) }
        .onChange(of: state.focusSearch) { _, f in
            guard f else { return }
            state.focusSearch = false
            nav.showHome()
            focused = true
        }
        .animation(HaloMotion.ui, value: state.lastDeleted?.doc.id)
        .animation(HaloMotion.ui, value: clusterDoc?.id)
        .environment(\.haloSnapshot, interactive ? envSnapshot : true)
    }

    @Environment(\.haloSnapshot) private var envSnapshot

    // MARK: Stage

    /// What the stage shows for this Home state.
    private var stageContent: StageContent? {
        if drop.targeted && !store.isLive { return .message("Drop it here to make it a script.") }
        if store.docs.isEmpty { return .message("Write something, then say it out loud.") }
        let q = state.search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty, !store.docs.contains(where: { Self.matches($0, q) }) {
            return .message("Nothing called “\(q)”.")
        }
        guard let d = shownDoc else { return nil }
        return .script(d, practised: takes(d.id).count)
    }

    /// The script on the stage: the live one while live, otherwise the selection (if the filter shows it).
    private var shownDoc: ScriptDocument? {
        if let id = store.liveID, let d = store.docs.first(where: { $0.id == id }) { return d }
        guard let id = store.selectedID, let d = store.docs.first(where: { $0.id == id }),
              Self.matches(d, state.search) else { return nil }
        return d
    }

    /// The script the cluster acts on (none while a file is over the window, or nothing is on the stage).
    private var clusterDoc: ScriptDocument? {
        if drop.targeted && !store.isLive { return nil }
        return shownDoc
    }

    private func stage(width: CGFloat) -> some View {
        // The measure: the stage minus generous margins, never wider than a comfortable line.
        let room = width - Self.library
        let measure = max(280, min(600, room - 2 * 72))
        return ZStack(alignment: .topLeading) {
            if let c = stageContent {
                HomeStage(content: c, lens: Self.lens(in: CGSize(width: width, height: 0)), width: measure,
                          onEdit: { id in if let d = store.docs.first(where: { $0.id == id }) { edit(d) } })
                    .frame(width: measure, alignment: .topLeading)
                    .padding(.top, 72)
                    .allowsHitTesting(interactive)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.leading, max(48, min(88, (room - measure) / 2)))
        .tourAnchor(.stage)
    }

    private func takes(_ id: UUID) -> [PracticeTake] {
        practice.takes.filter { $0.scriptID == id }
    }

    // MARK: Library

    private var filtered: [ScriptDocument] {
        store.sortedDocs.filter { Self.matches($0, state.search) }
    }

    static func matches(_ d: ScriptDocument, _ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || d.title.localizedCaseInsensitiveContains(q) || d.body.localizedCaseInsensitiveContains(q)
    }

    private func library(_ scripts: [ScriptDocument]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            NewScriptButton { ScriptActions.newScript() }
                .allowsHitTesting(interactive)
                .tourAnchor(.newScript)
            if !state.search.isEmpty {
                filterLine
                    .transition(.haloRise)
            }
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 4) {
                        ForEach(scripts, id: \.id) { d in
                            row(d).id(d.id)
                        }
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 96)
                }
                .scrollIndicators(.never)
                .scrollDisabled(!interactive)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.025),
                                             .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .onChange(of: store.selectedID) { _, id in
                    guard let id, interactive else { return }
                    withAnimation(HaloMotion.ui) { proxy.scrollTo(id, anchor: nil) }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .trailing) {
            // The rim on the column's edge, brightest at the top where the light reaches it.
            LinearGradient(colors: [LightColor.rim, LightColor.rim.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom)
                .frame(width: 1)
                .padding(.top, 8)
        }
        .animation(HaloMotion.ui, value: state.search.isEmpty)
    }

    /// The query you're typing, at the top of the library. Only there while you type.
    private var filterLine: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LightColor.ink3)
            HStack(spacing: 1) {
                Text(state.search).font(LightType.rowTitle).foregroundStyle(LightColor.ink)
                if interactive && active { BlinkingCaret(height: 16) }
            }
            Spacer(minLength: 8)
        }
        .padding(.horizontal, LibraryRow.inset)
        .frame(height: LibraryRow.height)
    }

    @ViewBuilder
    private func row(_ d: ScriptDocument) -> some View {
        let stats = ScriptStats(d, wpm: AppModel.shared.deskWPM)
        if state.renaming == d.id {
            RenameField(title: d.title) { new in
                if let new { AppModel.shared.renameDocument(d.id, to: new) }
                state.renaming = nil
                focused = true
            }
            .frame(height: LibraryRow.height)
        } else {
            LibraryRow(title: d.title, duration: stats.isEmpty ? "" : stats.runTime,
                       selected: store.selectedID == d.id, live: store.liveID == d.id,
                       takes: store.selectedID == d.id ? takes(d.id) : [])
                .onTapGesture { select(d.id) }
                .simultaneousGesture(TapGesture(count: 2).onEnded { edit(d) })
                .contextMenu { ScriptMenuItems(doc: d) }
                .allowsHitTesting(interactive)
        }
    }

    // MARK: Actions

    private func select(_ id: UUID) {
        if AppModel.shared.selectedID != id { AppModel.shared.selectedID = id }
        focused = true
    }

    private func edit(_ d: ScriptDocument) { nav.openEditor(id: d.id) }

    static func goLive(_ d: ScriptDocument) {
        let m = AppModel.shared
        if m.isLive(d.id) { m.stop(); return }
        guard !ScriptStats(d, wpm: m.deskWPM).isEmpty else { return }
        m.selectedID = d.id
        m.start(d)
        // Resume where you left off (unless that was the end).
        if d.mode == .script, let p = ReadingProgress.shared[d.id], !p.finished, p.word > 0 { m.jump(toWord: p.word) }
    }

    private func goLive(_ d: ScriptDocument) { Self.goLive(d) }

    private func pasteNewScript() {
        guard nav.isHome, let text = NSPasteboard.general.string(forType: .string) else { return }
        let body = PasteCleaner.clean(text)
        guard !body.isEmpty else { return }
        let doc = AppModel.shared.newDocument(title: "", body: body)
        nav.openEditor(id: doc.id)
    }

    /// Keep something selected in the visible list, so the stage always has a script on it.
    private func ensureSelection(_ scripts: [ScriptDocument], preferFirst: Bool = false) {
        guard interactive, active, !scripts.isEmpty else { return }
        let cur = AppModel.shared.selectedID
        // Typing a query selects the top match (Raycast); otherwise keep the selection while it's visible.
        let top = preferFirst && !state.search.isEmpty
        if top || cur == nil || !scripts.contains(where: { $0.id == cur }) {
            AppModel.shared.selectedID = scripts[0].id
        }
    }

    // MARK: Keyboard

    /// ⌘E edits the selection. (⌘N, ⌘↩, ⌘. and ⌘O live in the main menu.)
    private func hiddenShortcuts(_ scripts: [ScriptDocument]) -> some View {
        ZStack {
            Button("") { if let d = scripts.first(where: { $0.id == store.selectedID }) { edit(d) } }
                .keyboardShortcut("e", modifiers: .command)
            Button("") { if let id = store.selectedID { ScriptActions.delete(id) } }
                .keyboardShortcut(.delete, modifiers: .command)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .disabled(!interactive || !active || state.renaming != nil)
    }

    private func handleKey(_ press: KeyPress, _ scripts: [ScriptDocument]) -> KeyPress.Result {
        guard state.renaming == nil else { return .ignored }
        let mods = press.modifiers.subtracting([.numericPad, .capsLock])
        guard mods.isEmpty || mods == .shift else { return .ignored }
        func move(_ d: Int) -> KeyPress.Result {
            guard !scripts.isEmpty else { return .handled }
            let i = scripts.firstIndex { $0.id == store.selectedID } ?? (d > 0 ? -1 : scripts.count)
            AppModel.shared.selectedID = scripts[max(0, min(scripts.count - 1, i + d))].id
            return .handled
        }
        switch press.key {
        case .upArrow: return move(-1)
        case .downArrow: return move(1)
        case .return:
            if let d = scripts.first(where: { $0.id == store.selectedID }) { goLive(d) }
            return .handled
        case .escape:
            if !state.search.isEmpty { state.search = ""; return .handled }
            return .ignored
        case .delete:
            if !state.search.isEmpty { state.search.removeLast(); return .handled }
            return .ignored
        default:
            let c = press.characters
            guard !c.isEmpty, c.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
                  c.unicodeScalars.first.map({ $0.value < 0xF700 || $0.value > 0xF8FF }) ?? false else { return .ignored }
            if state.search.isEmpty && c == " " { return .ignored }
            state.search += c
            return .handled
        }
    }
}

/// Whether a file is being dragged over Home (the stage says "Drop it here…").
@MainActor
final class HomeDrop: ObservableObject {
    static let shared = HomeDrop()
    @Published var targeted = false
}

/// A text caret that blinks like the system's.
struct BlinkingCaret: View {
    var height: CGFloat
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.53)) { ctx in
            let on = Int(ctx.date.timeIntervalSinceReferenceDate / 0.53) % 2 == 0
            Capsule().fill(HaloColor.ink).frame(width: 1.5, height: height).opacity(on ? 1 : 0)
        }
    }
}
