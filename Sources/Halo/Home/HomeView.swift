import AppKit
import SwiftUI
import HaloCore

/// Home (DESIGN-v2 §7.2): the first screen of the main window. "Continue where you left off" on top, then
/// every script as a sheet of paper. Built from `HomeMock`, wired to the real library.
struct HomeView: View {
    /// False inside the launch animation: a still picture of Home (no hover, no keyboard, no frames).
    var interactive = true
    /// Snapshot: draw the window notch open.
    var notchOpen = false
    /// False while the editor covers Home (it stays alive underneath): no focus, no shortcuts.
    var active = true
    /// Snapshots: draw the window notch dropped open.
    static var forceNotchOpen = false

    @ObservedObject private var store = HomeStore.shared
    @ObservedObject private var progress = ReadingProgress.shared
    @ObservedObject private var notes = ScriptNotes.shared
    @ObservedObject private var sync = SlideSync.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.homeHiddenSheet) private var hiddenSheet
    @Environment(\.homeHiddenHero) private var hiddenHero

    @State private var focusIndex: Int?
    @State private var columns = 5
    @State private var searching = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @FocusState private var gridFocused: Bool
    @State private var dropTargeted = false
    @State private var toast: (text: String, undo: () -> Void)?
    @State private var toastTask: Task<Void, Never>?

    private let nav = MainNavigation.shared
    private static let gap = CGSize(width: 22, height: 26)

    var body: some View {
        let cont = store.continueDoc
        let scripts = filteredScripts
        GeometryReader { geo in
            ZStack(alignment: .top) {
                HaloColor.canvas
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 44) {
                            if query.isEmpty {
                                if let cont { continueSection(cont, width: geo.size.width) }
                                else { emptyHero(width: geo.size.width) }
                            }
                            scriptsSection(scripts)
                        }
                        .padding(.horizontal, 48)
                        .padding(.top, 76)
                        .padding(.bottom, 48)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollIndicators(.automatic)
                    .scrollDisabled(!interactive)
                    .onChange(of: focusIndex) { _, i in
                        guard let i, i >= 3, i - 3 < scripts.count else { return }
                        proxy.scrollTo(scripts[i - 3].id, anchor: nil)
                    }
                    .onReceive(NotificationCenter.default.publisher(for: .haloHomeReveal)) { n in
                        if let id = n.object as? UUID { proxy.scrollTo(id, anchor: nil) }
                    }
                }
                topBar(cont)
                if let toast {
                    VStack {
                        Spacer()
                        UndoToast(text: toast.text) { toast.undo(); dismissToast() }
                            .padding(.bottom, 22)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                hiddenShortcuts(cont)
            }
            .onChange(of: geo.size.width, initial: true) { _, w in
                columns = max(3, Int((w - 96 + Self.gap.width) / (SheetTile<EmptyView>.size.width + Self.gap.width)))
            }
        }
        .ignoresSafeArea()
        .focusable(interactive && active)
        .focused($gridFocused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { press in interactive && active ? handleKey(press, scripts) : .ignored }
        .onPasteCommand(of: [.plainText, .utf8PlainText]) { providers in pasteNewScript(providers) }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { IntegrationUI.handleDrop($0) }
        .onAppear {
            guard interactive else { return }
            gridFocused = true
            syncSelection(cont)
        }
        .onChange(of: cont?.id) { _, _ in syncSelection(cont) }
        .onChange(of: active) { _, a in if a { gridFocused = true; syncSelection(cont) } }
        .animation(HaloMotion.respecting(HaloMotion.settle), value: toast?.text)
        .environment(\.haloSnapshot, interactive ? envSnapshot : true)
    }

    @Environment(\.haloSnapshot) private var envSnapshot

    // MARK: Top bar

    private func topBar(_ cont: ScriptDocument?) -> some View {
        let s = cont.map(store.summary)
        let leftOff = cont.flatMap { progress[$0.id]?.word } ?? 0
        let lines = s?.nextLines(from: leftOff) ?? []
        return ZStack(alignment: .top) {
            if interactive { WindowDragStrip().frame(height: 52) }
            HomeWindowNotch(lines: lines, lit: store.isLive, enabled: cont != nil && interactive,
                            onGo: { if let cont { goLive(cont) } }, forceOpen: notchOpen || Self.forceNotchOpen)
            HStack(spacing: 10) {
                Spacer()
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        SharePill(hidden: store.hideFromShare) { InvisibilityCheck.runAndPresent() }
                        if searching {
                            HomeSearchField(text: $query, focus: $searchFocused) { closeSearch() }
                                .transition(.opacity.combined(with: .scale(0.9, anchor: .trailing)))
                        } else {
                            GlassIconButton(symbol: "magnifyingglass", size: 30) { openSearch() }
                                .help("Search scripts (⌘F)")
                        }
                        GlassIconButton(symbol: "gearshape", size: 30) {
                            (NSApp.delegate as? AppDelegate)?.showSettings()
                        }
                        .help("Settings (⌘,)")
                    }
                }
            }
            .padding(.trailing, 14).padding(.top, 11)
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    // MARK: Continue

    private func heroPageWidth(_ width: CGFloat) -> CGFloat {
        min(680, max(440, (width - 96 - 40) * 0.585))
    }

    private func continueSection(_ doc: ScriptDocument, width: CGFloat) -> some View {
        let s = store.summary(doc)
        let p = progress[doc.id]
        let hero = s.heroLines(leftOffWord: p?.word)
        let pageW = heroPageWidth(width)
        let note = notes[doc.id]
        let started = (p?.fraction ?? 0) > 0
        return HStack(alignment: .top, spacing: 40) {
            Button { nav.openEditor(id: doc.id, from: nav.heroFrame?.rect) } label: {
                ScriptPage(lines: hero.lines, points: doc.mode == .points, leftOff: hero.mark, size: 18, padding: 32)
                    .frame(width: pageW, height: 296)
            }
            .buttonStyle(HeroPageStyle())
            .opacity(hiddenHero ? 0 : 1)
            .help("Edit")
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(mainRootSpace)) } action: { r in
                if interactive { nav.heroFrame = (doc.id, r) }
            }
            .contextMenu { scriptMenu(doc) }

            VStack(alignment: .leading, spacing: 0) {
                Text(started ? "Continue where you left off" : "Pick up where you were")
                    .font(HaloType.sf(13, .medium))
                    .foregroundStyle(started ? HaloColor.haloInk : HaloColor.inkSecondary)
                    .padding(.bottom, 8)
                Text(s.displayTitle).haloText(.headline).foregroundStyle(HaloColor.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if !note.isEmpty {
                    Text(note).font(HaloType.sf(13)).foregroundStyle(HaloColor.inkSecondary)
                        .lineLimit(1)
                        .padding(.top, 5)
                }
                HStack(spacing: 28) {
                    if doc.mode == .points {
                        Readout("Points", "\(s.points.count)")
                        Readout("Covered", "\(p?.covered ?? 0)")
                    } else {
                        Readout("Run time", s.runTime)
                        Readout("Words", s.words.count.formatted())
                        Readout("Read so far", "\(Int(((p?.fraction ?? 0) * 100).rounded()))%")
                    }
                }
                .padding(.top, 24)
                HStack(spacing: 10) {
                    HomeGoLive(docID: doc.id) { goLive(doc) }
                    Button("Edit") { nav.openEditor(id: doc.id, from: nav.heroFrame?.rect) }
                        .buttonStyle(.haloSecondary)
                }
                .padding(.top, 28)
                Spacer(minLength: 16)
                statusLines
            }
            .frame(height: 296, alignment: .topLeading)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var statusLines: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let app = store.slideApp {
                if sync.isFollowing {
                    StatusItem(symbol: "play.rectangle", text: "\(app.name) is open. Slides will follow along.", ok: true)
                } else {
                    HStack(spacing: 8) {
                        StatusItem(symbol: "play.rectangle", text: "\(app.name) is open.")
                        Button("Follow slides") { sync.start() }
                            .buttonStyle(.plain)
                            .font(HaloType.sf(12, .medium)).foregroundStyle(HaloColor.ink)
                            .help("Show the current slide's presenter notes in the prompter")
                    }
                }
            }
            if let mic = store.micName {
                StatusItem(symbol: "mic", text: mic)
            }
        }
    }

    /// No scripts at all: the hero is a blank sheet you can start typing on.
    private func emptyHero(width: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 40) {
            Button { newScript(.script) } label: {
                VStack(alignment: .leading) {
                    HStack(spacing: 0) {
                        BlinkingCaret(height: 24)
                        Text(" Start typing").font(HaloType.serif(18)).foregroundStyle(HaloColor.inkTertiary)
                    }
                    Spacer()
                }
                .padding(32)
                .frame(width: heroPageWidth(width), height: 296, alignment: .topLeading)
                .haloSurface(.page)
            }
            .buttonStyle(HeroPageStyle())
            VStack(alignment: .leading, spacing: 0) {
                Text("No scripts yet").haloText(.headline).foregroundStyle(HaloColor.ink)
                Text("Paste a script, or type one. Halo will read along with you.")
                    .font(HaloType.sf(13)).foregroundStyle(HaloColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                HStack(spacing: 10) {
                    Button("New script") { newScript(.script) }.buttonStyle(.haloPrimary)
                    Button("Import…") { IntegrationUI.showImportPanel() }.buttonStyle(.haloSecondary)
                }
                .padding(.top, 24)
                Spacer(minLength: 16)
                statusLines
            }
            .frame(maxWidth: 360, alignment: .leading)
            .frame(height: 296, alignment: .topLeading)
            Spacer(minLength: 0)
        }
    }

    // MARK: Scripts

    private var filteredScripts: [ScriptDocument] {
        let all = store.sortedDocs
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.body.localizedCaseInsensitiveContains(q) }
    }

    private func scriptsSection(_ scripts: [ScriptDocument]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                if query.isEmpty {
                    Text("Scripts").haloText(.title).foregroundStyle(HaloColor.ink)
                } else {
                    Text(scripts.isEmpty ? "Nothing matches “\(query)”" : "Matching “\(query)”")
                        .haloText(.title).foregroundStyle(HaloColor.ink)
                }
                Spacer()
                if store.docs.count > 1 { SortMenu(sort: $store.sort) }
            }
            let cols = Array(repeating: GridItem(.fixed(SheetTile<EmptyView>.size.width), spacing: Self.gap.width, alignment: .topLeading),
                             count: columns)
            LazyVGrid(columns: cols, alignment: .leading, spacing: Self.gap.height) {
                if query.isEmpty {
                    SheetTile(title: "New script", meta: "⌘N", focused: focusIndex == 0, action: { newScript(.script) }) {
                        BlankPage(kind: .script)
                    }
                    SheetTile(title: "New talking points", meta: "⇧⌘N", focused: focusIndex == 1, action: { newScript(.points) }) {
                        BlankPage(kind: .points)
                    }
                    SheetTile(title: "Import", meta: "Keynote, PowerPoint, Word, text", focused: focusIndex == 2, lift: false,
                              action: { IntegrationUI.showImportPanel() }) {
                        ImportWell(targeted: dropTargeted)
                    }
                    .help("Choose a file, or drop one here (⌘O)")
                }
                ForEach(Array(scripts.enumerated()), id: \.element.id) { i, d in
                    scriptTile(d, index: i + (query.isEmpty ? 3 : 0))
                }
            }
        }
    }

    private func scriptTile(_ d: ScriptDocument, index: Int) -> some View {
        let s = store.summary(d)
        return SheetTile(title: s.displayTitle, meta: s.meta(d.updatedAt), focused: focusIndex == index,
                         action: { open(d) }) {
            ScriptPage(lines: s.thumbLines, points: d.mode == .points)
                .overlay(alignment: .topTrailing) {
                    if store.liveID == d.id { HaloRing(lit: true, size: 10, lineWidth: 1.8).padding(10) }
                }
        }
        .opacity(hiddenSheet == d.id && !hiddenHero ? 0 : 1)
        .id(d.id)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(mainRootSpace)) } action: { r in
            if interactive {
                nav.sheetFrames[d.id] = CGRect(origin: r.origin, size: SheetTile<EmptyView>.size)
            }
        }
        .contextMenu { scriptMenu(d) }
    }

    @ViewBuilder
    private func scriptMenu(_ d: ScriptDocument) -> some View {
        Button("Open") { open(d) }
        Button(store.liveID == d.id ? "Stop" : "Go live") {
            store.liveID == d.id ? AppModel.shared.stop() : goLive(d)
        }
        .disabled(store.summary(d).isEmpty)
        Divider()
        Button("Rename…") { rename(d) }
        Button("Duplicate") { AppModel.shared.duplicateDocument(d.id); syncSelection(store.continueDoc) }
        Divider()
        Button("Delete", role: .destructive) { delete(d) }
    }

    // MARK: Actions

    private func open(_ d: ScriptDocument) { nav.openEditor(id: d.id) }

    private func goLive(_ d: ScriptDocument) {
        let m = AppModel.shared
        if store.liveID == d.id { m.stop(); return }
        m.selectedID = d.id
        m.start(d)
        // Resume where you left off (unless that was the end).
        if d.mode == .script, let p = progress[d.id], !p.finished, p.word > 0 { m.jump(toWord: p.word) }
    }

    private func newScript(_ mode: PromptMode) {
        let doc = AppModel.shared.newDocument(title: "", mode: mode)
        nav.openEditor(id: doc.id)
    }

    private func delete(_ d: ScriptDocument) {
        let m = AppModel.shared
        if m.isLive(d.id) { m.stop() }
        guard let removed = m.removeDocument(d.id) else { return }
        let restore = {
            m.restoreDocument(removed.doc, at: removed.index)
        }
        if let um = MainWindow.window?.undoManager {
            um.registerUndo(withTarget: m) { _ in MainActor.assumeIsolated { restore() } }
            um.setActionName("Delete Script")
        }
        let name = removed.doc.title.isEmpty ? "Untitled" : removed.doc.title
        toastTask?.cancel()
        toast = ("“\(name)” deleted", {
            if let um = MainWindow.window?.undoManager, um.canUndo, um.undoActionName == "Delete Script" { um.undo() }
            else { restore() }
        })
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { dismissToast() }
        }
    }

    private func dismissToast() {
        toastTask?.cancel()
        toast = nil
    }

    private func rename(_ d: ScriptDocument) {
        let a = NSAlert()
        a.messageText = "Rename script"
        let f = NSTextField(string: d.title)
        f.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        f.placeholderString = "Untitled"
        a.accessoryView = f
        a.addButton(withTitle: "Rename")
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = f
        guard let w = MainWindow.window else { return }
        a.beginSheetModal(for: w) { r in
            if r == .alertFirstButtonReturn { AppModel.shared.renameDocument(d.id, to: f.stringValue) }
        }
    }

    private func pasteNewScript(_ providers: [NSItemProvider]) {
        guard nav.isHome, let text = NSPasteboard.general.string(forType: .string) else { return }
        let body = PasteCleaner.clean(text)
        guard !body.isEmpty else { return }
        let doc = AppModel.shared.newDocument(title: "", body: body)
        nav.openEditor(id: doc.id)
    }

    /// ⌘↩ (the menu's Go live) acts on the selected script: on Home that's the Continue script.
    private func syncSelection(_ cont: ScriptDocument?) {
        guard interactive, nav.isHome, let cont else { return }
        if AppModel.shared.selectedID != cont.id { AppModel.shared.selectedID = cont.id }
    }

    private func openSearch() {
        withAnimation(HaloMotion.respecting(HaloMotion.snap)) { searching = true }
        DispatchQueue.main.async { searchFocused = true }
    }

    private func closeSearch() {
        withAnimation(HaloMotion.respecting(HaloMotion.snap)) { searching = false }
        query = ""
        gridFocused = true
    }

    // MARK: Keyboard

    /// Shortcuts that aren't in the menu bar (⇧⌘N, ⌘F, ⌘O also works from the File menu).
    private func hiddenShortcuts(_ cont: ScriptDocument?) -> some View {
        ZStack {
            Button("") { newScript(.points) }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("") { openSearch() }.keyboardShortcut("f", modifiers: .command)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .disabled(!interactive || !active)
    }

    private func handleKey(_ press: KeyPress, _ scripts: [ScriptDocument]) -> KeyPress.Result {
        guard press.modifiers.subtracting([.numericPad, .function]).isEmpty else { return .ignored }
        let first = query.isEmpty ? 0 : 3
        let count = 3 + scripts.count
        func move(_ d: Int) -> KeyPress.Result {
            guard let cur = focusIndex else { focusIndex = scripts.isEmpty ? first : 3; return .handled }
            let next = cur + d
            if next >= first, next < count { focusIndex = next }
            return .handled
        }
        switch press.key {
        case .leftArrow: return move(-1)
        case .rightArrow: return move(1)
        case .upArrow: return move(-columns)
        case .downArrow: return move(columns)
        case .return, .space:
            guard let i = focusIndex else { return .ignored }
            switch i {
            case 0: newScript(.script)
            case 1: newScript(.points)
            case 2: IntegrationUI.showImportPanel()
            default: if i - 3 < scripts.count { open(scripts[i - 3]) }
            }
            return .handled
        case .delete, .deleteForward:
            guard let i = focusIndex, i >= 3, i - 3 < scripts.count else { return .ignored }
            delete(scripts[i - 3])
            focusIndex = min(i, count - 2)
            return .handled
        case .escape:
            if searching { closeSearch(); return .handled }
            if focusIndex != nil { focusIndex = nil; return .handled }
            return .ignored
        default:
            return .ignored
        }
    }
}

