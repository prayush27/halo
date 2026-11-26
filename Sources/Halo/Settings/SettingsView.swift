import AppKit
import AVFoundation
import Carbon.HIToolbox
import Speech
import SwiftUI

// Settings (DESIGN-v2 §7.4). A native-feeling macOS 26 settings window: an inset sidebar of panes with
// plain SF Symbols, a pane title, and grouped panels of 44 pt rows (label left, native control right).
// The Prompter pane opens with the real prompter, live, hanging over a stand-in wallpaper.

enum SettingsSection: String, CaseIterable, Identifiable {
    case prompter, voice, slides, shortcuts, privacy
    var id: String { rawValue }
    var title: String {
        switch self {
        case .prompter: "Prompter"
        case .voice: "Voice"
        case .slides: "Slides"
        case .shortcuts: "Shortcuts"
        case .privacy: "Privacy"
        }
    }
    var symbol: String {
        switch self {
        case .prompter: "text.alignleft"
        case .voice: "waveform"
        case .slides: "play.rectangle"
        case .shortcuts: "keyboard"
        case .privacy: "eye.slash"
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var section: SettingsSection
    var previewPlaying = true

    init(section: SettingsSection = .prompter, previewPlaying: Bool = true) {
        _section = State(initialValue: section)
        self.previewPlaying = previewPlaying
    }

    static let size = CGSize(width: 820, height: 600)
    static let sidebarWidth: CGFloat = 212

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(selection: $section)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(section.title).haloText(.title).foregroundStyle(HaloColor.ink)
                        .accessibilityAddTraits(.isHeader)
                    pane
                }
                .padding(.horizontal, 28).padding(.top, 44).padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
            .id(section) // each pane starts at the top
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(HaloColor.canvas)
        .background(WindowConfigurator { [section, previewPlaying] w in
            // AppDelegate builds a plain titled window; reshape it once into an edge-to-edge settings window.
            guard !w.styleMask.contains(.fullSizeContentView) else { return }
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.backgroundColor = HaloColor.canvasNS
            DispatchQueue.main.async {
                w.styleMask.insert(.fullSizeContentView)
                w.haloSetContent(SettingsView(section: section, previewPlaying: previewPlaying)
                    .environmentObject(AppModel.shared), size: Self.size)
            }
        })
        .ignoresSafeArea()
    }

    @ViewBuilder private var pane: some View {
        switch section {
        case .prompter: PrompterPane(previewPlaying: previewPlaying)
        case .voice: VoicePane()
        case .slides: SlidesPane()
        case .shortcuts: ShortcutsPane()
        case .privacy: PrivacyPane()
        }
    }
}

// MARK: - Sidebar

private struct SettingsSidebar: View {
    @Binding var selection: SettingsSection
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Color.clear.frame(height: 44) // traffic lights
            ForEach(SettingsSection.allCases) { sec in
                SidebarRow(section: sec, selected: sec == selection) { selection = sec }
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(width: SettingsView.sidebarWidth)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(scheme == .dark ? Color(white: 0.115) : Color(white: 0.955))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(HaloColor.hairline, lineWidth: scheme == .dark ? 1 : 0.5))
                .padding(8)
        )
    }
}

private struct SidebarRow: View {
    var section: SettingsSection
    var selected: Bool
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: section.symbol).font(.system(size: 12.5, weight: .medium)).frame(width: 18)
                    .foregroundStyle(selected ? HaloColor.ink : HaloColor.inkSecondary)
                Text(section.title).font(HaloType.sf(13, selected ? .semibold : .regular)).foregroundStyle(HaloColor.ink)
                Spacer()
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background {
                RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous)
                    .fill(HaloColor.ink.opacity(selected ? 0.07 : (hover ? 0.035 : 0)))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Building blocks

/// A grouped panel: rows separated by inset hairlines, an optional heading above and a caption below.
struct SettingsGroup<Rows: View>: View {
    var heading: String?
    var footer: String?
    @ViewBuilder var rows: Rows

