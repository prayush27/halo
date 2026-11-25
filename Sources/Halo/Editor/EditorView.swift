import AppKit
import SwiftUI
import HaloCore

/// The main window: the script desk. Rundown console on the left, the manuscript page on the right,
/// a transport bar underneath. See docs/design/DESIGN.md §10.1.
struct EditorView: View {
    @EnvironmentObject var model: AppModel
    @State private var dropTargeted = false

    var body: some View {
        HStack(spacing: 0) {
            RundownSidebar().frame(width: 268)
            HaloRule(vertical: true)
            VStack(spacing: 0) {
                TitleStrip()
                desk
                    .padding(.horizontal, 28).padding(.bottom, 16)
                HaloRule()
                ConsoleBar()
            }
            .background(HaloColor.canvas)
        }
        .background(HaloColor.canvas)
        .ignoresSafeArea()
        .frame(minWidth: 980, minHeight: 640)
        // [Integrations] drop files onto the window to import them as new scripts
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { IntegrationUI.handleDrop($0) }
    }

    @ViewBuilder
    private var desk: some View {
        ZStack {
            if let doc = model.selectedDocument {
                ManuscriptPage(docID: doc.id).id(doc.id)
            } else {
                Color.clear.haloSurface(.page)
                Group {
                    if model.documents.isEmpty {
                        StageDirection(slate: "Empty stage", line: "Enter, stage left: your first script.",
                                       note: "Write it here, paste it, or drop a Keynote file on this window.") {
                            Button("New script") { model.newDocument(title: "") }.buttonStyle(.haloPrimary)
                            Button("Import…") { IntegrationUI.showImportPanel() }.buttonStyle(.haloSecondary)
                        }
                    } else {
                        StageDirection(slate: "Nothing on the desk", line: "Pick a script from the rundown.")
                    }
                }
            }
            if dropTargeted { DropTarget().transition(.opacity) }
        }
        .animation(HaloMotion.respecting(HaloMotion.hover), value: dropTargeted)
    }
}

// MARK: - Title strip

struct TitleStrip: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var sync = SlideSync.shared
    @ObservedObject var check = HiddenCheck.shared

    var body: some View {
        HStack(spacing: 6) {
            if let doc = model.selectedDocument, let i = model.selectedIndex {
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    SlateLabel("Script \(String(format: "%02d", i + 1)) · \(edited(doc.updatedAt, now: ctx.date))")
                }
            }
            if let msg = model.statusMessage {
                HStack(spacing: 6) {
                    Text(msg).font(HaloType.ui(11.5)).foregroundStyle(HaloColor.skipped).lineLimit(1)
                    Button { model.statusMessage = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                    }
                    .buttonStyle(.plain).foregroundStyle(HaloColor.inkTertiary)
                }
                .padding(.leading, 10)
            }
            Spacer(minLength: 12)
            Button("Import…") { IntegrationUI.showImportPanel() }
                .buttonStyle(HaloButtonStyle(kind: .quiet, compact: true))
                .help("Text, Markdown, Word, PDF, PowerPoint or Keynote. Each file becomes a script.")
            Button { sync.toggle() } label: {
                HStack(spacing: 6) {
                    if sync.isFollowing {
                        Circle().fill(sync.currentSlide == nil ? HaloColor.inkTertiary : HaloColor.covered)
                            .frame(width: 6, height: 6)
                    }
                    Text(followTitle)
                }
            }
            .buttonStyle(HaloButtonStyle(kind: .quiet, compact: true))
            .help(sync.isFollowing ? "\(sync.status). Click to stop following." : "Show the current slide's presenter notes in the prompter")
            Button(check.running ? "Checking…" : "Am I hidden?") { check.run(from: .header) }
                .buttonStyle(HaloButtonStyle(kind: .quiet, compact: true))
                .popover(isPresented: Binding(get: { check.presented == .header }, set: { if !$0 { check.presented = nil } }),
                         arrowEdge: .bottom) { HiddenCheckResultView() }
        }
        .padding(.horizontal, 28)
        .frame(height: 52)
    }

    private var followTitle: String {
        guard sync.isFollowing else { return "Follow slides" }
        if let app = sync.activeApp, let n = sync.currentSlide { return "Following \(app.name) · slide \(n)" }
        return "Waiting for slides…"
    }

    private func edited(_ date: Date, now: Date) -> String {
        let s = now.timeIntervalSince(date)
        if s < 60 { return "edited just now" }
        if s < 3600 { return "edited \(Int(s / 60)) min ago" }
        if Calendar.current.isDateInToday(date) { return "edited \(date.formatted(date: .omitted, time: .shortened))" }
        return "edited \(date.formatted(.dateTime.day().month(.abbreviated)))"
    }
}

// MARK: - Manuscript page

struct ManuscriptPage: View {
    @EnvironmentObject var model: AppModel
    let docID: UUID

