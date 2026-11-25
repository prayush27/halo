import AppKit
import SwiftUI
import UniformTypeIdentifiers
import HaloCore

/// The console on the left: wordmark, the rundown of scripts with running times, and the share status.
struct RundownSidebar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var check = HiddenCheck.shared
    @State private var renaming: UUID?
    @State private var dragging: UUID?
    @State private var hovered: UUID?
    @State private var lastDeleted: (doc: ScriptDocument, index: Int)?
    @FocusState private var focused: Bool

    var body: some View {
        let wpm = model.deskWPM
        let stats = model.documents.map { ScriptStats($0, wpm: wpm) }
        let total = zip(model.documents, stats).reduce(0.0) { $0 + ($1.0.mode == .script ? $1.1.seconds : 0) }

        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 38) // traffic lights sit here, on the console
            HStack(alignment: .firstTextBaseline) {
                Text("Halo").font(HaloType.display(27)).tracking(-0.3).foregroundStyle(HaloColor.ink)
                Spacer()
                NewScriptKey { newScript() }
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
            .padding(.horizontal, 18)

            HStack {
                SlateLabel("Rundown")
                Spacer()
                SlateLabel("\(model.documents.count) script\(model.documents.count == 1 ? "" : "s") · \(HaloFormat.runTime(total))")
            }
            .padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 8)

            ScrollView(.vertical) {
                VStack(spacing: 2) {
                    if model.documents.isEmpty {
                        Text("Nothing in the rundown. ⌘N starts a script.")
                            .font(HaloType.manuscript(14, italic: true)).foregroundStyle(HaloColor.inkTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8).padding(.top, 6)
                    }
                    ForEach(Array(model.documents.enumerated()), id: \.element.id) { i, doc in
                        row(doc, index: i, stats: stats[i])
                            .transition(HaloMotion.respecting(HaloMotion.settle) == nil ? .identity
                                        : .asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 2)
            }
            .scrollIndicators(.never)

            Spacer(minLength: 0)
            footer
        }
        .haloSurface(.chrome)
        .onDrop(of: [.text], isTargeted: nil) { _ in dragging = nil; return true }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(.upArrow) { step(-1); return .handled }
        .onKeyPress(.downArrow) { step(1); return .handled }
        .onKeyPress(.delete) { confirmDelete(); return .handled }
        .onKeyPress(.deleteForward) { confirmDelete(); return .handled }
        .onKeyPress(.return) {
            if let id = model.selectedID { renaming = id }
            return .handled
        }
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ doc: ScriptDocument, index i: Int, stats: ScriptStats) -> some View {
        let selected = doc.id == model.selectedID
        Group {
            if renaming == doc.id {
                RenameRow(index: i + 1, title: doc.title) { new in
                    if let new { model.renameDocument(doc.id, to: new) }
                    renaming = nil
                    focused = true
                }
            } else {
                RundownRow(index: i + 1, title: doc.title, mode: doc.mode == .points ? .points : .script,
                           detail: stats.detail, runTime: stats.isEmpty && doc.mode == .script ? "0:00" : stats.runTime,
                           selected: selected, live: model.isLive(doc.id))
            }
        }
        .background {
            if !selected && hovered == doc.id {
                RoundedRectangle(cornerRadius: HaloRadius.row, style: .continuous).fill(HaloColor.ink.opacity(0.04))
            }
        }
        .opacity(dragging == doc.id ? 0.45 : 1)
        .onHover { h in withAnimation(HaloMotion.hover) { hovered = h ? doc.id : (hovered == doc.id ? nil : hovered) } }
        .onTapGesture(count: 2) { model.selectedID = doc.id; renaming = doc.id }
        .onTapGesture { model.selectedID = doc.id; focused = true }
        .onDrag {
            dragging = doc.id
            return NSItemProvider(object: doc.id.uuidString as NSString)
        }
        .onDrop(of: [.text], delegate: RowDrop(target: doc.id, model: model, dragging: $dragging))
        .contextMenu {
            Button("Rename") { renaming = doc.id }
            Button("Duplicate") { model.duplicateDocument(doc.id) }
            Button(model.isLive(doc.id) ? "Cut" : "Go live with this") {
                if model.isLive(doc.id) { model.stop() } else { model.selectedID = doc.id; model.start(doc) }
            }
            Button("Copy text") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(doc.body, forType: .string)
            }
            Divider()
            Button("Delete", role: .destructive) { delete(doc.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let d = lastDeleted {
                HStack(spacing: 8) {
                    Text("Cut “\(d.doc.title.isEmpty ? "Untitled" : d.doc.title)” from the rundown.")
                        .font(HaloType.ui(11.5)).foregroundStyle(HaloColor.inkSecondary).lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Undo") { undoDelete() }
                        .buttonStyle(.plain).font(HaloType.ui(11.5, .medium)).foregroundStyle(HaloColor.cueInk)
                }
                .padding(.horizontal, 18).padding(.vertical, 10)
                .overlay(alignment: .top) { HaloRule() }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            HStack(spacing: 8) {
                ShareStatusDot()
                Text(check.footerText).font(HaloType.ui(11.5)).foregroundStyle(HaloColor.inkSecondary).lineLimit(1)
                Spacer(minLength: 4)
                Button(check.running ? "…" : "Check") { check.run(from: .footer) }
                    .buttonStyle(CueLinkStyle())
                    .disabled(check.running)
                    .popover(isPresented: Binding(get: { check.presented == .footer }, set: { if !$0 { check.presented = nil } }),
                             arrowEdge: .top) { HiddenCheckResultView() }
            }
            .padding(.horizontal, 18).frame(height: 44)
            .overlay(alignment: .top) { HaloRule() }
        }
    }

    // MARK: Actions

    private func newScript() {
        withAnimation(HaloMotion.respecting(HaloMotion.settle)) { _ = model.newDocument(title: "") }
    }

    private func step(_ d: Int) {
        guard !model.documents.isEmpty else { return }
        let i = model.selectedIndex ?? (d > 0 ? -1 : model.documents.count)
        model.selectedID = model.documents[max(0, min(model.documents.count - 1, i + d))].id
    }

    private func confirmDelete() {
        guard let id = model.selectedID, let doc = model.selectedDocument else { return }
        let a = NSAlert()
        a.messageText = "Cut “\(doc.title.isEmpty ? "Untitled" : doc.title)” from the rundown?"
        a.informativeText = "You can bring it back with ⌘Z."
        a.addButton(withTitle: "Delete")
        a.addButton(withTitle: "Keep it")
        a.buttons.first?.hasDestructiveAction = true
        let done: (NSApplication.ModalResponse) -> Void = { r in
            if r == .alertFirstButtonReturn { delete(id) }
        }
        if let w = MainWindow.window { a.beginSheetModal(for: w, completionHandler: done) } else { done(a.runModal()) }
    }

    private func delete(_ id: UUID) {
        if model.isLive(id) { model.stop() }
        guard let removed = withAnimation(HaloMotion.respecting(HaloMotion.settle), { model.removeDocument(id) }) else { return }
        withAnimation(HaloMotion.respecting(HaloMotion.settle)) { lastDeleted = removed }
        MainWindow.window?.undoManager?.registerUndo(withTarget: model) { m in
            MainActor.assumeIsolated { m.restoreDocument(removed.doc, at: removed.index) }
        }
        MainWindow.window?.undoManager?.setActionName("Delete Script")
        let id = removed.doc.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            if lastDeleted?.doc.id == id { withAnimation(HaloMotion.respecting(HaloMotion.settle)) { lastDeleted = nil } }
        }
    }

    private func undoDelete() {
        guard let d = lastDeleted else { return }
        withAnimation(HaloMotion.respecting(HaloMotion.settle)) {
            model.restoreDocument(d.doc, at: d.index)
            lastDeleted = nil
        }
        MainWindow.window?.undoManager?.removeAllActions(withTarget: model)
    }
}