extension Notification.Name {
    /// Scroll Home so the sheet with this id (object: UUID) is visible (before the reverse zoom).
    static let haloHomeReveal = Notification.Name("halo.home.reveal")
}

// MARK: - Small pieces

/// Go live for the hero. Observes the model only here, so the elapsed time ticking doesn't re-render Home.
private struct HomeGoLive: View {
    @ObservedObject private var model = AppModel.shared
    var docID: UUID
    var action: () -> Void
    var body: some View {
        GoLiveButton(isLive: model.isLive(docID), elapsed: model.elapsed, action: action)
            .help(model.isLive(docID) ? "Stop (⌘.)" : "Go live (⌘↩)")
    }
}

/// The hero page: lifts a little on hover like the sheets.
private struct HeroPageStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { HeroBody(configuration: configuration) }
    private struct HeroBody: View {
        let configuration: Configuration
        @State private var hover = false
        @Environment(\.colorScheme) private var scheme
        var body: some View {
            configuration.label
                .shadow(color: .black.opacity(hover ? (scheme == .dark ? 0.45 : 0.10) : 0), radius: hover ? 18 : 6, y: hover ? 8 : 2)
                .offset(y: hover && !configuration.isPressed ? -2 : 0)
                .scaleEffect(configuration.isPressed ? 0.995 : 1)
                .animation(HaloMotion.respecting(HaloMotion.snap), value: hover)
                .animation(configuration.isPressed ? nil : HaloMotion.respecting(HaloMotion.snap), value: configuration.isPressed)
                .onHover { hover = $0 }
        }
    }
}

/// A text caret that blinks like the system's (empty-library hero).
struct BlinkingCaret: View {
    var height: CGFloat
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.53)) { ctx in
            let on = Int(ctx.date.timeIntervalSinceReferenceDate / 0.53) % 2 == 0
            Capsule().fill(HaloColor.ink).frame(width: 1.5, height: height).opacity(on ? 1 : 0)
        }
    }
}
