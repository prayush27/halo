import AppKit
import SwiftUI
import HaloCore

// The editor (DESIGN-v3): the same window, the list slid away, a plain writing surface at full width.
// Title in 22 Semibold, a quiet "Script / Talking points" text toggle under it, the body in SF Pro Text 17
// at a 640 pt measure. The window notch (drawn by MainRootView) stays at the top as the go-live control.
// One line at the bottom: "612 words · about 4 min". Follow mode and everything else live in menus.

/// Editor UI state that more than one view (and the menus) touch.
@MainActor
final class EditorState: ObservableObject {
    static let shared = EditorState()
    /// Home's type-to-filter query.
    @Published var search = ""
    /// Set by Edit ▸ Find ▸ Search scripts: Home takes focus for typing.
    @Published var focusSearch = false
    /// The script being renamed (inline in the list, or the title field in the editor).
    @Published var renaming: UUID?
    @Published var lastDeleted: (doc: ScriptDocument, index: Int)?
}

struct EditorView: View {
    @EnvironmentObject var model: AppModel
    let docID: UUID
    @ObservedObject private var places = ReadingPlaces.shared
    @State private var dropTargeted = false

    var body: some View {
        ZStack(alignment: .top) {
            HaloColor.window
            if let doc = model.documents.first(where: { $0.id == docID }) {
                ManuscriptEditor(text: doc.body, mode: doc.mode,
                                 liveParagraph: liveParagraph(doc),
                                 leftOffParagraph: doc.mode == .script ? places[docID] : nil,
                                 pointStatuses: pointStatuses(doc),
                                 onChange: { new in
                                     guard var d = model.documents.first(where: { $0.id == docID }), d.body != new else { return }
                                     d.body = new
                                     model.selectedDocument = d
                                 }) {
                    EditorHeader(docID: docID).environmentObject(model)
                }
                .id(docID)
            }
            // Text scrolling up fades out under the titlebar and the notch instead of being cut.
            LinearGradient(colors: [HaloColor.window, HaloColor.window.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 64)
                .allowsHitTesting(false)
            VStack { Spacer(); EditorFooter(docID: docID) }
        }
        .ignoresSafeArea()
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { IntegrationUI.handleDrop($0) }
        .onChange(of: dropTargeted) { _, t in HomeDrop.shared.targeted = t }
        .onChange(of: model.position) { _, p in rememberPlace(p) }
    }

    /// Remembers the paragraph you're on, so the margin can show where you left off next time.
    private func rememberPlace(_ p: Int) {
        guard model.isLive, let doc = model.liveDocument, doc.mode == .script, !model.words.isEmpty,
              model.documents.contains(where: { $0.id == doc.id }) else { return }
        places[doc.id] = model.words[min(p, model.words.count - 1)].paragraph
    }

    private func liveParagraph(_ doc: ScriptDocument) -> Int? {
        guard model.isLive(doc.id), doc.mode == .script, !model.words.isEmpty,
              model.liveDocument?.body == doc.body else { return nil }
        return model.words[min(model.position, model.words.count - 1)].paragraph
    }

    private func pointStatuses(_ doc: ScriptDocument) -> [PointStatus]? {
        guard model.isLive(doc.id), doc.mode == .points, !model.pointStates.isEmpty else { return nil }
        return model.pointStates.map(\.status)
    }
}

// MARK: - Header

/// Title (22 Semibold) and the quiet mode toggle under it. Both scroll with the text.
struct EditorHeader: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var state = EditorState.shared
    let docID: UUID
    @FocusState private var titleFocused: Bool

