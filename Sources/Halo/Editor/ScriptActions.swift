import AppKit
import SwiftUI
import HaloCore

// MARK: - Shared actions

/// Library actions shared by Home, the editor's "…" menu and the main menu.
@MainActor
enum ScriptActions {
    /// A new empty script. It opens straight in the editor (`MainNavigation` watches for it).
    static func newScript(mode: PromptMode = .script) {
        withAnimation(HaloMotion.ui) { _ = AppModel.shared.newDocument(title: "", mode: mode) }
        EditorState.shared.search = ""
    }

    private static var window: NSWindow? { NSApp.keyWindow ?? NSApp.mainWindow }

    /// Asks first (unless the script is empty), then deletes with undo.
    static func confirmDelete() {
        let model = AppModel.shared
        guard let id = model.selectedID, let doc = model.selectedDocument else { return }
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

    /// Deletes now; Home shows "“…” deleted  Undo" for a few seconds, and ⌘Z works.
    static func delete(_ id: UUID) {
        let model = AppModel.shared, state = EditorState.shared
        if model.isLive(id) { model.stop() }
        guard let removed = withAnimation(HaloMotion.ui, { model.removeDocument(id) }) else { return }
        state.lastDeleted = removed
        let undo = window?.undoManager
        undo?.registerUndo(withTarget: model) { m in
            MainActor.assumeIsolated {
                m.restoreDocument(removed.doc, at: removed.index)
                EditorState.shared.lastDeleted = nil
            }
        }
        undo?.setActionName("Delete Script")
        let rid = removed.doc.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            if state.lastDeleted?.doc.id == rid { state.lastDeleted = nil }
        }
    }

    static func undoDelete() {
        let state = EditorState.shared
        guard let d = state.lastDeleted else { return }
        withAnimation(HaloMotion.ui) {
            AppModel.shared.restoreDocument(d.doc, at: d.index)
        }
        state.lastDeleted = nil
        window?.undoManager?.removeAllActions(withTarget: AppModel.shared)
    }
}

// MARK: - Rename

/// A list row in rename mode: an inline field in the row's place, same type as the row title.
struct RenameField: View {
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
            .font(LightType.rowTitle)
            .foregroundStyle(HaloColor.ink)
            .focused($focus)
            .onSubmit { finish(title) }
            .onExitCommand { finish(nil) }
            .padding(.horizontal, LibraryRow.inset)
            .frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: LibraryRow.radius, style: .continuous).fill(HaloColor.selected))
            .onAppear { focus = true }
            .onChange(of: focus) { _, f in if !f { finish(title) } }
    }

    private func finish(_ t: String?) {
        guard !finished else { return }
        finished = true
        done(t)
    }
}
