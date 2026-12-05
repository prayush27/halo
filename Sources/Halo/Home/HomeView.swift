import AppKit
import SwiftUI
import HaloCore

/// Home (DESIGN-v3): one column of scripts under the window notch. Typing anywhere filters (Raycast);
/// ↑/↓ moves the selection, Return goes live, ⌘E or a double-click edits, ⌘N makes a new script, ⌘⌫ deletes.
/// The notch itself is drawn by `MainRootView` (it stays put when the editor slides in); a still picture
/// of Home (`interactive: false`, the launch animation) draws its own.
struct HomeView: View {
    /// False inside the launch animation: a still picture of Home (no hover, no keyboard).
    var interactive = true
    /// False while the editor covers Home: no focus, no shortcuts.
    var active = true

    @ObservedObject private var store = HomeStore.shared
    @ObservedObject private var state = EditorState.shared
    @ObservedObject private var progress = ReadingProgress.shared
    @FocusState private var focused: Bool
    @State private var dropTargeted = false

    private let nav = MainNavigation.shared

    /// The list column never gets wider than this; the open notch matches it.
    static let maxColumn: CGFloat = 576
    static func column(for width: CGFloat) -> CGFloat { min(maxColumn, max(320, width - 2 * 40)) }
    /// Where the list starts: under the tallest notch (two lines of preview) and an 8 pt-grid gap.
    static var listTop: CGFloat {
        let notch = WindowNotch.band + PrompterText.height(lines: 2, size: WindowNotch.textSize) + WindowNotch.bottomInset
        return ((notch + 24) / 8).rounded(.up) * 8
    }

    var body: some View {
        let scripts = filtered
        GeometryReader { geo in
            let column = Self.column(for: geo.size.width)
            ZStack(alignment: .top) {
                HaloColor.window
                list(scripts, column: column)
                    .padding(.top, Self.listTop)
                    .opacity(store.isLive ? 0.45 : 1)
                    .animation(HaloMotion.ui, value: store.isLive)
                if store.docs.isEmpty {
                    let notch = WindowNotch.size(for: Self.notchState(store: store, query: "", progress: progress,
                                                                      editing: false, dropTargeted: false),
                                                 openWidth: WindowNotch.openWidth(column: column), hover: false)
                    emptyAction.padding(.top, notch.height + 16)
                }
                if !interactive {
                    WindowNotch(state: Self.notchState(store: store, query: state.search, progress: progress,
                                                       editing: false, dropTargeted: false),
                                openWidth: WindowNotch.openWidth(column: column), enabled: false)
                }
                if let d = state.lastDeleted, interactive {
                    VStack {
                        Spacer()
                        UndoToast(text: "“\(d.doc.title.isEmpty ? "Untitled" : d.doc.title)” deleted") { ScriptActions.undoDelete() }
                            .padding(.bottom, 24)
                    }
                    .transition(.haloRise)
                }
                hiddenShortcuts(scripts)
            }
        }
        .ignoresSafeArea()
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
        .environment(\.haloSnapshot, interactive ? envSnapshot : true)
    }

    @Environment(\.haloSnapshot) private var envSnapshot

    // MARK: Notch

    /// What the window notch shows for this Home state.
    static func notchState(store: HomeStore, query: String, progress: ReadingProgress, editing: Bool,
                           dropTargeted: Bool) -> WindowNotchState {
        if store.isLive { return .live }
        if dropTargeted { return .message("Drop it here to make it a script.") }
        if editing { return .closed }
        if store.docs.isEmpty { return .message("Write something, then say it out loud.") }
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty, !store.docs.contains(where: { matches($0, q) }) {
            return .message("Nothing called “\(q)”.")
        }
        guard let id = store.selectedID, let d = store.docs.first(where: { $0.id == id }),
              matches(d, query) else { return .closed }
        let s = store.summary(d)
        if s.mode == .points {
            guard !s.points.isEmpty else { return .closed }
            // One point per line: the first one lit, the next one ahead.
            let words = s.points.prefix(2).map { $0.split(separator: " ").map(String.init) }.joined(separator: ["\n"])
            return .preview(id: id, words: Array(words), now: 0)
        }
        guard !s.words.isEmpty else { return .closed }
        var now = 0
        if let p = progress[id], !p.finished, p.word > 0, p.word < s.words.count { now = p.word }
        // Enough words for two lines from `now` (and a little context before it on the same line).
        let lo = max(0, now - 12), hi = min(s.words.count, now + 28)
        return .preview(id: id, words: s.words[lo..<hi].map(\.display), now: now - lo)
    }