    var body: some View {
        let doc = model.documents.first { $0.id == docID }
        VStack(alignment: .leading, spacing: 10) {
            TextField("", text: Binding(
                get: { doc?.title ?? "" },
                set: { new in
                    guard var d = model.documents.first(where: { $0.id == docID }), d.title != new else { return }
                    d.title = new; model.selectedDocument = d
                }))
                .textFieldStyle(.plain)
                .font(HaloFont.title)
                .tracking(HaloFont.titleTracking)
                .foregroundStyle(HaloColor.ink)
                .focused($titleFocused)
                .onSubmit { focusPage() }
                .background(alignment: .leading) {
                    if (doc?.title ?? "").isEmpty {
                        Text("Untitled").font(HaloFont.title).tracking(HaloFont.titleTracking)
                            .foregroundStyle(HaloColor.ink3).allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("Title")
            ModeToggle(mode: doc?.mode ?? .script) { m in model.setMode(m, for: docID) }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onAppear {
            if let doc, doc.title.isEmpty, doc.body.isEmpty { DispatchQueue.main.async { titleFocused = true } }
        }
        .onChange(of: state.renaming) { _, id in
            guard id == docID else { return }
            titleFocused = true
            state.renaming = nil
        }
    }

    private func focusPage() {
        if let w = NSApp.keyWindow, let tv = w.contentView?.firstManuscript { w.makeFirstResponder(tv) }
    }
}

/// "Script   Talking points": two words, the current one in ink, the other in ink3. Not a pill bar.
struct ModeToggle: View {
    var mode: PromptMode
    var set: (PromptMode) -> Void

    var body: some View {
        HStack(spacing: 16) {
            option(.script, "Script")
            option(.points, "Talking points")
        }
    }

    private func option(_ m: PromptMode, _ label: String) -> some View {
        Button { set(m) } label: {
            Text(label)
                .font(HaloFont.body)
                .foregroundStyle(m == mode ? HaloColor.ink : HaloColor.ink3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(HaloMotion.ui, value: mode)
        .accessibilityAddTraits(m == mode ? .isSelected : [])
    }
}

// MARK: - Footer

/// One line in ink3: "612 words · about 4 min" (or "6 points"). A problem to report replaces it.
struct EditorFooter: View {
    @EnvironmentObject var model: AppModel
    let docID: UUID

    var body: some View {
        Group {
            if let msg = model.statusMessage {
                Button { model.statusMessage = nil } label: {
                    Text(msg).foregroundStyle(HaloColor.ink2)
                }
                .buttonStyle(.plain)
                .help("Dismiss")
            } else if let doc = model.documents.first(where: { $0.id == docID }) {
                Text(line(doc)).foregroundStyle(HaloColor.ink3)
            }
        }
        .font(HaloFont.secondary)
        .monospacedDigit()
        .lineLimit(1)
        .padding(.top, 24).padding(.bottom, 14)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [HaloColor.window.opacity(0), HaloColor.window],
                                   startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.55)).allowsHitTesting(false))
    }

    private func line(_ doc: ScriptDocument) -> String {
        let s = ScriptStats(doc, wpm: model.deskWPM)
        if doc.mode == .points {
            var parts = [s.detail]
            if model.isLive(doc.id) {
                parts.append("\(model.pointStates.filter { $0.status == .covered }.count) covered")
            }
            return parts.joined(separator: " · ")
        }
        guard s.words > 0 else { return "" }
        let minutes = Double(s.words) / model.deskWPM
        let about = minutes < 1 ? "under a minute" : "about \(Int(minutes.rounded())) min"
        return "\(s.words.formatted()) word\(s.words == 1 ? "" : "s") · \(about)"
    }
}

// MARK: - Menu

/// The editor's one titlebar control: "…". Things you do now and then.
struct EditorMoreMenu: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var sync = SlideSync.shared

    var body: some View {
        Menu {
            if let doc = model.selectedDocument {
                Button("Rename") { EditorState.shared.renaming = doc.id }
                Button("Duplicate") { model.duplicateDocument(doc.id) }
                Button("Copy text") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(doc.body, forType: .string)
                }
                Divider()
            }
            Picker("Follow", selection: $model.settings.followMode) {
                ForEach(FollowMode.allCases) { m in Text(FollowMenu.title(m)).tag(m) }
            }
            Toggle("Follow slides", isOn: Binding(get: { sync.isFollowing }, set: { $0 ? sync.start() : sync.stop() }))
            Divider()
            Button("Import…") { IntegrationUI.showImportPanel() }
            Menu("Import notes from") {
                Button("Keynote") { Task { await SlideSync.shared.importOpenDeck(from: .keynote) } }
                Button("PowerPoint") { Task { await SlideSync.shared.importOpenDeck(from: .powerpoint) } }
            }
            Button("Check if Halo is hidden") { HiddenCheck.shared.run() }
            if model.selectedDocument != nil {
                Divider()
                Button("Delete…", role: .destructive) { ScriptActions.confirmDelete() }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .regular))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(TitlebarButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
        .accessibilityLabel("More")
    }
}

/// Names for the follow modes (menus).
enum FollowMenu {
    static func title(_ m: FollowMode) -> String {
        switch m { case .voice: "Follow voice"; case .autoScroll: "Steady scroll"; case .manual: "Manual" }
    }
    static func help(_ m: FollowMode) -> String {
        switch m {
        case .voice: "The prompter moves as you say each word."
        case .autoScroll: "The prompter scrolls at your pace and waits when you stop talking."
        case .manual: "The prompter moves only when you press the arrow keys."
        }
    }
}
