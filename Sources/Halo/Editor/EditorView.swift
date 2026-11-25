import SwiftUI
import HaloCore

/// The main window: your scripts on the left, the editor on the right.
struct EditorView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selectedID) {
                ForEach(model.documents) { doc in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(doc.title.isEmpty ? "Untitled" : doc.title).font(.headline).lineLimit(1)
                        Text(doc.mode == .points ? "Talking points" : "Script")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(doc.id)
                    .contextMenu { Button("Delete", role: .destructive) { model.deleteDocument(doc.id) } }
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 220)
            .toolbar {
                ToolbarItem {
                    Button { model.newDocument() } label: { Label("New Script", systemImage: "square.and.pencil") }
                }
                // [Integrations] Import, Follow My Slides, Am I Hidden?
                ToolbarItemGroup { IntegrationToolbarButtons() }
            }
        } detail: {
            if let doc = model.selectedDocument {
                DocumentEditor(doc: doc).id(doc.id)
            } else {
                ContentUnavailableView("No script selected", systemImage: "text.alignleft")
            }
        }
        .frame(minWidth: 720, minHeight: 460)
        // [Integrations] drop files onto the window to import them as new scripts
        .onDrop(of: [.fileURL], isTargeted: nil) { IntegrationUI.handleDrop($0) }
    }
}

struct DocumentEditor: View {
    @EnvironmentObject var model: AppModel
    @State var doc: ScriptDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Title", text: $doc.title)
                    .textFieldStyle(.plain)
                    .font(.title2.weight(.semibold))
                Picker("", selection: $doc.mode) {
                    Text("Script").tag(PromptMode.script)
                    Text("Talking points").tag(PromptMode.points)
                }
                .pickerStyle(.segmented)
                .frame(width: 230)
            }
            Text(doc.mode == .points
                 ? "One point per line. Say them in your own words — Halo checks each one off as you cover it."
                 : "Write what you'll say. Lines in [brackets] are notes Halo won't wait for.")
                .font(.callout).foregroundStyle(.secondary)
            TextEditor(text: $doc.body)
                .font(.system(size: 15, design: .rounded))
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .textBackgroundColor)))
            SlideSyncStatusView() // [Integrations]
            HStack {
                Text(stats).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $model.settings.followMode) {
                    ForEach(FollowMode.allCases) { Text($0.label).tag($0) }
                }
                .frame(width: 170)
                Button {
                    model.selectedDocument = doc
                    model.start(doc)
                } label: {
                    Label(model.isLive ? "Restart" : "Start", systemImage: "play.fill").frame(minWidth: 80)
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                if model.isLive {
                    Button("Stop") { model.stop() }.keyboardShortcut(".", modifiers: .command)
                }
            }
        }
        .padding(18)
        .onChange(of: doc) { _, new in model.selectedDocument = new }
    }

    private var stats: String {
        if doc.mode == .points { return "\(doc.points.count) points" }
        let n = TextNormalizer.words(doc.body).count
        let minutes = Double(n) / 140.0
        return "\(n) words · about \(max(1, Int(minutes.rounded()))) min at a natural pace"
    }
}