    init(_ heading: String? = nil, footer: String? = nil, @ViewBuilder rows: () -> Rows) {
        self.heading = heading; self.footer = footer; self.rows = rows()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let heading {
                Text(heading).font(HaloType.sf(13, .semibold)).foregroundStyle(HaloColor.ink)
                    .padding(.leading, 2).padding(.top, 4)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                _VariadicView.Tree(DividedRows()) { rows }
            }
            .haloSurface(.panel)
            if let footer {
                Text(footer).haloText(.caption).foregroundStyle(HaloColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
        }
    }
}

/// Puts an inset hairline between every pair of rows.
private struct DividedRows: _VariadicView_MultiViewRoot {
    func body(children: _VariadicView.Children) -> some View {
        let last = children.last?.id
        ForEach(children) { child in
            child
            if child.id != last { HaloRule().padding(.leading, HaloSpace.l) }
        }
    }
}

/// One 44 pt row: label on the left, control on the right.
struct SettingsRow<Control: View>: View {
    var label: String
    var detail: String?
    @ViewBuilder var control: Control
    init(_ label: String, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.label = label; self.detail = detail; self.control = control()
    }
    var body: some View {
        HStack(spacing: HaloSpace.m) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(HaloType.sf(13)).foregroundStyle(HaloColor.ink)
                if let detail {
                    Text(detail).haloText(.caption).foregroundStyle(HaloColor.inkSecondary).lineLimit(2)
                }
            }
            Spacer(minLength: HaloSpace.s)
            control
        }
        .settingsRowPadding()
    }
}

/// A switch row.
struct SettingsToggle: View {
    var label: String
    @Binding var isOn: Bool
    init(_ label: String, isOn: Binding<Bool>) { self.label = label; _isOn = isOn }
    var body: some View {
        Toggle(label, isOn: $isOn).toggleStyle(.halo).settingsRowPadding()
    }
}

extension View {
    func settingsRowPadding() -> some View {
        padding(.horizontal, HaloSpace.l).padding(.vertical, 6).frame(minHeight: 44)
    }
}

/// A native slider tinted ink, with its value as quiet tabular text beside it.
struct SettingsSlider<V: BinaryFloatingPoint>: View where V.Stride: BinaryFloatingPoint {
    @Binding var value: V
    var range: ClosedRange<V>
    var step: V
    var format: (V) -> String

    var body: some View {
        HStack(spacing: 10) {
            // No `step:` here: AppKit draws tick marks for stepped sliders. Snap in the binding instead.
            Slider(value: Binding(get: { value }, set: { v in
                let snapped = ((v - range.lowerBound) / step).rounded() * step + range.lowerBound
                let clamped = min(range.upperBound, max(range.lowerBound, snapped))
                if clamped != value { value = clamped }
            }), in: range)
                .controlSize(.small)
                .tint(HaloColor.ink)
                .frame(width: 200)
                .labelsHidden()
            Text(format(value)).font(HaloType.numeric(12)).foregroundStyle(HaloColor.inkSecondary)
                .frame(width: 52, alignment: .trailing)
        }
    }
}

// MARK: - Prompter

private struct PrompterPane: View {
    @EnvironmentObject var model: AppModel
    var previewPlaying: Bool
    @State private var screens: [ScreenOption] = ScreenOption.all()
    private var s: Binding<HaloSettings> { $model.settings }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Measured, not computed: a visible scroll bar takes some of the column.
            GeometryReader { g in
                AnimatedPreview(width: g.size.width, settings: model.settings,
                                notch: CameraAnchor.notchRect(OverlayController.shared.targetScreen())?.size ?? .zero,
                                playing: previewPlaying)
                    .animation(HaloMotion.respecting(HaloMotion.settle), value: model.settings)
            }
            .frame(height: 176)

