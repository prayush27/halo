import AppKit
import Combine
import HaloCore

// Library operations the script desk needs that the core model doesn't have: reorder, duplicate, rename,
// delete-with-undo. Kept out of AppModel.swift so the live-session code there stays untouched.

@MainActor
extension AppModel {
    var selectedIndex: Int? { documents.firstIndex { $0.id == selectedID } }

    /// Moves one script to a new position in the rundown (the index renumbers, as on a real rundown).
    func moveDocument(_ id: UUID, to target: Int) {
        guard let from = documents.firstIndex(where: { $0.id == id }) else { return }
        let to = max(0, min(documents.count - 1, target))
        guard from != to else { return }
        let doc = documents.remove(at: from)
        documents.insert(doc, at: to)
        saveDocuments()
    }

    @discardableResult
    func duplicateDocument(_ id: UUID) -> ScriptDocument? {
        guard let i = documents.firstIndex(where: { $0.id == id }) else { return nil }
        let src = documents[i]
        let base = src.title.isEmpty ? "Untitled" : src.title
        let copy = ScriptDocument(title: "\(base) (copy)", body: src.body, mode: src.mode)
        documents.insert(copy, at: i + 1)
        ScriptNotes.shared[copy.id] = ScriptNotes.shared[src.id]
        selectedID = copy.id
        saveDocuments()
        return copy
    }

    func renameDocument(_ id: UUID, to title: String) {
        guard let i = documents.firstIndex(where: { $0.id == id }) else { return }
        documents[i].title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        documents[i].updatedAt = Date()
        saveDocuments()
    }

    /// Removes a script and returns what's needed to put it back. Unlike `deleteDocument`, the rundown may
    /// become empty (the desk then shows its empty-stage direction; the welcome script returns on next launch).
    @discardableResult
    func removeDocument(_ id: UUID) -> (doc: ScriptDocument, index: Int)? {
        guard let i = documents.firstIndex(where: { $0.id == id }) else { return nil }
        let doc = documents.remove(at: i)
        if selectedID == id {
            selectedID = documents.isEmpty ? nil : documents[min(i, documents.count - 1)].id
        }
        saveDocuments()
        return (doc, i)
    }

    func restoreDocument(_ doc: ScriptDocument, at index: Int) {
        guard !documents.contains(where: { $0.id == doc.id }) else { return }
        documents.insert(doc, at: max(0, min(index, documents.count)))
        selectedID = doc.id
        saveDocuments()
    }

    func setMode(_ mode: PromptMode, for id: UUID) {
        guard let i = documents.firstIndex(where: { $0.id == id }), documents[i].mode != mode else { return }
        documents[i].mode = mode
        documents[i].updatedAt = Date()
        saveDocuments()
    }

    /// The pace used for every estimate on the desk (the steady-scroll speed, 140 wpm by default).
    var deskWPM: Double { max(60, min(260, settings.autoScrollWPM)) }

    /// Starts the selected script (saving it first) or cuts if already live on it.
    func goLiveWithSelection() {
        guard let doc = selectedDocument else { return }
        start(doc)
    }

    /// True when the live session is running this document (not slide notes or another script).
    func isLive(_ id: UUID) -> Bool { isLive && liveDocument?.id == id }
}

// MARK: - Stats

/// Numbers for one script, computed the same way the tracker reads it (stage directions don't count).
struct ScriptStats {
    let mode: PromptMode
    let words: Int
    let points: Int
    let seconds: TimeInterval

    init(_ doc: ScriptDocument, wpm: Double) {
        mode = doc.mode
        words = TextNormalizer.tokenize(doc.body).count
        points = doc.points.count
        seconds = Double(words) / wpm * 60
    }

    var isEmpty: Bool { mode == .points ? points == 0 : words == 0 }

    /// "4:22" for scripts. Talking points have no fixed length, so they show a rule.
    var runTime: String { mode == .points ? "—" : HaloFormat.runTime(seconds) }

    var detail: String {
        switch mode {
        case .script: words == 0 ? "Script · empty" : "Script · \(words.formatted()) word\(words == 1 ? "" : "s")"
        case .points: points == 0 ? "Talking points · none yet" : "Talking points · \(points)"
        }
    }
}

// MARK: - Notes (the optional line under the title)

/// The short note under a script's title ("For the leadership sync · Thursday"). Stored beside the library,
/// keyed by script id, so the shared ScriptDocument format doesn't change.
@MainActor
final class ScriptNotes: ObservableObject {
    static let shared = ScriptNotes()
    private static let key = "halo.scriptNotes.v1"

    @Published private var notes: [String: String]
    /// Snapshot runs set this so sample notes never touch the user's defaults.
    var ephemeral = false

    private init() {
        notes = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    subscript(id: UUID) -> String {
        get { notes[id.uuidString] ?? "" }
        set {
            let v = newValue
            if v.isEmpty { notes.removeValue(forKey: id.uuidString) } else { notes[id.uuidString] = v }
            if !ephemeral { UserDefaults.standard.set(notes, forKey: Self.key) }
        }
    }
}
