import AppKit
import SwiftUI
import HaloCore

// The editor (DESIGN-v4 "Light"): the same window, the list slid away. The page sits in the light the camera
// casts: the lens hangs at the top centre, `StageLight` falls from it onto the title (40 pt Semibold) and the
// body (SF Pro Text 17, 1.5 line height, a ~68-character measure, centred). The one floating thing is a glass
// cluster at the bottom: the word count, Practice and Go live (the only tinted control). Follow mode and the
// rest live in the "…" menu.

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
    @ObservedObject private var practice = PracticeSession.shared
    @State private var dropTargeted = false
    @State private var shown = false

    var body: some View {
        ZStack(alignment: .top) {
            VoidBackground()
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
                .tourAnchor(.stage)
                .lightEntrance(shown)
            }
            // Text scrolling up dissolves into the dark under the lens instead of being cut; the same at the
            // bottom, under the glass cluster.
            LinearGradient(colors: [LightColor.void, LightColor.void.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 88)
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                Spacer()
                LinearGradient(stops: [.init(color: LightColor.void.opacity(0), location: 0),
                                       .init(color: LightColor.void.opacity(0.9), location: 0.45),
                                       .init(color: LightColor.void, location: 0.6)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 140)
            }
            .allowsHitTesting(false)
            // The light the camera casts, over everything on the page (it adds; it never darkens).
            SoftStageLight(mode: lensMode, level: CGFloat(model.inputLevel))
            LensNotch(mode: lensMode)
            VStack {
                Spacer()
                EditorBar(docID: docID)
                    .padding(.bottom, 24)
                    .lightEntrance(shown, delay: 0.16)
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .onAppear { shown = true }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { IntegrationUI.handleDrop($0) }
        .onChange(of: dropTargeted) { _, t in HomeDrop.shared.targeted = t }
        .onChange(of: model.position) { _, p in rememberPlace(p) }
    }

    /// Asleep never: the lens is awake while you write, red while this script is live, and shows the green
    /// LED while Practice films.
    private var lensMode: LensMode {
        if practice.isRecording { return .recording }
        return model.isLive(docID) ? .live : .awake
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

/// Title (40 pt Semibold, in the light) and the quiet mode toggle under it. Both scroll with the text.
struct EditorHeader: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var state = EditorState.shared
    let docID: UUID
    @FocusState private var titleFocused: Bool

    var body: some View {
        let doc = model.documents.first { $0.id == docID }
        VStack(alignment: .leading, spacing: 12) {
            TextField("", text: Binding(
                get: { doc?.title ?? "" },
                set: { new in
                    guard var d = model.documents.first(where: { $0.id == docID }), d.title != new else { return }
                    d.title = new; model.selectedDocument = d
                }))
                .textFieldStyle(.plain)
                .font(LightType.stageTitle)
                .tracking(-1)
                .foregroundStyle(LightColor.ink)
                .focused($titleFocused)
                .onSubmit { focusPage() }
                .background(alignment: .leading) {
                    if (doc?.title ?? "").isEmpty {
                        Text("Untitled").font(LightType.stageTitle).tracking(-1)
                            .foregroundStyle(LightColor.ink3).allowsHitTesting(false)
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
                .font(LightType.body)
                .foregroundStyle(m == mode ? LightColor.ink : LightColor.ink3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(HaloMotion.ui, value: mode)
        .accessibilityAddTraits(m == mode ? .isSelected : [])
    }
}

// MARK: - Glass cluster

/// The floating cluster at the bottom of the page: "612 words · about 4 min" as quiet text (no glass: it's
/// information, not a control), then Practice and Go live in one `GlassEffectContainer`, so the two buttons
/// read as one object of glass. Go live is the only tinted control (Stop while this script is live). A problem
/// to report replaces the word count until dismissed.
struct EditorBar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var practice = PracticeSession.shared
    let docID: UUID

    var body: some View {
        let doc = model.documents.first { $0.id == docID }
        let live = model.isLive(docID)
        let empty = doc.map { ScriptStats($0, wpm: model.deskWPM).isEmpty } ?? true
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 8) {
                status(doc)
                Button { if let doc { PracticeSession.shared.start(doc) } } label: {
                    Label("Practice", systemImage: "camera")
                        .labelStyle(.titleAndIcon)
                }
                .lightGlassButton()
                .disabled(empty || model.isLive || practice.isRecording)
                .help("Film a run so you can watch yourself back (⌥⌘↩)")
                .tourAnchor(.practice)
                Button { if let doc { Self.goLive(doc) } } label: {
                    Text(live ? "Stop" : "Go live")
                        .frame(minWidth: 64)
                        .contentTransition(.interpolate)
                }
                .lightGlassButton(prominent: true)
                .disabled(!live && empty)
                .help(live ? "Stop" : "Go live (⌘↩)")
                .tourAnchor(.goLive)
            }
        }
        .controlSize(.large)
        .animation(HaloMotion.ui, value: live)
    }

    @ViewBuilder
    private func status(_ doc: ScriptDocument?) -> some View {
        Group {
            if let msg = model.statusMessage {
                Button { model.statusMessage = nil } label: {
                    Text(msg).foregroundStyle(LightColor.ink)
                }
                .buttonStyle(.plain)
                .help("Dismiss")
            } else if let doc {
                Text(line(doc)).foregroundStyle(LightColor.ink2)
                    .contentTransition(.numericText())
                    .animation(HaloMotion.ui, value: line(doc))
            }
        }
        .font(LightType.secondary)
        .monospacedDigit()
        .lineLimit(1)
        .padding(.trailing, 8)
    }

    /// Goes live with this script (resuming where you left off, unless that was the end), or stops.
    static func goLive(_ d: ScriptDocument) {
        let m = AppModel.shared
        if m.isLive(d.id) { m.stop(); return }
        guard !ScriptStats(d, wpm: m.deskWPM).isEmpty else { return }
        m.selectedID = d.id
        m.start(d)
        if d.mode == .script, let p = ReadingProgress.shared[d.id], !p.finished, p.word > 0 { m.jump(toWord: p.word) }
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
        guard s.words > 0 else { return "No words yet" }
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