            SettingsGroup {
                SettingsRow("Text size") { SettingsSlider(value: s.fontSize, range: 14...56, step: 1) { "\(Int($0)) pt" } }
                SettingsRow("Typeface") {
                    HaloSegmented(selection: Binding(get: { model.settings.fontStyle }, set: {
                        model.settings.fontStyle = $0
                        model.settings.useDyslexiaFriendlyFont = ($0 == .legible)
                    }), options: [.init(.rounded, "Rounded"), .init(.serif, "Serif"), .init(.legible, "Legible")], compact: true)
                }
                SettingsRow("Width") { SettingsSlider(value: s.width, range: 320...1100, step: 10) { "\(Int($0)) pt" } }
                SettingsRow("Lines") {
                    HStack(spacing: 6) {
                        Text("\(model.settings.visibleLines)").font(HaloType.numeric(13)).foregroundStyle(HaloColor.ink)
                        Stepper("Lines", value: s.visibleLines, in: 1...8).labelsHidden().controlSize(.small)
                    }
                }
                SettingsRow("Background") {
                    SettingsSlider(value: s.backgroundOpacity, range: 0.4...1, step: 0.05) { "\(Int(($0 * 100).rounded()))%" }
                }
            }

            SettingsGroup {
                SettingsToggle("Show elapsed time", isOn: s.showTimer)
                SettingsToggle("Show speaking pace", isOn: s.showPace)
                SettingsToggle("Mirror text for a beam-splitter glass", isOn: s.mirror)
            }

            SettingsGroup("Position",
                          footer: "Using an external webcam, or a screen without a notch? Calibrate, then drag the prompter right under the camera. Halo remembers the spot for each display.") {
                SettingsRow("Display") {
                    Picker("Display", selection: Binding(get: { model.settings.displayID.map(Int64.init) ?? -1 },
                                                         set: { model.settings.displayID = $0 < 0 ? nil : UInt32($0) })) {
                        Text("Automatic (built-in camera)").tag(Int64(-1))
                        Divider()
                        ForEach(screens) { o in Text(o.label).tag(Int64(o.id)) }
                    }
                    .labelsHidden().pickerStyle(.menu).fixedSize()
                }
                SettingsRow("Position", detail: placementSummary) {
                    HStack(spacing: HaloSpace.s) {
                        if hasCustomPlacement {
                            Button("Reset") {
                                model.settings.placements[OverlayController.shared.targetScreen().uuidString] = nil
                            }
                            .buttonStyle(HaloButtonStyle(kind: .quiet, compact: true))
                        }
                        Button("Calibrate…") { OverlayController.shared.beginCalibration() }
                            .buttonStyle(HaloButtonStyle(kind: .secondary, compact: true))
                    }
                }
            }

            SettingsGroup {
                SettingsToggle("Show a rehearsal report when you stop", isOn: s.showRehearsalReport)
                SettingsToggle("Play opening animation", isOn: s.playOpeningAnimation)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = ScreenOption.all()
        }
    }

    private var hasCustomPlacement: Bool {
        let p = model.settings.placements[OverlayController.shared.targetScreen().uuidString]
        return p != nil && p != Placement()
    }

    private var placementSummary: String {
        let screen = OverlayController.shared.targetScreen()
        guard let p = model.settings.placements[screen.uuidString], p != Placement() else {
            return screen.hasNotch ? "Under the notch" : "Top centre"
        }
        return p.dy > 2 ? "\(Int(p.dy)) pt below the top" : "\(Int(abs(p.dx))) pt \(p.dx < 0 ? "left" : "right") of centre"
    }
}

// MARK: - Voice

