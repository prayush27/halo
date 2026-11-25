import AppKit
import Speech
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var screens: [ScreenOption] = ScreenOption.all()

    private var s: Binding<HaloSettings> { $model.settings }

    var body: some View {
        VStack(spacing: 0) {
            preview
            Form {
                following
                text
                display
                session
                privacy
            }
            .formStyle(.grouped)
        }
        .frame(width: 540, height: 720)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = ScreenOption.all()
        }
    }

    // MARK: Preview

    private var preview: some View {
        let notch = CameraAnchor.notchRect(OverlayController.shared.targetScreen())?.size ?? .zero
        return AnimatedPreview(width: 500, settings: model.settings, notch: notch)
            .padding(.top, 14).padding(.bottom, 4)
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.settings)
    }

    // MARK: Sections

    private var following: some View {
        Section {
            Picker("Follow mode", selection: s.followMode) {
                ForEach(FollowMode.allCases) { Text($0.label).tag($0) }
            }
            if model.settings.followMode == .autoScroll {
                LabeledContent("Scroll speed") {
                    HStack {
                        Slider(value: s.autoScrollWPM, in: 80...220, step: 5)
                        Text("\(Int(model.settings.autoScrollWPM)) wpm").monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 62, alignment: .trailing)
                    }
                }
            }
            Picker("Language", selection: s.localeIdentifier) {
                Text("System (\(Locale.current.localizedString(forIdentifier: Locale.current.identifier) ?? "default"))")
                    .tag(String?.none)
                Divider()
                ForEach(LanguageOption.all) { Text($0.name).tag(Optional($0.id)) }
            }
        } header: {
            Text("Following")
        } footer: {
            Text(followFooter).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var followFooter: String {
        switch model.settings.followMode {
        case .voice: "Halo follows you word by word, waits when you pause, and catches up when you skip. Scroll or click the text to jump."
        case .autoScroll: "Scrolls at a steady pace while you talk, and holds when you go quiet."
        case .manual: "Scroll the prompter with your trackpad, or click any word to jump there. The mic stays off."
        }
    }

    private var text: some View {
        Section("Text") {
            Picker("Typeface", selection: Binding(get: { model.settings.fontStyle }, set: {
                model.settings.fontStyle = $0
                model.settings.useDyslexiaFriendlyFont = ($0 == .legible)
            })) {
                ForEach(PrompterFontStyle.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            sliderRow("Size", value: s.fontSize, range: 14...56, step: 1) { "\(Int($0)) pt" }
            sliderRow("Width", value: s.width, range: 320...1100, step: 10) { "\(Int($0)) pt" }
            Stepper(value: s.visibleLines, in: 1...8) {
                LabeledContent("Visible lines") { Text("\(model.settings.visibleLines)").monospacedDigit() }
            }
            LabeledContent("Background") {
                HStack {
                    Slider(value: s.backgroundOpacity, in: 0.4...1)
                    Text("\(Int(model.settings.backgroundOpacity * 100))%").monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 62, alignment: .trailing)
                }
            }
            Toggle("Mirror text (beam-splitter glass)", isOn: s.mirror)
        }
    }

    private func sliderRow(_ title: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>, step: CGFloat,
                           label: @escaping (CGFloat) -> String) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: range, step: step)
                Text(label(value.wrappedValue)).monospacedDigit().foregroundStyle(.secondary).frame(width: 62, alignment: .trailing)
            }
        }
    }

    private var display: some View {
        Section {
            Picker("Show on", selection: s.displayID) {
                Text("Automatic (built-in camera)").tag(UInt32?.none)
                Divider()
                ForEach(screens) { o in
                    Text(o.label).tag(Optional(o.id))
                }
            }
            LabeledContent("Position") {
                HStack(spacing: 8) {
                    Text(placementSummary).foregroundStyle(.secondary)
                    Button("Calibrate…") { OverlayController.shared.beginCalibration() }
                    if hasCustomPlacement {
                        Button("Reset") {
                            model.settings.placements[OverlayController.shared.targetScreen().uuidString] = nil
                        }
                    }
                }
            }
        } header: {
            Text("Display")
        } footer: {
            Text("Using an external webcam or a screen without a notch? Calibrate to drag the prompter right under the camera. Halo remembers the spot for each display, and never opens on a display that's been unplugged.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var hasCustomPlacement: Bool {
        let p = model.settings.placements[OverlayController.shared.targetScreen().uuidString]
        return p != nil && p != Placement()
    }

    private var placementSummary: String {
        let screen = OverlayController.shared.targetScreen()
        guard let p = model.settings.placements[screen.uuidString], p != Placement() else {
            return screen.hasNotch ? "Under the notch" : "Top center"
        }
        return p.dy > 2 ? "Custom, floating" : "Custom"
    }

    private var session: some View {
        Section("During a session") {
            Toggle("Show timer", isOn: s.showTimer)
            Toggle("Show speaking pace", isOn: s.showPace)
            Toggle("Show rehearsal report when I stop", isOn: s.showRehearsalReport)
        }
    }

    private var privacy: some View {
        Section {
            Toggle("Hide from screen sharing and recordings", isOn: s.hideFromScreenShare)
        } header: {
            Text("Privacy")
        } footer: {
            Text("Hidden from most screen shares. Apple doesn't guarantee it for every app, so test before you present. Speech is recognized on this Mac; Halo never uploads your voice or scripts, and has no account.")
                .font(.caption).foregroundStyle(.secondary)
        }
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
            return ScreenOption(id: id, label: "\(sc.localizedName) — \(size)" + (tags.isEmpty ? "" : " (\(tags.joined(separator: ", ")))"))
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