    var body: some View {
        if let doc = model.documents.first(where: { $0.id == docID }) {
            ManuscriptEditor(text: doc.body, mode: doc.mode, wpm: model.deskWPM,
                             liveParagraph: liveParagraph(doc), pointStatuses: pointStatuses(doc),
                             onChange: { new in
                                 guard var d = model.documents.first(where: { $0.id == docID }), d.body != new else { return }
                                 d.body = new
                                 model.selectedDocument = d
                             }) {
                PageHeader(docID: docID).environmentObject(model)
            }
            .clipShape(RoundedRectangle(cornerRadius: HaloRadius.page, style: .continuous))
            .haloSurface(.page)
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

/// Title (Instrument Serif) and the optional note line, scrolling with the page.
struct PageHeader: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var notes = ScriptNotes.shared
    let docID: UUID
    @FocusState private var titleFocused: Bool

    var body: some View {
        let doc = model.documents.first { $0.id == docID }
        VStack(alignment: .leading, spacing: 4) {
            TextField("", text: Binding(
                get: { doc?.title ?? "" },
                set: { new in
                    guard var d = model.documents.first(where: { $0.id == docID }), d.title != new else { return }
                    d.title = new; model.selectedDocument = d
                }))
                .textFieldStyle(.plain)
                .font(HaloType.display(30)).tracking(-0.3)
                .foregroundStyle(HaloColor.ink)
                .focused($titleFocused)
                .background(alignment: .leading) {
                    if (doc?.title ?? "").isEmpty {
                        Text("Untitled").font(HaloType.display(30)).tracking(-0.3)
                            .foregroundStyle(HaloColor.inkTertiary.opacity(0.6)).allowsHitTesting(false)
                    }
                }
                .onSubmit { focusPage() }
            TextField("", text: Binding(get: { notes[docID] }, set: { notes[docID] = $0 }))
                .textFieldStyle(.plain)
                .font(HaloType.ui(12.5))
                .foregroundStyle(HaloColor.inkTertiary)
                .background(alignment: .leading) {
                    if notes[docID].isEmpty {
                        Text("Add a note: who it's for, when").font(HaloType.ui(12.5))
                            .foregroundStyle(HaloColor.inkTertiary.opacity(0.55)).allowsHitTesting(false)
                    }
                }
                .onSubmit { focusPage() }
            Spacer(minLength: 0)
        }
        .padding(.leading, 5)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onAppear {
            if let doc, doc.title.isEmpty, doc.body.isEmpty { DispatchQueue.main.async { titleFocused = true } }
        }
    }

    private func focusPage() {
        if let w = MainWindow.window, let tv = w.contentView?.firstManuscript { w.makeFirstResponder(tv) }
    }
}

/// Dragging a file over the window: a dashed cue border inside the desk and one stage direction.
private struct DropTarget: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: HaloRadius.page, style: .continuous)
                .fill(HaloColor.page.opacity(0.92))
            RoundedRectangle(cornerRadius: HaloRadius.page - 4, style: .continuous)
                .strokeBorder(HaloColor.cue, style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                .padding(8)
            VStack(spacing: HaloSpace.m) {
                SlateLabel("Import", color: HaloColor.cueInk)
                Text("Drop it. Halo will pull the speaker notes.")
                    .font(HaloType.display(28, italic: true)).foregroundStyle(HaloColor.ink)
                Text("Text, Markdown, Word, PDF, PowerPoint or Keynote")
                    .haloText(.caption).foregroundStyle(HaloColor.inkTertiary)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Console bar

struct ConsoleBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        // Widest layout that fits: full labels and "From the top"; then without it; then a compact console.
        ViewThatFits(in: .horizontal) {
            content(fromTop: model.isLive, compact: false)
            content(fromTop: false, compact: false)
            content(fromTop: false, compact: true)
        }
        .animation(HaloMotion.respecting(HaloMotion.settle), value: model.isLive)
        .padding(.horizontal, 24).frame(height: 72)
        .frame(maxWidth: .infinity)
        .haloSurface(.chrome)
    }

    private func content(fromTop: Bool, compact: Bool) -> some View {
        let doc = model.selectedDocument
        let stats = doc.map { ScriptStats($0, wpm: model.deskWPM) }
        let gap: CGFloat = compact ? 16 : 22
        return HStack(spacing: gap) {
            HaloSegmented(selection: Binding(get: { doc?.mode ?? .script },
                                             set: { m in if let id = doc?.id { model.setMode(m, for: id) } }),
                          options: [.init(PromptMode.script, "Script", glyph: .script),
                                    .init(PromptMode.points, compact ? "Points" : "Talking points", glyph: .points)],
                          compact: compact)
                .disabled(doc == nil)
                .fixedSize()
            HStack(spacing: gap) {
                if doc?.mode == .points {
                    Readout("Points", "\(stats?.points ?? 0)")
                    if let d = doc, model.isLive(d.id) {
                        Readout("Covered", "\(model.pointStates.filter { $0.status == .covered }.count)",
                                valueColor: HaloColor.covered)
                    } else {
                        Readout("Run time", "—")
                    }
                } else {
                    Readout("Words", (stats?.words ?? 0).formatted())
                    Readout("Run time", stats.map { HaloFormat.runTime($0.seconds) } ?? "0:00")
                }
                VStack(alignment: .leading, spacing: 3) {
                    SlateLabel("Follow")
                    HaloSegmented(selection: $model.settings.followMode,
                                  options: [.init(FollowMode.voice, "Voice"), .init(FollowMode.autoScroll, "Steady"),
                                            .init(FollowMode.manual, "Manual")],
                                  compact: true)
                    .fixedSize()
                }
            }
            .fixedSize()
            Spacer(minLength: 8)
            if fromTop {
                Button("From the top") { model.restart() }
                    .buttonStyle(HaloButtonStyle(kind: .quiet, compact: true))
                    .help("Restart the live script from the first line (⌘↩)")
                    .fixedSize()
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
            GoLiveButton(isLive: model.isLive, elapsed: model.elapsed, shortcutHint: !compact) {
                if model.isLive { model.stop() } else { model.goLiveWithSelection() }
            }
            .fixedSize()
            .disabled(!model.isLive && (stats?.isEmpty ?? true))
            .help(model.isLive ? "Cut (⌘.)" : "Go live (⌘↩)")
        }
    }
}
