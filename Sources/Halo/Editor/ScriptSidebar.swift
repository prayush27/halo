import AppKit
import SwiftUI
import UniformTypeIdentifiers
import HaloCore

/// The sidebar: search, then your scripts Notes-style (title, then run time and the first line), then whether
/// Halo is hidden from screen share. DESIGN-v2 §7.3. No numbers, no labels.
struct ScriptSidebar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var state = EditorState.shared
    @State private var dragging: UUID?
    @State private var hovered: UUID?
    @FocusState private var listFocused: Bool
    @FocusState private var searchFocused: Bool

    var body: some View {
        let wpm = model.deskWPM
        let docs = filtered
        VStack(alignment: .leading, spacing: 0) {
            header
            searchField
                .padding(.horizontal, 10).padding(.bottom, 12)
            ScrollView(.vertical) {
                VStack(spacing: 1) {
                    if docs.isEmpty { emptyLine }
                    ForEach(docs, id: \.id) { doc in
                        row(doc, stats: ScriptStats(doc, wpm: wpm))
                            .transition(HaloMotion.respecting(HaloMotion.settle) == nil ? .identity
                                        : .asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                    }
                }
                .padding(.horizontal, 6).padding(.bottom, 8)
            }
            .scrollIndicators(.never)
            Spacer(minLength: 0)
            footer
        }
        .sidebarSurface()
        .onDrop(of: [.text], isTargeted: nil) { _ in dragging = nil; return true }
        .focusable()
        .focusEffectDisabled()
        .focused($listFocused)
        .onKeyPress(.upArrow) { step(-1); return .handled }
        .onKeyPress(.downArrow) { step(1); return .handled }
        .onKeyPress(.delete) { ScriptActions.confirmDelete(); return .handled }
        .onKeyPress(.deleteForward) { ScriptActions.confirmDelete(); return .handled }
        .onKeyPress(.return) {
            if let id = model.selectedID { state.renaming = id }
            return .handled
        }
        .onChange(of: state.focusSearch) { _, f in if f { searchFocused = true; state.focusSearch = false } }
    }

    private var filtered: [ScriptDocument] {
        let q = state.search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return model.documents }
        return model.documents.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.body.localizedCaseInsensitiveContains(q) }
    }

    // MARK: Header and search

    /// The traffic lights sit at the top of the sidebar; the compose button sits level with them.
    private var header: some View {
        HStack {
            Spacer()
            Button { ScriptActions.newScript() } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(HaloColor.inkSecondary)
                    .frame(width: 28, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(QuietIconStyle())
            .help("New script (⌘N)")
            .accessibilityLabel("New script")
        }
        .padding(.horizontal, 8)
        .frame(height: 40, alignment: .top)
        .padding(.top, -1)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(HaloColor.inkTertiary)
            TextField("Search", text: $state.search)
                .textFieldStyle(.plain)
                .font(HaloType.sf(12.5))
                .foregroundStyle(HaloColor.ink)
                .focused($searchFocused)
                .onExitCommand { state.search = ""; searchFocused = false }
            if !state.search.isEmpty {
                Button { state.search = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11.5)).foregroundStyle(HaloColor.inkTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10).frame(height: 28)
        .background(Capsule().fill(HaloColor.well))
    }

    @ViewBuilder
    private var emptyLine: some View {
        let q = state.search.trimmingCharacters(in: .whitespaces)
        Text(q.isEmpty ? "No scripts yet." : "No scripts match “\(q)”.")
            .font(HaloType.sf(12.5)).foregroundStyle(HaloColor.inkTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.top, 4)
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ doc: ScriptDocument, stats: ScriptStats) -> some View {
        let selected = doc.id == model.selectedID
        Group {
            if state.renaming == doc.id {
                RenameRow(title: doc.title) { new in
                    if let new { model.renameDocument(doc.id, to: new) }
                    state.renaming = nil
                    listFocused = true
                }
            } else {
                RundownRow(index: 0, title: doc.title, mode: doc.mode == .points ? .points : .script,
                           detail: stats.excerpt, runTime: stats.runTime,
                           selected: selected, live: model.isLive(doc.id))
            }
        }
        .background {
            if !selected && hovered == doc.id {
                RoundedRectangle(cornerRadius: HaloRadius.row, style: .continuous).fill(HaloColor.ink.opacity(0.04))
            }
        }
        .opacity(dragging == doc.id ? 0.45 : 1)
        .onHover { h in hovered = h ? doc.id : (hovered == doc.id ? nil : hovered) }
        .onTapGesture(count: 2) { model.selectedID = doc.id; state.renaming = doc.id }
        .onTapGesture { model.selectedID = doc.id; listFocused = true }
        .onDrag {
            dragging = doc.id
            return NSItemProvider(object: doc.id.uuidString as NSString)
        }
        .onDrop(of: [.text], delegate: RowDrop(target: doc.id, model: model, dragging: $dragging))
        .contextMenu {
            Button(model.isLive(doc.id) ? "Stop" : "Go live") {
                if model.isLive(doc.id) { model.stop() } else { model.selectedID = doc.id; model.start(doc) }
            }
            Divider()
            Button("Rename") { state.renaming = doc.id }
            Button("Duplicate") { model.duplicateDocument(doc.id) }
            Button("Copy text") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(doc.body, forType: .string)
            }
            Divider()
            Button("Delete", role: .destructive) { ScriptActions.delete(doc.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let d = state.lastDeleted {
                HStack(spacing: 8) {
                    Text("Deleted “\(d.doc.title.isEmpty ? "Untitled" : d.doc.title)”")
                        .font(HaloType.sf(12)).foregroundStyle(HaloColor.inkSecondary).lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Undo") { ScriptActions.undoDelete() }
                        .buttonStyle(.plain).font(HaloType.sf(12, .semibold)).foregroundStyle(HaloColor.ink)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            HiddenStatusButton()
        }
        .padding(.horizontal, 6).padding(.bottom, 8)
    }

    // MARK: Actions

    private func step(_ d: Int) {
        let docs = filtered
        guard !docs.isEmpty else { return }
        let i = docs.firstIndex { $0.id == model.selectedID } ?? (d > 0 ? -1 : docs.count)
        model.selectedID = docs[max(0, min(docs.count - 1, i + d))].id
    }
}

// MARK: - Sidebar surface

extension View {
    /// The inset sidebar (macOS 26): Liquid Glass in the running app; a static stand-in in snapshots, because
    /// `cacheDisplay` can't capture glass.
    func sidebarSurface() -> some View { modifier(SidebarSurface()) }
}

private struct SidebarSurface: ViewModifier {
    @Environment(\.haloSnapshot) private var snapshot
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let s = RoundedRectangle(cornerRadius: 12, style: .continuous)
        if snapshot {
            content
                .background(s.fill(scheme == .dark ? Color(white: 0.13) : Color(white: 0.955)))
                .overlay(s.strokeBorder(HaloColor.hairline))
                .clipShape(s)
                .shadow(color: .black.opacity(scheme == .dark ? 0.3 : 0.06), radius: 8, y: 2)
        } else {
            content
                .clipShape(s)
                .glassEffect(.regular, in: s)
        }
    }
}

// MARK: - Shared actions

/// Library actions shared by the sidebar, the toolbar's "…" menu and the main menu.
@MainActor
enum ScriptActions {
    static func newScript(mode: PromptMode = .script) {
        withAnimation(HaloMotion.respecting(HaloMotion.settle)) { _ = AppModel.shared.newDocument(title: "", mode: mode) }
        EditorState.shared.search = ""
    }

    private static var window: NSWindow? { NSApp.keyWindow ?? NSApp.mainWindow }

    static func confirmDelete() {
        let model = AppModel.shared
        guard let id = model.selectedID, let doc = model.selectedDocument else { return }
        // Nothing to lose: delete an empty script without asking.
        if doc.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { delete(id); return }
        let a = NSAlert()
        a.messageText = "Delete “\(doc.title.isEmpty ? "Untitled" : doc.title)”?"
        a.informativeText = "You can undo this with ⌘Z."
        a.addButton(withTitle: "Delete")
        a.addButton(withTitle: "Cancel")
        a.buttons.first?.hasDestructiveAction = true
        let done: (NSApplication.ModalResponse) -> Void = { r in
            if r == .alertFirstButtonReturn { delete(id) }
        }
        if let w = window { a.beginSheetModal(for: w, completionHandler: done) } else { done(a.runModal()) }
    }

    static func delete(_ id: UUID) {
        let model = AppModel.shared, state = EditorState.shared
        if model.isLive(id) { model.stop() }
        guard let removed = withAnimation(HaloMotion.respecting(HaloMotion.settle), { model.removeDocument(id) }) else { return }
        withAnimation(HaloMotion.respecting(HaloMotion.settle)) { state.lastDeleted = removed }
        let undo = window?.undoManager
        undo?.registerUndo(withTarget: model) { m in
            MainActor.assumeIsolated {
                m.restoreDocument(removed.doc, at: removed.index)
                EditorState.shared.lastDeleted = nil
            }
        }
        undo?.setActionName("Delete Script")
        let rid = removed.doc.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            if state.lastDeleted?.doc.id == rid {
                withAnimation(HaloMotion.respecting(HaloMotion.settle)) { state.lastDeleted = nil }
            }
        }
    }

    static func undoDelete() {
        let state = EditorState.shared
        guard let d = state.lastDeleted else { return }
        withAnimation(HaloMotion.respecting(HaloMotion.settle)) {
            AppModel.shared.restoreDocument(d.doc, at: d.index)
            state.lastDeleted = nil
        }
        window?.undoManager?.removeAllActions(withTarget: AppModel.shared)
    }
}

// MARK: - Pieces

/// Text-free icon button: secondary ink, a neutral hover fill.
struct QuietIconStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { IconBody(configuration: configuration) }
    private struct IconBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hover = false
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: HaloRadius.control - 2, style: .continuous)
                    .fill(HaloColor.ink.opacity(configuration.isPressed ? 0.10 : (hover ? 0.06 : 0))))
                .onHover { hover = $0 }
        }
    }
}

