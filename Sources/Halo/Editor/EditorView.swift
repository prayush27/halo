import AppKit
import SwiftUI
import HaloCore

// The editor, "the general screen" (DESIGN-v2 §7.3): an inset sidebar of scripts on the left, the script
// typeset like a book on a full-bleed page on the right, a few floating controls along the top, and the
// window notch hanging from the top centre. Nothing at the bottom but one quiet line of facts.

/// Editor UI state that more than one view (and the menus) touch.
@MainActor
final class EditorState: ObservableObject {
    static let shared = EditorState()
    @Published var search = ""
    @Published var focusSearch = false
    @Published var renaming: UUID?
    @Published var lastDeleted: (doc: ScriptDocument, index: Int)?
}

struct EditorView: View {
    @EnvironmentObject var model: AppModel
    /// Snapshot hook: draw the file-drop overlay as if a file were being dragged over the window.
    var showDropOverlay = false

    @State private var dropTargeted = false
    @State private var lift: Lift?
    @ObservedObject private var places = ReadingPlaces.shared

    static let sidebarWidth: CGFloat = 268
    static let sidebarInset: CGFloat = 8
    static var sidebarColumn: CGFloat { sidebarWidth + sidebarInset * 2 }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ScriptSidebar()
                    .frame(width: Self.sidebarWidth)
                    .padding(Self.sidebarInset)
                EditorPage(dropTargeted: dropTargeted || showDropOverlay)
            }
            .background(HaloColor.canvas)
            .overlay(alignment: .top) {
                EditorToolbar(windowWidth: geo.size.width)
            }
            .overlay(alignment: .topLeading) {
                if let lift { LiftView(lift: lift, windowWidth: geo.size.width) }
            }
        }
        .ignoresSafeArea()
        .frame(minWidth: 980, minHeight: 640)
        // Drop files anywhere on the window to import them as new scripts.
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { IntegrationUI.handleDrop($0) }
        .onChange(of: model.isLive) { was, live in
            if live && !was { beginLift() }
            if !live { lift = nil }
        }
        .onChange(of: model.position) { _, p in rememberPlace(p) }
    }

    /// Remembers the paragraph you're on, so the gold bar can show where you left off next time.
    private func rememberPlace(_ p: Int) {
        guard model.isLive, let doc = model.liveDocument, doc.mode == .script, !model.words.isEmpty,
              model.documents.contains(where: { $0.id == doc.id }) else { return }
        places[doc.id] = model.words[min(p, model.words.count - 1)].paragraph
    }

    /// Going live: the line you're on lifts up into the window notch while the real prompter drops from the
    /// camera (DESIGN-v2 §7.3). Skipped with Reduce Motion.
    private func beginLift() {
        guard HaloMotion.respecting(HaloMotion.bloom) != nil,
              let doc = model.selectedDocument, model.isLive(doc.id), doc.mode == .script,
              let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView?.firstManuscript != nil }),
              let tv = window.contentView?.firstManuscript,
              let line = tv.liftLine(paragraph: places[doc.id] ?? 0),
              let content = window.contentView else { return }
        let r = tv.convert(line.rect, to: content)
        let top = content.isFlipped ? r.minY : content.bounds.height - r.maxY
        lift = Lift(text: line.text, origin: CGPoint(x: r.minX, y: top), width: r.width)
    }
}

// MARK: - Toolbar

/// Floating controls along the top. Left: back to Home and the "…" menu. Right: mode, follow, Go live.
/// Both groups stay clear of the window notch; the right group trims its labels when the window is narrow.
struct EditorToolbar: View {
    @EnvironmentObject var model: AppModel
    var windowWidth: CGFloat
    static let height: CGFloat = 54
    private let notchWidth: CGFloat = 132