private struct VoicePane: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var mic = MicTester()
    private var s: Binding<HaloSettings> { $model.settings }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroup(footer: followFooter) {
                SettingsRow("Follow") {
                    HaloSegmented(selection: s.followMode, options: [
                        .init(.voice, "Voice"), .init(.autoScroll, "Steady"), .init(.manual, "Manual"),
                    ], compact: true)
                }
                if model.settings.followMode == .autoScroll {
                    SettingsRow("Pace") {
                        SettingsSlider(value: s.autoScrollWPM, range: 80...220, step: 5) { "\(Int($0)) wpm" }
                    }
                    SettingsRow("Wait after a pause") {
                        SettingsSlider(value: s.silenceHold, range: 0.3...2.0, step: 0.1) { String(format: "%.1f s", $0) }
                    }
                }
            }

            SettingsGroup(footer: "Speech is recognised on this Mac. Nothing you say is recorded or sent anywhere.") {
                SettingsRow("Microphone", detail: mic.name) {
                    HStack(spacing: 12) {
                        if mic.running {
                            HaloLevelMeter(level: mic.level, segments: 12, segmentSize: CGSize(width: 5, height: 5))
                        }
                        Button(mic.running ? "Stop" : "Test") { mic.running ? mic.stop() : mic.start() }
                            .buttonStyle(HaloButtonStyle(kind: .secondary, compact: true))
                            .disabled(mic.denied)
                    }
                }
                SettingsRow("Language") {
                    Picker("Language", selection: Binding(get: { model.settings.localeIdentifier ?? "" },
                                                          set: { model.settings.localeIdentifier = $0.isEmpty ? nil : $0 })) {
                        Text(systemLanguageName).tag("")
                        Divider()
                        ForEach(LanguageOption.all) { o in Text(o.name).tag(o.id) }
                    }
                    .labelsHidden().pickerStyle(.menu).fixedSize()
                }
            }
        }
        .onDisappear { mic.stop() }
    }

    private var systemLanguageName: String {
        "System (\(Locale.current.localizedString(forIdentifier: Locale.current.identifier) ?? "default"))"
    }

    private var followFooter: String {
        switch model.settings.followMode {
        case .voice: "Halo follows you word by word, waits when you pause, and catches up when you skip ahead. Click any word to jump there."
        case .autoScroll: "Scrolls at a steady pace while you talk, and waits when you go quiet."
        case .manual: "You move it with the trackpad, the arrow keys, or by clicking a word. The microphone stays off."
        }
    }
}

/// Runs the microphone only while you're testing it, so Settings never listens on its own.
@MainActor
final class MicTester: ObservableObject {
    @Published var level: Float = 0
    @Published var running = false
    private var capture: MicrophoneCapture?

    var name: String { AVCaptureDevice.default(for: .audio)?.localizedName ?? "No microphone found" }
    var denied: Bool {
        let s = AVCaptureDevice.authorizationStatus(for: .audio)
        return s == .denied || s == .restricted
    }

    func start() {
        guard capture == nil else { return }
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                DispatchQueue.main.async { MainActor.assumeIsolated { if ok { self.start() } } }
            }
            return
        }
        let cap = MicrophoneCapture()
        let meter = LevelMeter()
        do {
            try cap.start(buffers: { [weak self] buffer in
                guard let l = meter.process(buffer) else { return }
                Task { @MainActor in self?.level = l }
            }, events: { _ in })
            capture = cap
            running = true
        } catch {
            running = false
        }
    }

    func stop() {
        capture?.stop(); capture = nil
        running = false; level = 0
    }
}

// MARK: - Slides

private struct SlidesPane: View {
    @ObservedObject private var slides = SlideSync.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroup(footer: "When a Keynote or PowerPoint slideshow is playing, the prompter jumps to the notes for the slide on screen.") {
                SettingsToggle("Follow Keynote and PowerPoint", isOn: Binding(get: { slides.isFollowing }, set: { on in
                    if on != slides.isFollowing { slides.toggle() }
                }))
                if slides.isFollowing {
                    SettingsRow("Status") {
                        Text(slides.status).font(HaloType.sf(12)).foregroundStyle(HaloColor.inkSecondary)
                            .lineLimit(1).truncationMode(.middle).frame(maxWidth: 320, alignment: .trailing)
                    }
                }
            }

            SettingsGroup("Slide notes", footer: "Turns the presenter notes of the open deck into a new script, one paragraph per slide.") {
                SettingsRow("Keynote") {
                    Button("Import notes") { Task { await SlideSync.shared.importOpenDeck(from: .keynote) } }
                        .buttonStyle(HaloButtonStyle(kind: .secondary, compact: true))
                }
                SettingsRow("PowerPoint") {
                    Button("Import notes") { Task { await SlideSync.shared.importOpenDeck(from: .powerpoint) } }
                        .buttonStyle(HaloButtonStyle(kind: .secondary, compact: true))
                }
            }
        }
    }
}