/// Instant press-down, spring release. For small custom controls.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(configuration.isPressed ? nil : HaloMotion.respecting(HaloMotion.snap), value: configuration.isPressed)
    }
}

/// A row in rename mode: an inline field in the row's place.
private struct RenameRow: View {
    @State var title: String
    var done: (String?) -> Void
    @FocusState private var focus: Bool
    @State private var finished = false

    init(title: String, done: @escaping (String?) -> Void) {
        _title = State(initialValue: title); self.done = done
    }

    var body: some View {
        TextField("Untitled", text: $title)
            .textFieldStyle(.plain)
            .font(HaloType.sf(13, .semibold))
            .foregroundStyle(HaloColor.ink)
            .focused($focus)
            .onSubmit { finish(title) }
            .onExitCommand { finish(nil) }
            .padding(.horizontal, 10).frame(height: 50)
            .background(RoundedRectangle(cornerRadius: HaloRadius.row, style: .continuous).fill(HaloColor.page)
                .overlay(RoundedRectangle(cornerRadius: HaloRadius.row, style: .continuous).strokeBorder(HaloColor.hairlineStrong)))
            .onAppear { focus = true }
            .onChange(of: focus) { _, f in if !f { finish(title) } }
    }

    private func finish(_ t: String?) {
        guard !finished else { return }
        finished = true
        done(t)
    }
}

/// Live reorder: rows make room as you drag over them.
private struct RowDrop: DropDelegate {
    let target: UUID
    let model: AppModel
    @Binding var dragging: UUID?

    func dropEntered(info: DropInfo) {
        MainActor.assumeIsolated {
            guard let d = dragging, d != target, let to = model.documents.firstIndex(where: { $0.id == target }) else { return }
            withAnimation(HaloMotion.respecting(HaloMotion.snap)) { model.moveDocument(d, to: to) }
        }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        MainActor.assumeIsolated { dragging = nil }
        return true
    }
    func validateDrop(info: DropInfo) -> Bool { MainActor.assumeIsolated { dragging != nil } }
}