    // MARK: List

    private var filtered: [ScriptDocument] {
        store.sortedDocs.filter { Self.matches($0, state.search) }
    }

    static func matches(_ d: ScriptDocument, _ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || d.title.localizedCaseInsensitiveContains(q) || d.body.localizedCaseInsensitiveContains(q)
    }

    private func list(_ scripts: [ScriptDocument], column: CGFloat) -> some View {
        VStack(spacing: 8) {
            if !state.search.isEmpty {
                filterLine(count: scripts.count)
                    .frame(width: column)
                    .transition(.haloRise)
            }
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(scripts, id: \.id) { d in
                            row(d).id(d.id)
                        }
                    }
                    .frame(width: column)
                    .padding(.bottom, 32)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.automatic)
                .scrollDisabled(!interactive)
                .onChange(of: store.selectedID) { _, id in
                    guard let id, interactive else { return }
                    withAnimation(HaloMotion.ui) { proxy.scrollTo(id, anchor: nil) }
                }
            }
        }
        .animation(HaloMotion.ui, value: state.search.isEmpty)
    }

    /// The query you're typing, above the list. Only there while you type.
    private func filterLine(count: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(HaloColor.ink3)
            HStack(spacing: 1) {
                Text(state.search).font(HaloFont.rowTitle).foregroundStyle(HaloColor.ink)
                if interactive && active { BlinkingCaret(height: 18) }
            }
            Spacer(minLength: 8)
        }
        .padding(.horizontal, ScriptListRow.inset)
        .frame(height: 32)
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
            .frame(height: ScriptListRow.height)
        } else {
            ScriptListRow(title: d.title, firstLine: stats.excerpt, duration: stats.isEmpty ? "" : stats.runTime,
                          selected: store.selectedID == d.id, live: store.liveID == d.id,
                          practice: stats.isEmpty || store.isLive || !interactive ? nil : { select(d.id); PracticeSession.shared.start(d) })
                .onTapGesture { select(d.id) }
                .simultaneousGesture(TapGesture(count: 2).onEnded { edit(d) })
                .contextMenu { menu(d) }
                .allowsHitTesting(interactive)
        }
    }

    @ViewBuilder
    private func menu(_ d: ScriptDocument) -> some View {
        Button(store.liveID == d.id ? "Stop" : "Go live") { goLive(d) }
            .disabled(ScriptStats(d, wpm: AppModel.shared.deskWPM).isEmpty && store.liveID != d.id)
        Button("Practice on camera") { PracticeSession.shared.start(d) }  // [Practice]
            .disabled(ScriptStats(d, wpm: AppModel.shared.deskWPM).isEmpty || store.isLive)
        if PracticeLibrary.shared.latest(for: d.id) != nil {
            Button("Watch last practice") { PracticePlaybackWindow.showLatest(for: d.id) }
        }
        Button("Edit") { edit(d) }
        Divider()
        Button("Rename") { select(d.id); state.renaming = d.id }
        Button("Duplicate") { AppModel.shared.duplicateDocument(d.id) }
        Button("Copy text") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(d.body, forType: .string)
        }
        Divider()
        Button("Delete", role: .destructive) { ScriptActions.delete(d.id) }
    }

    /// Empty library: the notch says the sentence; this is the one action under it.
    private var emptyAction: some View {
        Button("New script") { ScriptActions.newScript() }
            .buttonStyle(.haloQuiet)
            .haloArrive(store.docs.isEmpty)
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

    /// Keep something selected in the visible list, so the notch always has a script to preview.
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

/// Whether a file is being dragged over Home (the root's notch says "Drop it here…").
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