// MARK: - Shortcuts

private struct ShortcutsPane: View {
    @State private var recording: HotkeyAction?
    @State private var revision = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsGroup(footer: "These work in any app, even with Zoom or Keynote in front. Click a shortcut and press the new keys. Delete turns it off. Esc cancels.") {
                ForEach(HotkeyAction.allCases, id: \.self) { a in
                    SettingsRow(ShortcutRecorder.label(a)) {
                        HStack(spacing: HaloSpace.s) {
                            if GlobalHotkeys.shared.conflicts.contains(a) {
                                Text("Used by another app").haloText(.caption).foregroundStyle(HaloColor.skipped)
                            }
                            ShortcutRecorder(action: a, recording: $recording) { revision += 1 }
                        }
                    }
                }
            }
            .id(revision)
            HStack {
                Spacer()
                Button("Restore defaults") { HotkeyStore.resetToDefaults(); revision += 1 }
                    .buttonStyle(HaloButtonStyle(kind: .secondary, compact: true))
            }
        }
    }
}

/// A global shortcut shown as plain text ("⌥ Space"), like a menu. Click to record a new one.
struct ShortcutRecorder: View {
    var action: HotkeyAction
    @Binding var recording: HotkeyAction?
    var changed: () -> Void
    @State private var monitor: Any?
    @State private var hover = false

    private var isRecording: Bool { recording == action }

    static func label(_ a: HotkeyAction) -> String {
        switch a {
        case .startStop: "Go live or stop"
        case .pauseResume: "Pause or resume"
        case .back: "Back a sentence"
        case .forward: "Next sentence"
        case .restart: "Start over"
        }
    }

    /// "⌥ Space", "⌘↩", "⌃⌥P": modifiers run together, a space before a spelled-out key name.
    static func text(_ combo: KeyCombo) -> String {
        let keys = ShortcutText.keys(for: combo)
        let key = keys.last ?? ""
        return keys.dropLast().joined() + (key.count > 1 ? " " : "") + key
    }

    var body: some View {
        Button {
            isRecording ? stop() : start()
        } label: {
            Group {
                if isRecording {
                    Text("Type a shortcut").foregroundStyle(HaloColor.inkSecondary)
                } else if let combo = HotkeyStore.binding(for: action) {
                    Text(Self.text(combo)).foregroundStyle(HaloColor.ink)
                } else {
                    Text("None").foregroundStyle(HaloColor.inkTertiary)
                }
            }
            .font(HaloType.sf(13))
            .padding(.horizontal, 10)
            .frame(minWidth: 110, minHeight: 26, alignment: .trailing)
            .background {
                RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous)
                    .fill(isRecording || hover ? HaloColor.well : .clear)
                    .overlay(RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous)
                        .strokeBorder(isRecording ? HaloColor.ink.opacity(0.55) : .clear, lineWidth: 1.5))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .onChange(of: recording) { _, r in if r != action { removeMonitor() } }
        .onDisappear { removeMonitor() }
        .accessibilityLabel("\(Self.label(action)) shortcut")
    }

    private func start() {
        recording = action
        removeMonitor()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let code = Int(e.keyCode)
            if code == kVK_Escape { stop(); return nil }
            if code == kVK_Delete || code == kVK_ForwardDelete { HotkeyStore.set(nil, for: action); stop(); changed(); return nil }
            let mods = ShortcutText.carbonModifiers(e.modifierFlags)
            // Global shortcuts need a modifier (F-keys excepted) or they'd swallow ordinary typing.
            guard mods != 0 || ShortcutText.fKeys.contains(code) else { NSSound.beep(); return nil }
            HotkeyStore.set(KeyCombo(keyCode: UInt32(code), modifiers: mods), for: action)
            stop(); changed()
            return nil
        }
    }

    private func stop() {
        removeMonitor()
        if recording == action { recording = nil }
    }

    private func removeMonitor() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }
}

