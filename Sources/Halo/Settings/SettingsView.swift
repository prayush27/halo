import AppKit
import Carbon.HIToolbox
import Speech
import SwiftUI

// Settings: "the rack". A console sidebar of numbered channels on the left, a dark monitor with the live
// prompter on the right, and under it one rack unit (a single panel of rows) per section.

enum SettingsSection: String, CaseIterable, Identifiable {
    case following, text, display, session, privacy, shortcuts
    var id: String { rawValue }
    var slate: String {
        switch self {
        case .following: "Following"
        case .text: "Text"
        case .display: "Display"
        case .session: "Session"
        case .privacy: "Privacy"
        case .shortcuts: "Shortcuts"
        }
    }
    var title: String {
        switch self {
        case .following: "How Halo keeps your place"
        case .text: "What the prompter looks like"
        case .display: "Where it hangs"
        case .session: "While you're live"
        case .privacy: "Who can see it"
        case .shortcuts: "Keys that work from any app"
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var section: SettingsSection
    @State private var screens: [ScreenOption] = ScreenOption.all()
    @ObservedObject private var hidden = InvisibilityResultStore.shared
    var previewPlaying = true

    init(section: SettingsSection = .following, previewPlaying: Bool = true) {
        _section = State(initialValue: section)
        self.previewPlaying = previewPlaying
    }

    static let size = CGSize(width: 720, height: 620)
    private var s: Binding<HaloSettings> { $model.settings }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            HaloRule(vertical: true)
            VStack(alignment: .leading, spacing: 0) {
                monitor
                ScrollView {
                    VStack(alignment: .leading, spacing: HaloSpace.m) {
                        Text(section.title).haloText(.heading).foregroundStyle(HaloColor.ink)
                        content
                    }
                    .padding(.horizontal, HaloSpace.xl).padding(.top, HaloSpace.l).padding(.bottom, HaloSpace.xl)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
            }
            .background(HaloColor.canvas)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(HaloColor.canvas)
        .background(WindowConfigurator { [section, previewPlaying] w in
            // AppDelegate builds a plain titled window; reshape it once into Halo's edge-to-edge console window.
            guard !w.styleMask.contains(.fullSizeContentView) else { return }
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            DispatchQueue.main.async {
                w.styleMask.insert(.fullSizeContentView)
                w.haloSetContent(SettingsView(section: section, previewPlaying: previewPlaying)
                    .environmentObject(AppModel.shared), size: Self.size)
            }
        })
        .ignoresSafeArea()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = ScreenOption.all()
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: 46) // traffic lights
            Text("Settings").font(HaloType.display(26)).tracking(-0.3).foregroundStyle(HaloColor.ink)
                .padding(.leading, 20).padding(.bottom, HaloSpace.l)
            SlateLabel("Channels").padding(.leading, 20).padding(.bottom, HaloSpace.s)
            VStack(spacing: 2) {
                ForEach(Array(SettingsSection.allCases.enumerated()), id: \.element) { i, sec in
                    ChannelRow(index: i + 1, label: sec.slate, selected: sec == section) { section = sec }
                }
            }
            .padding(.horizontal, 10)
            Spacer()
            VStack(alignment: .leading, spacing: 4) {
                SlateLabel("Free · no account")
                Text("Nothing you say leaves this Mac.").font(HaloType.ui(11)).foregroundStyle(HaloColor.inkTertiary)
            }
            .padding(20)
        }
        .frame(width: 188)
        .frame(maxHeight: .infinity)
        .background(HaloColor.chrome)
    }

    // MARK: Monitor