    var body: some View {
        let half = windowWidth / 2
        let clear = notchWidth / 2 + 10
        let leftRoom = max(0, half - clear - EditorView.sidebarColumn - 4)
        let rightRoom = max(0, half - clear - 14)
        ZStack(alignment: .top) {
            Color.clear.frame(height: Self.height)
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
            HStack(spacing: 0) {
                Spacer().frame(width: EditorView.sidebarColumn + 4)
                ViewThatFits(in: .horizontal) {
                    leading(showLabel: true)
                    leading(showLabel: false)
                }
                .frame(width: leftRoom, alignment: .leading)
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    trailing(compact: false, hint: true)
                    trailing(compact: false, hint: false)
                    trailing(compact: true, hint: false)
                }
                .frame(width: rightRoom, alignment: .trailing)
            }
            .padding(.trailing, 14)
            .frame(height: Self.height)
            WindowNotch(lit: model.isLive)
                .animation(HaloMotion.respecting(model.isLive ? HaloMotion.ignite : HaloMotion.cool), value: model.isLive)
                .help(model.isLive ? "Live" : "")
        }
    }

    private func leading(showLabel: Bool) -> some View {
        HStack(spacing: 8) {
            Button { MainNavigation.shared.showHome() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .medium))
                        .foregroundStyle(HaloColor.ink)
                        .frame(width: 30, height: 30)
                        .haloGlass(in: Circle())
                    if showLabel {
                        Text("Scripts").font(HaloType.sf(13, .medium)).foregroundStyle(HaloColor.inkSecondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Back to all scripts")
            .accessibilityLabel("Back to scripts")
            MoreMenu()
        }
        .fixedSize()
    }

    private func trailing(compact: Bool, hint: Bool) -> some View {
        let doc = model.selectedDocument
        let empty = doc.map { ScriptStats($0, wpm: model.deskWPM).isEmpty } ?? true
        return HStack(spacing: 10) {
            HaloSegmented(selection: Binding(get: { doc?.mode ?? .script },
                                             set: { m in if let id = doc?.id { model.setMode(m, for: id) } }),
                          options: [.init(PromptMode.script, "Script", glyph: .script),
                                    .init(PromptMode.points, compact ? "Points" : "Talking points", glyph: .points)],
                          compact: compact)
                .padding(2)
                .haloGlass(in: Capsule())
                .disabled(doc == nil)
            FollowMenu(compact: compact)
            GoLiveButton(isLive: model.isLive, elapsed: model.elapsed, shortcutHint: hint) {
                if model.isLive { model.stop() } else { model.goLiveWithSelection() }
            }
            .disabled(!model.isLive && empty)
            .help(model.isLive ? "Stop (⌘.)" : "Go live (⌘↩)")
        }
        .fixedSize()
    }
}

/// "Follow voice ⌄": how the prompter moves. A real menu, so it reads and behaves like one.
struct FollowMenu: View {
    @EnvironmentObject var model: AppModel
    var compact = false

    static func title(_ m: FollowMode) -> String {
        switch m { case .voice: "Follow voice"; case .autoScroll: "Steady scroll"; case .manual: "Manual" }
    }
    static func symbol(_ m: FollowMode) -> String {
        switch m { case .voice: "waveform"; case .autoScroll: "metronome"; case .manual: "hand.point.up.left" }
    }
    static func help(_ m: FollowMode) -> String {
        switch m {
        case .voice: "The prompter moves as you say each word."
        case .autoScroll: "The prompter scrolls at your pace and waits when you stop talking."
        case .manual: "The prompter moves only when you press the arrow keys."
        }
    }

    var body: some View {
        let m = model.settings.followMode
        Menu {
            Picker("Follow", selection: $model.settings.followMode) {
                ForEach(FollowMode.allCases) { mode in
                    Label(Self.title(mode), systemImage: Self.symbol(mode)).tag(mode)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: Self.symbol(m)).font(.system(size: 12, weight: .medium))
                if !compact { Text(Self.title(m)).font(HaloType.sf(12.5, .medium)) }
                Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold)).foregroundStyle(HaloColor.inkTertiary)
            }
            .foregroundStyle(HaloColor.ink)
            .padding(.horizontal, 12).frame(height: 30)
            .haloGlass(in: Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(Self.help(m))
        .accessibilityLabel(Self.title(m))
    }
}

/// The "…" menu: things you do now and then (import, slides, the hidden check, rename, delete).
struct MoreMenu: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var sync = SlideSync.shared

    var body: some View {
        Menu {
            Button("New script") { ScriptActions.newScript() }
            Button("New talking points") { ScriptActions.newScript(mode: .points) }
            Button("Import…") { IntegrationUI.showImportPanel() }
            Menu("Import notes from") {
                Button("Keynote") { Task { await SlideSync.shared.importOpenDeck(from: .keynote) } }
                Button("PowerPoint") { Task { await SlideSync.shared.importOpenDeck(from: .powerpoint) } }
            }
            Divider()
            Toggle("Follow slides", isOn: Binding(get: { sync.isFollowing }, set: { $0 ? sync.start() : sync.stop() }))
            Button("Check if Halo is hidden") { HiddenCheck.shared.run() }
            if let doc = model.selectedDocument {
                Divider()
                Button("Rename") { EditorState.shared.renaming = doc.id }
                Button("Duplicate") { model.duplicateDocument(doc.id) }
                Button("Delete…", role: .destructive) { ScriptActions.confirmDelete() }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium))
                .foregroundStyle(HaloColor.ink)
                .frame(width: 30, height: 30)
                .haloGlass(in: Circle())
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
        .accessibilityLabel("More")
    }
}