// MARK: - Privacy

private struct PrivacyPane: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var hidden = InvisibilityResultStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroup(footer: "Apple doesn't promise every app respects this, so check before you present, and again after a macOS update.") {
                SettingsToggle("Hide from screen share and recordings", isOn: $model.settings.hideFromScreenShare)
                SettingsRow("Last check", detail: lastCheckDetail) {
                    Button("Check now") { InvisibilityCheck.runAndPresent() }
                        .buttonStyle(HaloButtonStyle(kind: .secondary, compact: true))
                }
            }

            SettingsGroup("Permissions", footer: "Halo has no account and uploads nothing. Speech is recognised on this Mac.") {
                permissionRow("Microphone", granted: micStatus, pane: "Privacy_Microphone")
                permissionRow("Speech recognition", granted: speechStatus, pane: "Privacy_SpeechRecognition")
                permissionRow("Screen recording", granted: InvisibilityCheck.hasPermission ? true : nil,
                              pane: "Privacy_ScreenCapture", note: "Only for the check")
            }
        }
    }

    private var lastCheckDetail: String {
        guard let r = hidden.last else { return "Not run yet" }
        let when = r.date.formatted(.dateTime.weekday(.wide).hour().minute())
        switch r.verdict {
        case .hidden: return "Hidden from screen share, \(when)"
        case .visible: return "Visible in screen share, \(when)"
        case .permissionNeeded: return "Needs Screen Recording permission"
        case .inconclusive, .failed: return "Didn't finish, \(when)"
        }
    }

    /// true = allowed, false = denied, nil = not asked yet.
    private var micStatus: Bool? {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: true
        case .notDetermined: nil
        default: false
        }
    }

    private var speechStatus: Bool? {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: true
        case .notDetermined: nil
        default: false
        }
    }

    private func permissionRow(_ label: String, granted: Bool?, pane: String, note: String? = nil) -> some View {
        SettingsRow(label, detail: note) {
            HStack(spacing: 10) {
                switch granted {
                case true?:
                    Label("Allowed", systemImage: "checkmark.circle.fill").labelStyle(PermissionLabelStyle(color: HaloColor.covered))
                case false?:
                    Label("Off", systemImage: "xmark.circle").labelStyle(PermissionLabelStyle(color: HaloColor.skipped))
                case nil:
                    Text("Not asked yet").font(HaloType.sf(12)).foregroundStyle(HaloColor.inkSecondary)
                }
                if granted != true {
                    Button("Open System Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(HaloButtonStyle(kind: .secondary, compact: true))
                }
            }
        }
    }
}

private struct PermissionLabelStyle: LabelStyle {
    var color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 12, weight: .medium)).foregroundStyle(color)
            configuration.title.font(HaloType.sf(12)).foregroundStyle(HaloColor.inkSecondary)
        }
    }
}

// MARK: - Options

struct ScreenOption: Identifiable {
    let id: UInt32
    let label: String

    @MainActor static func all() -> [ScreenOption] {
        NSScreen.screens.compactMap { sc in
            guard let id = sc.displayID else { return nil }
            var tags: [String] = []
            if sc.hasNotch { tags.append("notch") } else if sc.isBuiltIn { tags.append("built-in") }
            if sc == NSScreen.screens.first { tags.append("menu bar") }
            let size = "\(Int(sc.frame.width))×\(Int(sc.frame.height))"
            return ScreenOption(id: id, label: "\(sc.localizedName), \(size)" + (tags.isEmpty ? "" : " (\(tags.joined(separator: ", ")))"))
        }
    }
}

struct LanguageOption: Identifiable {
    let id: String
    let name: String
    static let all: [LanguageOption] = SFSpeechRecognizer.supportedLocales()
        .map { LanguageOption(id: $0.identifier, name: Locale.current.localizedString(forIdentifier: $0.identifier) ?? $0.identifier) }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
}