    private var monitor: some View {
        let notch = CameraAnchor.notchRect(OverlayController.shared.targetScreen())?.size ?? .zero
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                SlateLabel("Monitor")
                Spacer()
                SlateLabel("\(Int(model.settings.fontSize)) pt · \(model.settings.visibleLines) lines · \(Int(model.settings.width)) wide")
            }
            AnimatedPreview(width: Self.size.width - 188 - 1 - 2 * HaloSpace.xl, settings: model.settings, notch: notch,
                            playing: previewPlaying)
                .animation(HaloMotion.respecting(HaloMotion.settle), value: model.settings)
        }
        .padding(.horizontal, HaloSpace.xl).padding(.top, 40).padding(.bottom, HaloSpace.s)
    }

    @ViewBuilder private var content: some View {
        switch section {
        case .following: following
        case .text: text
        case .display: display
        case .session: session
        case .privacy: privacy
        case .shortcuts: shortcuts
        }
    }

    // MARK: Following

    private var following: some View {
        RackUnit(footer: followFooter) {
            RackRow("Mode") {
                HaloSegmented(selection: s.followMode, options: [
                    .init(.voice, "Voice"), .init(.autoScroll, "Steady"), .init(.manual, "Manual"),
                ], compact: true)
            }
            if model.settings.followMode == .autoScroll {
                RackRule()
                RackRow("Steady speed") {
                    RackSlider(value: s.autoScrollWPM, range: 80...220, step: 5) { "\(Int($0)) wpm" }
                }
                RackRule()
                RackRow("Hold after silence") {
                    RackSlider(value: s.silenceHold, range: 0.3...2.0, step: 0.1) { String(format: "%.1f s", $0) }
                }
            }
            RackRule()
            RackRow("Language") {
                PopUpChoice(value: languageName) {
                    let m = model
                    let current = m.settings.localeIdentifier
                    return [.init(title: systemLanguageName, checked: current == nil) { m.settings.localeIdentifier = nil }]
                        + LanguageOption.all.enumerated().map { i, o in
                            .init(title: o.name, checked: current == o.id, separatorBefore: i == 0) { m.settings.localeIdentifier = o.id }
                        }
                }
            }
        }
    }

    private var systemLanguageName: String {
        "System (\(Locale.current.localizedString(forIdentifier: Locale.current.identifier) ?? "default"))"
    }
    private var languageName: String {
        guard let id = model.settings.localeIdentifier else { return systemLanguageName }
        return LanguageOption.all.first { $0.id == id }?.name ?? id
    }

    private var followFooter: String {
        switch model.settings.followMode {
        case .voice: "Halo follows you word by word, waits when you pause, and catches up when you skip ahead. Click any word to jump there."
        case .autoScroll: "Scrolls at a steady pace while you talk, and holds when you go quiet."
        case .manual: "You drive: trackpad, arrow keys, or click a word. The mic stays off."
        }
    }

    // MARK: Text

    private var text: some View {
        RackUnit(footer: "Mirror flips the text for beam-splitter glass rigs. Everyone else leaves it off.") {
            RackRow("Typeface") {
                HaloSegmented(selection: Binding(get: { model.settings.fontStyle }, set: {
                    model.settings.fontStyle = $0
                    model.settings.useDyslexiaFriendlyFont = ($0 == .legible)
                }), options: [.init(.rounded, "Rounded"), .init(.serif, "Serif"), .init(.legible, "Legible")], compact: true)
            }
            RackRule()
            RackRow("Size") { RackSlider(value: s.fontSize, range: 14...56, step: 1) { "\(Int($0)) pt" } }
            RackRule()
            RackRow("Width") { RackSlider(value: s.width, range: 320...1100, step: 10) { "\(Int($0)) pt" } }
            RackRule()
            RackRow("Visible lines") { RackStepper(value: s.visibleLines, range: 1...8) }
            RackRule()
            RackRow("Background") {
                RackSlider(value: s.backgroundOpacity, range: 0.4...1, step: 0.05) { "\(Int(($0 * 100).rounded()))%" }
            }
            RackRule()
            Toggle("Mirror text", isOn: s.mirror).toggleStyle(.halo).rackPadding()
        }
    }

    // MARK: Display

    private var display: some View {
        RackUnit(footer: "External webcam, or a screen without a notch? Calibrate, then drag the prompter right under the camera. Halo remembers the spot for each display.") {
            RackRow("Show on") {
                PopUpChoice(value: screenName) {
                    let m = model
                    let current = m.settings.displayID
                    return [.init(title: "Automatic (built-in camera)", checked: current == nil) { m.settings.displayID = nil }]
                        + screens.enumerated().map { i, o in
                            .init(title: o.label, checked: current == o.id, separatorBefore: i == 0) { m.settings.displayID = o.id }
                        }
                }
            }
            RackRule()
            RackRow("Position") {
                HStack(spacing: HaloSpace.s) {
                    Text(placementSummary).font(HaloType.mono(11.5)).foregroundStyle(HaloColor.inkSecondary)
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
    }

    private var screenName: String {
        guard let id = model.settings.displayID else { return "Automatic (built-in camera)" }
        return screens.first { $0.id == id }?.label ?? "Display not connected"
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
        return p.dy > 2 ? "Custom, floating \(Int(p.dy)) pt down" : "Custom, \(Int(p.dx)) pt off centre"
    }

    // MARK: Session

    private var session: some View {
        RackUnit(footer: "The report shows run time, pace and filler words. It's worked out on this Mac and never saved to disk.") {
            Toggle("Show the timer", isOn: s.showTimer).toggleStyle(.halo).rackPadding()
            RackRule()
            Toggle("Show speaking pace", isOn: s.showPace).toggleStyle(.halo).rackPadding()
            RackRule()
            Toggle("Show the rehearsal report when I cut", isOn: s.showRehearsalReport).toggleStyle(.halo).rackPadding()
        }
    }

    // MARK: Privacy

    private var privacy: some View {
        RackUnit(footer: "Apple doesn't promise every app respects this, so run the check before you present. Speech is recognised on this Mac. Halo has no account and uploads nothing.") {
            Toggle("Hide from screen shares and recordings", isOn: s.hideFromScreenShare).toggleStyle(.halo).rackPadding()
            RackRule()
            RackRow("Last check") {
                HStack(spacing: HaloSpace.s) {
                    lastCheck
                    Button("Check now") { InvisibilityCheck.runAndPresent() }
                        .buttonStyle(HaloButtonStyle(kind: .secondary, compact: true))
                }
            }
        }
    }

    @ViewBuilder private var lastCheck: some View {
        if let r = hidden.last {
            HStack(spacing: 6) {
                Text(InvisibilityResultView.word(for: r.verdict))
                    .font(HaloType.ui(12.5, .semibold))
                    .foregroundStyle(r.verdict == .hidden ? HaloColor.covered : HaloColor.skipped)
                Text(r.date.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
                    .font(HaloType.mono(11)).foregroundStyle(HaloColor.inkTertiary)
            }
        } else {
            Text("Not run yet").font(HaloType.ui(12.5)).foregroundStyle(HaloColor.inkTertiary)
        }
    }

    // MARK: Shortcuts

    private var shortcuts: some View {
        ShortcutsRack()
    }
}

// MARK: - Shortcuts

private struct ShortcutsRack: View {
    @State private var recording: HotkeyAction?
    @State private var revision = 0

    static func label(_ a: HotkeyAction) -> String {
        switch a {
        case .startStop: "Go live / cut"
        case .pauseResume: "Hold / resume"
        case .back: "Back a sentence"
        case .forward: "Forward a sentence"
        case .restart: "From the top"
        }
    }

    var body: some View {
        RackUnit(footer: "These work while Zoom or Keynote is in front. Click a shortcut, then press the new keys. ⌫ turns it off, esc cancels.") {
            ForEach(Array(HotkeyAction.allCases.enumerated()), id: \.element) { i, a in
                if i > 0 { RackRule() }
                RackRow(Self.label(a)) {
                    HStack(spacing: HaloSpace.s) {
                        if GlobalHotkeys.shared.conflicts.contains(a) {
                            Text("Taken by another app").font(HaloType.ui(11)).foregroundStyle(HaloColor.skipped)
                        }
                        ShortcutRecorder(action: a, recording: $recording) { revision += 1 }
                    }
                }
            }
        }
        .id(revision)
        HStack {
            Spacer()
            Button("Restore the defaults") { HotkeyStore.resetToDefaults(); revision += 1 }
                .buttonStyle(HaloButtonStyle(kind: .quiet, compact: true))
        }
    }
}

/// Shows a global shortcut as keycaps; click to record a new one.
struct ShortcutRecorder: View {
    var action: HotkeyAction
    @Binding var recording: HotkeyAction?
    var changed: () -> Void
    @State private var monitor: Any?
    @State private var hover = false

    private var isRecording: Bool { recording == action }

    var body: some View {
        Button {
            isRecording ? stop() : start()
        } label: {
            HStack(spacing: 2) {
                if isRecording {
                    Text("Press keys…").font(HaloType.mono(11, .medium)).foregroundStyle(HaloColor.cueInk)
                        .padding(.horizontal, 4)
                } else if let combo = HotkeyStore.binding(for: action) {
                    ForEach(Array(ShortcutText.keys(for: combo).enumerated()), id: \.offset) { _, k in Keycap(k) }
                } else {
                    Text("Off").font(HaloType.mono(11)).foregroundStyle(HaloColor.inkTertiary).padding(.horizontal, 4)
                }
            }
            .frame(minWidth: 92, minHeight: 26, alignment: .trailing)
            .padding(.horizontal, 5)
            .background {
                RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous)
                    .fill(isRecording ? HaloColor.cueWash : (hover ? HaloColor.ink.opacity(0.05) : .clear))
                    .overlay(RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous)
                        .strokeBorder(isRecording ? HaloColor.cue : .clear, lineWidth: 1))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .onChange(of: recording) { _, r in if r != action { removeMonitor() } }
        .onDisappear { removeMonitor() }
        .accessibilityLabel("\(ShortcutsRack.label(action)) shortcut")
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

// MARK: - Rack parts

/// Sidebar channel: `01  FOLLOWING`, selected = page-coloured row with the gold cue mark.
private struct ChannelRow: View {
    var index: Int
    var label: String
    var selected: Bool
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(String(format: "%02d", index)).font(HaloType.mono(11, .medium))
                    .foregroundStyle(selected ? HaloColor.cueInk : HaloColor.inkTertiary)
                Text(label).haloText(.slate).font(HaloType.mono(10.5, .medium))
                    .foregroundStyle(selected ? HaloColor.ink : HaloColor.inkSecondary)
                Spacer()
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: HaloRadius.row, style: .continuous).fill(HaloColor.page)
                        .overlay(RoundedRectangle(cornerRadius: HaloRadius.row, style: .continuous).strokeBorder(HaloColor.hairline))
                } else if hover {
                    RoundedRectangle(cornerRadius: HaloRadius.row, style: .continuous).fill(HaloColor.ink.opacity(0.04))
                }
            }
            .overlay(alignment: .leading) { if selected { CueMark(size: 8).offset(x: -6) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// One rack unit: a single panel of rows separated by hairlines, with a caption underneath.
struct RackUnit<Rows: View>: View {
    var footer: String?
    @ViewBuilder var rows: Rows
    var body: some View {
        VStack(alignment: .leading, spacing: HaloSpace.s) {
            VStack(spacing: 0) { rows }
                .haloSurface(.panel)
            if let footer {
                Text(footer).haloText(.caption).foregroundStyle(HaloColor.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
        }
    }
}

struct RackRow<Control: View>: View {
    var label: String
    @ViewBuilder var control: Control
    init(_ label: String, @ViewBuilder control: () -> Control) { self.label = label; self.control = control() }
    var body: some View {
        HStack(spacing: HaloSpace.m) {
            Text(label).haloText(.body).foregroundStyle(HaloColor.ink)
            Spacer(minLength: HaloSpace.s)
            control
        }
        .rackPadding()
    }
}

struct RackRule: View {
    var body: some View { HaloRule().padding(.leading, HaloSpace.l) }
}

extension View {
    func rackPadding() -> some View { padding(.horizontal, HaloSpace.l).frame(minHeight: 44) }
}

/// Halo slider (ink, never blue) with a mono readout.
struct RackSlider<V: BinaryFloatingPoint>: View where V.Stride: BinaryFloatingPoint {
    @Binding var value: V
    var range: ClosedRange<V>
    var step: V
    var format: (V) -> String
    var body: some View {
        HStack(spacing: HaloSpace.m) {
            HaloSlider(value: $value, range: range, step: step).frame(width: 170)
            Text(format(value)).haloText(.numeric).foregroundStyle(HaloColor.inkSecondary)
                .frame(width: 56, alignment: .trailing)
        }
    }
}

/// `[−] 3 [+]` with machined keys instead of the system stepper.
struct RackStepper: View {
    @Binding var value: Int
    var range: ClosedRange<Int>
    var body: some View {
        HStack(spacing: 0) {
            key("−", enabled: value > range.lowerBound) { value -= 1 }
            Text("\(value)").haloText(.readout).foregroundStyle(HaloColor.ink).frame(width: 34)
                .contentTransition(.numericText())
            key("+", enabled: value < range.upperBound) { value += 1 }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous).fill(HaloColor.well)
            .overlay(RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous).strokeBorder(HaloColor.hairline)))
    }
    private func key(_ t: String, enabled: Bool, _ f: @escaping () -> Void) -> some View {
        Button { withAnimation(HaloMotion.respecting(HaloMotion.snap)) { f() } } label: {
            Text(t).font(HaloType.mono(13, .medium)).frame(width: 24, height: 22)
                .background(RoundedRectangle(cornerRadius: HaloRadius.control - 2, style: .continuous).fill(HaloColor.raised)
                    .shadow(color: .black.opacity(0.1), radius: 0.5, y: 0.5))
        }
        .buttonStyle(.plain).foregroundStyle(HaloColor.ink).disabled(!enabled).opacity(enabled ? 1 : 0.4)
    }
}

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
            return ScreenOption(id: id, label: "\(sc.localizedName) · \(size)" + (tags.isEmpty ? "" : " (\(tags.joined(separator: ", ")))"))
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