// MARK: - Page

/// The right-hand column: a full-bleed page (not a card) with the script centred on it.
struct EditorPage: View {
    @EnvironmentObject var model: AppModel
    var dropTargeted: Bool

    var body: some View {
        ZStack {
            HaloColor.page
            if let doc = model.selectedDocument {
                ManuscriptPage(docID: doc.id).id(doc.id)
            } else {
                emptyState
                    .padding(.top, EditorToolbar.height)
            }
            if dropTargeted { DropOverlay().transition(.opacity) }
        }
        .overlay(alignment: .bottom) { PageFooter() }
        .animation(HaloMotion.respecting(HaloMotion.hover), value: dropTargeted)
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.documents.isEmpty {
            EmptyState(slate: "", line: "No scripts yet",
                       note: "Paste a script, or type one. Halo will read along with you.") {
                Button("New script") { ScriptActions.newScript() }.buttonStyle(.haloPrimary)
                Button("Import…") { IntegrationUI.showImportPanel() }.buttonStyle(.haloSecondary)
            }
        } else {
            EmptyState(slate: "", line: "Choose a script", note: "Or start a new one with ⌘N.")
        }
    }
}

struct ManuscriptPage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var places = ReadingPlaces.shared
    let docID: UUID

    var body: some View {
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
                PageHeader(docID: docID).environmentObject(model)
            }
            .padding(.top, EditorToolbar.height)
            .overlay(alignment: .top) {
                // Text scrolling up fades out under the toolbar instead of being cut by a line.
                LinearGradient(colors: [HaloColor.page, HaloColor.page.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 18)
                    .padding(.top, EditorToolbar.height)
                    .allowsHitTesting(false)
            }
        }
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