// MARK: - Pieces

/// The ⌘N keycap doubles as the New button (hover lifts it onto a raised fill).
private struct NewScriptKey: View {
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Keycap("⌘", "N")
                .padding(3)
                .background(RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous)
                    .fill(hover ? HaloColor.ink.opacity(0.06) : .clear))
        }
        .buttonStyle(PressableStyle())
        .onHover { h in withAnimation(HaloMotion.hover) { hover = h } }
        .help("New script (⌘N)")
        .accessibilityLabel("New script")
    }
}

/// Instant press-down, spring release. For small custom controls.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(configuration.isPressed ? nil : HaloMotion.snap, value: configuration.isPressed)
    }
}

/// A cue-ink text link ("Check") with hover underline.
struct CueLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Link(configuration: configuration) }
    private struct Link: View {
        let configuration: ButtonStyleConfiguration
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .font(HaloType.ui(11.5, .medium))
                .foregroundStyle(HaloColor.cueInk)
                .underline(hover && enabled, color: HaloColor.cueInk.opacity(0.5))
                .opacity(configuration.isPressed ? 0.6 : (enabled ? 1 : 0.5))
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

/// A row in rename mode: same index column, an inline field in the row's place.
private struct RenameRow: View {
    var index: Int
    @State var title: String
    var done: (String?) -> Void
    @FocusState private var focus: Bool

    init(index: Int, title: String, done: @escaping (String?) -> Void) {
        self.index = index; _title = State(initialValue: title); self.done = done
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(String(format: "%02d", index)).font(HaloType.mono(11, .medium)).foregroundStyle(HaloColor.cueInk)
                .frame(width: 20, alignment: .leading)
            TextField("Untitled", text: $title)
                .textFieldStyle(.plain)
                .font(HaloType.ui(13, .semibold))
                .foregroundStyle(HaloColor.ink)
                .focused($focus)
                .onSubmit { done(title) }
                .onExitCommand { done(nil) }
        }
        .padding(.horizontal, 10).frame(height: 50)
        .background(RoundedRectangle(cornerRadius: HaloRadius.row, style: .continuous).fill(HaloColor.page)
            .overlay(RoundedRectangle(cornerRadius: HaloRadius.row, style: .continuous).strokeBorder(HaloColor.cue.opacity(0.7))))
        .onAppear { focus = true }
        .onChange(of: focus) { _, f in if !f { done(title) } }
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