/// The script's title (New York Bold 30) and its note line (SF 13, secondary). Both editable; both scroll
/// with the page.
struct PageHeader: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var notes = ScriptNotes.shared
    let docID: UUID
    @FocusState private var titleFocused: Bool

    var body: some View {
        let doc = model.documents.first { $0.id == docID }
        VStack(alignment: .leading, spacing: 5) {
            TextField("", text: Binding(
                get: { doc?.title ?? "" },
                set: { new in
                    guard var d = model.documents.first(where: { $0.id == docID }), d.title != new else { return }
                    d.title = new; model.selectedDocument = d
                }))
                .textFieldStyle(.plain)
                .haloText(.pageTitle)
                .foregroundStyle(HaloColor.ink)
                .focused($titleFocused)
                .onSubmit { focusPage() }
                .background(alignment: .leading) {
                    if (doc?.title ?? "").isEmpty {
                        Text("Untitled").haloText(.pageTitle).foregroundStyle(HaloColor.inkTertiary).allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("Title")
            TextField("", text: Binding(get: { notes[docID] }, set: { notes[docID] = $0 }))
                .textFieldStyle(.plain)
                .font(HaloType.sf(13))
                .foregroundStyle(HaloColor.inkSecondary)
                .onSubmit { focusPage() }
                .background(alignment: .leading) {
                    if notes[docID].isEmpty {
                        Text("Add a note: who it's for, when").font(HaloType.sf(13))
                            .foregroundStyle(HaloColor.inkTertiary).allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("Note")
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onAppear {
            if let doc, doc.title.isEmpty, doc.body.isEmpty { DispatchQueue.main.async { titleFocused = true } }
        }
    }

    private func focusPage() {
        if let w = NSApp.keyWindow, let tv = w.contentView?.firstManuscript { w.makeFirstResponder(tv) }
    }
}

// MARK: - Footer

/// One caption at the bottom centre ("612 words · About 4 min · Edited 2 min ago"), with quiet status lines
/// above it only when they're true (slides being followed, a problem to report).
struct PageFooter: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var sync = SlideSync.shared

    var body: some View {
        VStack(spacing: 8) {
            if let msg = model.statusMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle").font(.system(size: 11.5, weight: .medium))
                    Text(msg).lineLimit(1)
                    Button { model.statusMessage = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                    }
                    .buttonStyle(.plain).foregroundStyle(HaloColor.inkTertiary)
                    .accessibilityLabel("Dismiss")
                }
                .font(HaloType.sf(12)).foregroundStyle(HaloColor.skipped)
            }
            if sync.isFollowing {
                HStack(spacing: 6) {
                    StatusItem(symbol: "play.rectangle", text: slideLine, ok: sync.currentSlide != nil)
                    Button("Stop") { sync.stop() }
                        .buttonStyle(.plain).font(HaloType.sf(12, .medium)).foregroundStyle(HaloColor.ink)
                }
            }
            if let doc = model.selectedDocument {
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    Text(meta(doc, now: ctx.date))
                        .font(HaloType.sf(11.5)).monospacedDigit()
                        .foregroundStyle(HaloColor.inkTertiary)
                }
            }
        }
        .padding(.top, 28).padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [HaloColor.page.opacity(0), HaloColor.page.opacity(0.94), HaloColor.page],
                                   startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.6)).allowsHitTesting(false))
    }

    private var slideLine: String {
        if let app = sync.activeApp, let n = sync.currentSlide { return "Following \(app.name), slide \(n)" }
        let open = SlideApp.allCases.filter(\.isRunning)
        if let app = open.first { return "\(app.name) is open. Slides will follow along." }
        return "Open Keynote or PowerPoint and slides will follow along."
    }

    private func meta(_ doc: ScriptDocument, now: Date) -> String {
        let s = ScriptStats(doc, wpm: model.deskWPM)
        var parts: [String] = []
        if doc.mode == .points {
            parts.append(s.detail)
            if model.isLive(doc.id) {
                parts.append("\(model.pointStates.filter { $0.status == .covered }.count) covered")
            }
        } else {
            if s.words > 0 {
                parts.append("\(s.words.formatted()) word\(s.words == 1 ? "" : "s")")
                parts.append(HaloFormat.aboutLength(words: s.words, wpm: model.deskWPM))
            } else {
                parts.append("No words yet")
            }
        }
        parts.append(EditedFormat.string(doc.updatedAt, now: now))
        return parts.joined(separator: "  ·  ")
    }
}

// MARK: - Drop overlay

/// Dragging a file over the window: the page dims, a dashed outline, one plain sentence.
struct DropOverlay: View {
    var body: some View {
        ZStack {
            HaloColor.page.opacity(0.94)
            RoundedRectangle(cornerRadius: HaloRadius.panel, style: .continuous)
                .strokeBorder(HaloColor.inkTertiary, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                .padding(.horizontal, 28).padding(.top, EditorToolbar.height + 8).padding(.bottom, 28)
            VStack(spacing: 10) {
                Image(systemName: "arrow.down.doc").font(.system(size: 30, weight: .regular))
                    .foregroundStyle(HaloColor.inkSecondary)
                    .padding(.bottom, 4)
                Text("Drop to import").haloText(.title).foregroundStyle(HaloColor.ink)
                Text("Each file becomes a new script. Text, Markdown, Word, PDF, PowerPoint or Keynote.")
                    .haloText(.body).foregroundStyle(HaloColor.inkSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }
            .padding(.top, EditorToolbar.height)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Go live lift

/// The line you're on, flying up into the window notch.
struct Lift: Equatable {
    var text: String
    var origin: CGPoint
    var width: CGFloat
}

private struct LiftView: View {
    let lift: Lift
    let windowWidth: CGFloat
    @State private var flown = false

    var body: some View {
        Text(lift.text)
            .haloText(.manuscript)
            .foregroundStyle(HaloColor.ink)
            .lineLimit(1)
            .fixedSize()
            .frame(width: lift.width, alignment: .leading)
            .scaleEffect(flown ? 0.22 : 1, anchor: .center)
            .opacity(flown ? 0 : 1)
            .position(x: flown ? windowWidth / 2 : lift.origin.x + lift.width / 2,
                      y: flown ? 10 : lift.origin.y + 14)
            .allowsHitTesting(false)
            .onAppear {
                withAnimation(HaloMotion.bloom) { flown = true }
            }
    }
}
