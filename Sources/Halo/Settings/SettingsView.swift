import AppKit
import AVFoundation
import Carbon.HIToolbox
import Speech
import SwiftUI
import HaloCore

// Settings (DESIGN-v4 "Light"). A small dark window in the manner of a classic Mac preference pane: the real
// prompter hangs from the top edge showing your words exactly as they will look live, and its light falls
// down the window onto a short grid of controls with right-aligned labels. Groups are separated by air and a
// single `rim` hairline, never boxes. Everything else sits one level down, behind "More…".

enum SettingsPage: String, CaseIterable, Identifiable {
    case main, more
    var id: String { rawValue }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var page: SettingsPage
    @State private var mainHeight: CGFloat = 0
    @State private var moreHeight: CGFloat = 640
    @State private var windowRef = WindowRef()
    var previewPlaying = true

    init(page: SettingsPage = .main, previewPlaying: Bool = true) {
        _page = State(initialValue: page)
        self.previewPlaying = previewPlaying
    }

    static let width: CGFloat = 680
    /// The More page grows the window to fit, up to this; past it, it scrolls.
    static let maxMoreHeight: CGFloat = 760
    /// How far the two pages travel when they swap (the editor's slide, a little shorter).
    static let slide: CGFloat = 40

    private var height: CGFloat { page == .main ? max(mainHeight, 300) : min(max(moreHeight, 400), Self.maxMoreHeight) }

    var body: some View {
        ZStack(alignment: .top) {
            VoidBackground()
            // The prompter's light spills from under it, down onto the controls.
            SoftStageLight(intensity: page == .main ? 1.15 : 0.55, reach: 440)
                .padding(.top, page == .main ? 72 : 0)
                .animation(HaloMotion.ui, value: page)
            if page == .main {
                MainPage(previewPlaying: previewPlaying) { go(.more) }
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { mainHeight = $0 }
                    .transition(.asymmetric(insertion: .offset(x: -Self.slide).combined(with: .opacity).animation(HaloMotion.content),
                                            removal: .offset(x: -Self.slide).combined(with: .opacity)))
            } else {
                MorePage { moreHeight = $0 }
                    .transition(.asymmetric(insertion: .offset(x: Self.slide).combined(with: .opacity).animation(HaloMotion.content),
                                            removal: .offset(x: Self.slide).combined(with: .opacity)))
            }
            WindowDragStrip().frame(height: 32)
            if page == .more {
                HStack {
                    TitlebarButton(symbol: "chevron.left", help: "Back (⌘[)") { go(.main) }
                        .keyboardShortcut("[", modifiers: .command)
                    Spacer()
                }
                .padding(.leading, 76).padding(.top, 2)
                .transition(.haloRise)
            }
        }
        .frame(width: Self.width, height: height, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(LightColor.void)
        .environment(\.colorScheme, .dark)
        .background(WindowConfigurator { [page, previewPlaying, windowRef] w in
            // AppDelegate builds a plain titled window; reshape it once into an edge-to-edge window.
            guard !w.styleMask.contains(.fullSizeContentView) else { windowRef.window = w; return }
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.backgroundColor = NSColor(hex: 0x050506)
            w.appearance = NSAppearance(named: .darkAqua)
            DispatchQueue.main.async {
                w.styleMask.insert(.fullSizeContentView)
                w.haloSetContent(SettingsView(page: page, previewPlaying: previewPlaying)
                    .environmentObject(AppModel.shared), size: CGSize(width: Self.width, height: 460))
            }
        })
        .onChange(of: height, initial: true) { _, h in resize(to: h) }
        .ignoresSafeArea()
    }

    private func go(_ p: SettingsPage) {
        withAnimation(HaloMotion.ui) { page = p }
    }

    /// Grows or shrinks the window to fit the page, keeping its top edge still.
    private func resize(to h: CGFloat) {
        DispatchQueue.main.async {
            guard let w = windowRef.window, abs(w.frame.height - h) > 0.5 else { return }
            let f = w.frame
            w.setFrame(NSRect(x: f.minX, y: f.maxY - h, width: Self.width, height: h),
                       display: true, animate: w.isVisible && !HaloMotion.reduceMotion)
        }
    }
}

/// The hosting window, held without making SwiftUI re-render when it arrives.
final class WindowRef {
    weak var window: NSWindow?
}

// MARK: - Main page

private struct MainPage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var hidden = HiddenCheck.shared
    var previewPlaying: Bool
    var more: () -> Void
    @State private var showResult = false
    @State private var shown = false
    private var s: Binding<HaloSettings> { $model.settings }

    var body: some View {
        VStack(spacing: 0) {
            NotchPreview(settings: model.settings, playing: previewPlaying)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 16) {
                GridRow {
                    FormLabel("Text size")
                    ValueSlider(value: s.fontSize, range: 14...56, step: 1) { "\(Int($0)) pt" }
                }
                GridRow {
                    FormLabel("Width")
                    ValueSlider(value: s.width, range: 280...1100, step: 10) { "\(Int($0)) pt" }
                }
                GridRow(alignment: .firstTextBaseline) {
                    FormLabel("Typeface")
                    TextChoice(selection: Binding(get: { model.settings.fontStyle }, set: {
                        model.settings.fontStyle = $0
                        model.settings.useDyslexiaFriendlyFont = ($0 == .legible)
                    }), options: PrompterFontStyle.allCases.map { ($0, $0.label) }) { style in
                        style.swiftUIFont(size: 13, weight: .regular)
                    }
                }
                GroupGap()
                GridRow(alignment: .firstTextBaseline) {
                    FormLabel("Follow")
                    TextChoice(selection: s.followMode, options: [(.voice, "Voice"), (.autoScroll, "Steady"), (.manual, "Manual")])
                        .help(followHelp)
                }
                if model.settings.followMode == .autoScroll {
                    GridRow {
                        FormLabel("Speed")
                        SpeedDial(wpm: s.autoScrollWPM)
                    }
                    .transition(.haloRise)
                    GridRow {
                        FormLabel("Pause after")
                        ValueSlider(value: s.silenceHold, range: 0.3...2.0, step: 0.1) { String(format: "%.1f s", $0) }
                            .help("Steady scroll stops when you’ve been quiet this long")
                    }
                    .transition(.haloRise)
                }
                GroupGap()
                GridRow(alignment: .firstTextBaseline) {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    HStack(alignment: .firstTextBaseline, spacing: 18) {
                        Checkbox("Hide from screen share", isOn: s.hideFromScreenShare)
                        Button(hidden.running ? "Checking…" : "Check now") {
                            showResult = true
                            Task { await hidden.check() }
                        }
                        .buttonStyle(TextActionStyle())
                        .disabled(hidden.running)
                        .popover(isPresented: $showResult, arrowEdge: .bottom) {
                            HiddenCheckResultView().environmentObject(model)
                        }
                    }
                }
                GridRow(alignment: .firstTextBaseline) {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Checkbox("Mirror text", isOn: s.mirror)
                        .help("Flips the words for a beam-splitter glass")
                }
                GridRow(alignment: .firstTextBaseline) {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Button("More…", action: more).buttonStyle(TextActionStyle())
                }
                .padding(.top, 8)
            }
            .padding(.top, 24)
            .padding(.bottom, 32)
            .padding(.trailing, FormMetrics.labelWidth * 0.35)
            .animation(HaloMotion.ui, value: model.settings.followMode)
            .lightEntrance(shown)
        }
        .frame(width: SettingsView.width)
        .onAppear { shown = true }
    }

    private var followHelp: String {
        switch model.settings.followMode {
        case .voice: "Follows you word by word and waits when you pause"
        case .autoScroll: "Scrolls at a steady speed while you talk"
        case .manual: "Moves only when you scroll, press the arrow keys or click a word"
        }
    }
}

/// The notch, hanging from the window's top edge, drawn by the real prompter surface so text size, width,
/// typeface, mirroring and follow mode look exactly as they will live. In steady mode it scrolls at your speed.
private struct NotchPreview: View {
    var settings: HaloSettings
    var playing: Bool
    @State private var position = 4

    /// The space the preview gets: the window minus room for the traffic lights on both sides.
    static let sideMargin: CGFloat = 92
    static let height: CGFloat = 136

    static let sampleText = """
    Hi everyone. For those who don’t know me, I’m Sam, and I’ve known Daniel since we were eleven and he tried \
    to sell me my own bike. He has not changed much. He still negotiates everything, and he still can’t whistle.
    """
    static let words = TextNormalizer.tokenize(sampleText)

    var body: some View {
        var s = settings
        s.visibleLines = min(settings.visibleLines, 2)
        let notch = Self.notchSize
        let metrics = PrompterMetrics(settings: s, notch: notch, floating: false)
        let visible = metrics.shapeWidth + 2 * metrics.shoulder
        let scale = min(1, (SettingsView.width - 2 * Self.sideMargin) / visible,
                        Self.height / metrics.shapeHeight)
        var content = PrompterContent(mode: .script, body: Self.sampleText, words: Self.words,
                                      position: min(position, Self.words.count), speaking: true, level: 0.4,
                                      elapsed: 4, wpm: nil)
        content.followMode = s.followMode
        return PrompterSurface(content: content, metrics: metrics, expanded: true)
            // The camera, where the hardware has it: centred in the notch band, a little right.
            .overlay(alignment: .top) {
                HStack(spacing: 6) {
                    CameraLens(diameter: 9)
                    Circle().fill(Color.white.opacity(0.06)).frame(width: 3, height: 3)
                }
                .frame(height: notch.height)
                .offset(x: 14, y: -1)
            }
            .scaleEffect(scale, anchor: .top)
            .frame(width: metrics.panelSize.width * scale, height: metrics.panelSize.height * scale, alignment: .top)
            .frame(width: SettingsView.width, height: Self.height, alignment: .top)
            .allowsHitTesting(false)
            .animation(HaloMotion.notch, value: settings.width)
            .animation(HaloMotion.notch, value: settings.fontSize)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Preview of the prompter")
            .task(id: playing && settings.followMode == .autoScroll ? settings.autoScrollWPM : 0) {
                guard playing, settings.followMode == .autoScroll else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60 / max(60, settings.autoScrollWPM)))
                    position = position >= Self.words.count + 3 ? 0 : position + 1
                }
            }
    }

    /// This Mac's notch, or a MacBook-sized one when the prompter's screen has none.
    static var notchSize: CGSize {
        if let r = CameraAnchor.notchRect(OverlayController.shared.targetScreen()), r.width > 0 { return r.size }
        return CGSize(width: 185, height: 32)
    }
}

/// Steady-scroll speed: a detented slider, a trackpad tick at every detent.
private struct SpeedDial: View {
    @Binding var wpm: Double

    var body: some View {
        HStack(spacing: 10) {
            Slider(value: Binding(get: { wpm }, set: { v in
                let snapped = min(220, max(80, (v / 10).rounded() * 10))
                if snapped != wpm {
                    wpm = snapped
                    HaloHaptics.levelChange()
                }
            }), in: 80...220, step: 10)
            .labelsHidden()
            .tint(HaloColor.ink)
            .frame(width: FormMetrics.sliderWidth)
            Text("\(Int(wpm)) wpm")
                .font(HaloFont.duration).foregroundStyle(HaloColor.ink2)
                .contentTransition(.numericText(value: wpm))
                .animation(HaloMotion.ui, value: wpm)
                .frame(width: FormMetrics.valueWidth, alignment: .leading)
        }
    }
}

// MARK: - More page

private struct MorePage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var slides = SlideSync.shared
    @StateObject private var mic = MicTester()
    @State private var screens: [ScreenOption] = ScreenOption.all()
    @State private var sounds = HaloSound.enabled
    @State private var recording: HotkeyAction?
    @State private var revision = 0
    /// Reports the page's natural height so the window can fit it.
    var contentHeight: (CGFloat) -> Void = { _ in }
    private var s: Binding<HaloSettings> { $model.settings }

    var body: some View {
        ScrollView {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 16) {
                // Listening.
                GridRow(alignment: .firstTextBaseline) {
                    FormLabel("Microphone")
                    HStack(alignment: .firstTextBaseline, spacing: 18) {
                        Text(mic.name).font(HaloFont.body).foregroundStyle(HaloColor.ink).lineLimit(1)
                        if mic.denied {
                            SystemSettingsLink(pane: "Privacy_Microphone", label: "Allow in System Settings")
                        } else {
                            Button(mic.running ? "Stop" : "Test") { mic.running ? mic.stop() : mic.start() }
                                .buttonStyle(TextActionStyle())
                        }
                    }
                }
                if mic.running {
                    GridRow {
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        InputLevel(level: mic.level)
                    }
                    .transition(.haloRise)
                }
                GridRow(alignment: .firstTextBaseline) {
                    FormLabel("Language")
                    HStack(alignment: .firstTextBaseline, spacing: 18) {
                        Picker("Language", selection: Binding(get: { model.settings.localeIdentifier ?? "" },
                                                              set: { model.settings.localeIdentifier = $0.isEmpty ? nil : $0 })) {
                            Text("Same as macOS").tag("")
                            Divider()
                            ForEach(LanguageOption.all) { o in Text(o.name).tag(o.id) }
                        }
                        .labelsHidden().pickerStyle(.menu).fixedSize()
                        if speechDenied {
                            SystemSettingsLink(pane: "Privacy_SpeechRecognition", label: "Allow speech recognition")
                        }
                    }
                }

                GroupGap()
                // The prompter.
                GridRow(alignment: .firstTextBaseline) {
                    FormLabel("Lines")
                    HStack(spacing: 8) {
                        Text("\(model.settings.visibleLines)").font(HaloFont.duration).foregroundStyle(HaloColor.ink)
                            .frame(minWidth: 12, alignment: .trailing)
                        Stepper("Lines", value: s.visibleLines, in: 1...8).labelsHidden().controlSize(.small)
                    }
                }
                GridRow {
                    FormLabel("Background")
                    ValueSlider(value: s.backgroundOpacity, range: 0.4...1, step: 0.05) { "\(Int(($0 * 100).rounded()))%" }
                }
                GridRow(alignment: .firstTextBaseline) {
                    FormLabel("Display")
                    Picker("Display", selection: Binding(get: { model.settings.displayID.map(Int64.init) ?? -1 },
                                                         set: { model.settings.displayID = $0 < 0 ? nil : UInt32($0) })) {
                        Text("Automatic").tag(Int64(-1))
                        Divider()
                        ForEach(screens) { o in Text(o.label).tag(Int64(o.id)) }
                    }
                    .labelsHidden().pickerStyle(.menu).fixedSize()
                }
                GridRow(alignment: .firstTextBaseline) {
                    FormLabel("Position")
                    HStack(alignment: .firstTextBaseline, spacing: 18) {
                        Text(placementSummary).font(HaloFont.body).foregroundStyle(HaloColor.ink)
                        Button("Move…") { OverlayController.shared.beginCalibration() }
                            .buttonStyle(TextActionStyle())
                            .help("Drag the prompter under an external webcam. Halo remembers the spot for each display.")
                        if hasCustomPlacement {
                            Button("Reset") {
                                model.settings.placements[OverlayController.shared.targetScreen().uuidString] = nil
                            }
                            .buttonStyle(TextActionStyle())
                        }
                    }
                }

                GroupGap()
                GridRow(alignment: .firstTextBaseline) {
                    FormLabel("Show")
                    Checkbox("Elapsed time", isOn: s.showTimer)
                }
                checkboxRow("Speaking pace", isOn: s.showPace)
                checkboxRow("Rehearsal report after each run", isOn: s.showRehearsalReport)
                checkboxRow("Opening animation", isOn: s.playOpeningAnimation)
                GridRow(alignment: .firstTextBaseline) {
                    FormLabel("Sound")
                    Checkbox("Play sounds", isOn: Binding(get: { sounds }, set: { sounds = $0; HaloSound.enabled = $0 }))
                }

                GroupGap()
                GridRow(alignment: .firstTextBaseline) {
                    FormLabel("Slides")
                    VStack(alignment: .leading, spacing: 4) {
                        Checkbox("Follow Keynote and PowerPoint", isOn: Binding(get: { slides.isFollowing }, set: { on in
                            if on != slides.isFollowing { slides.toggle() }
                        }))
                        if slides.isFollowing {
                            Text(slides.status).font(HaloFont.secondary).foregroundStyle(HaloColor.ink2)
                                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 340, alignment: .leading)
                                .padding(.leading, 22)
                        }
                    }
                }
                GridRow(alignment: .firstTextBaseline) {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("Import notes from").font(HaloFont.body).foregroundStyle(HaloColor.ink2)
                        Button("Keynote") { Task { await SlideSync.shared.importOpenDeck(from: .keynote) } }
                            .buttonStyle(TextActionStyle(strong: true))
                        Text("or").font(HaloFont.body).foregroundStyle(HaloColor.ink2)
                        Button("PowerPoint") { Task { await SlideSync.shared.importOpenDeck(from: .powerpoint) } }
                            .buttonStyle(TextActionStyle(strong: true))
                    }
                    .help("Turns the presenter notes of the open deck into a new script, one paragraph per slide")
                }

                GroupGap()
                ForEach(Array(HotkeyAction.allCases.enumerated()), id: \.element) { i, a in
                    GridRow(alignment: .firstTextBaseline) {
                        if i == 0 { FormLabel("Shortcuts") } else { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(ShortcutRecorder.label(a)).font(HaloFont.body).foregroundStyle(HaloColor.ink)
                                .frame(width: 140, alignment: .leading)
                            ShortcutRecorder(action: a, recording: $recording) { revision += 1 }
                            if GlobalHotkeys.shared.conflicts.contains(a) {
                                Text("Taken by another app").font(HaloFont.secondary).foregroundStyle(HaloColor.ink2)
                            }
                        }
                        .id(revision) // re-read the bindings after a change or a reset
                        .padding(.top, i == 0 ? 0 : -8)
                    }
                }
                GridRow(alignment: .firstTextBaseline) {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Button("Restore default shortcuts") { HotkeyStore.resetToDefaults(); revision += 1 }
                        .buttonStyle(TextActionStyle())
                        .padding(.top, 2)
                }
            }
            .padding(.top, 56).padding(.bottom, 32)
            .padding(.trailing, FormMetrics.labelWidth * 0.35)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight($0) }
            .animation(HaloMotion.ui, value: mic.running)
            .animation(HaloMotion.ui, value: slides.isFollowing)
        }
        .scrollIndicators(.automatic)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: SettingsView.width)
        .frame(maxHeight: .infinity)
        .onDisappear { mic.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = ScreenOption.all()
        }
    }

    private func checkboxRow(_ label: String, isOn: Binding<Bool>) -> GridRow<some View> {
        GridRow(alignment: .firstTextBaseline) {
            Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
            Checkbox(label, isOn: isOn).padding(.top, -6)
        }
    }

    private var speechDenied: Bool {
        let s = SFSpeechRecognizer.authorizationStatus()
        return s == .denied || s == .restricted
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

/// The microphone's level while testing: a thin bar in ink, nothing more.
private struct InputLevel: View {
    var level: Float
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(HaloColor.hairline)
            Capsule().fill(HaloColor.ink)
                .frame(width: FormMetrics.sliderWidth * CGFloat(max(0.02, min(1, level))))
                .animation(HaloMotion.respecting(HaloMotion.ballistics), value: level)
        }
        .frame(width: FormMetrics.sliderWidth, height: 4)
        .accessibilityLabel("Input level")
        .accessibilityValue("\(Int(level * 100)) percent")
    }
}

private struct SystemSettingsLink: View {
    var pane: String
    var label: String
    var body: some View {
        Button(label) {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                NSWorkspace.shared.open(url)
            }
        }
        .buttonStyle(TextActionStyle(strong: true))
    }
}

// MARK: - Form parts

enum FormMetrics {
    /// The label column (right-aligned). Wide enough for "Steady waits" and "Shortcuts".
    static let labelWidth: CGFloat = 120
    static let sliderWidth: CGFloat = 240
    static let valueWidth: CGFloat = 64
}

/// A right-aligned label in the left column, ending in a colon like every classic Mac preference pane.
private struct FormLabel: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text + ":")
            .font(LightType.body)
            .foregroundStyle(LightColor.ink2)
            .frame(width: FormMetrics.labelWidth, alignment: .trailing)
            .gridColumnAlignment(.trailing)
    }
}

/// Between groups of rows: air and one `rim` hairline across the form (DESIGN-v4: the rim separates layers
/// instead of boxes). Spans the grid without widening it.
private struct GroupGap: View {
    var body: some View {
        Rectangle()
            .fill(LightColor.rim)
            .frame(height: 1)
            .padding(.vertical, 8)
            .padding(.leading, FormMetrics.labelWidth * 0.35)
            .gridCellUnsizedAxes(.horizontal)
            .accessibilityHidden(true)
    }
}

/// The native checkbox, its box filled with ink instead of the system accent.
private struct Checkbox: View {
    var label: String
    @Binding var isOn: Bool
    init(_ label: String, isOn: Binding<Bool>) { self.label = label; _isOn = isOn }
    var body: some View {
        Toggle(isOn: $isOn) {
            Text(label).font(LightType.body).foregroundStyle(LightColor.ink)
        }
        .toggleStyle(.checkbox)
        .tint(HaloColor.ink)
    }
}

/// A native slider in ink, its value as quiet tabular text after it. Snaps in the binding so AppKit doesn't
/// draw tick marks (only the speed dial has detents).
private struct ValueSlider<V: BinaryFloatingPoint>: View where V.Stride: BinaryFloatingPoint {
    @Binding var value: V
    var range: ClosedRange<V>
    var step: V
    var format: (V) -> String

    var body: some View {
        HStack(spacing: 10) {
            Slider(value: Binding(get: { value }, set: { v in
                let snapped = ((v - range.lowerBound) / step).rounded() * step + range.lowerBound
                let clamped = min(range.upperBound, max(range.lowerBound, snapped))
                if clamped != value { value = clamped }
            }), in: range)
            .labelsHidden()
            .tint(HaloColor.ink)
            .frame(width: FormMetrics.sliderWidth)
            Text(format(value)).font(HaloFont.duration).foregroundStyle(LightColor.ink2)
                .frame(width: FormMetrics.valueWidth, alignment: .leading)
        }
    }
}

/// "Standard   Rounded   Serif   Legible": words, the chosen one in ink, the rest in ink3. Not a pill bar.
private struct TextChoice<Value: Hashable>: View {
    @Binding var selection: Value
    var options: [(Value, String)]
    var font: (Value) -> Font = { _ in HaloFont.body }

    init(selection: Binding<Value>, options: [(Value, String)], font: @escaping (Value) -> Font = { _ in HaloFont.body }) {
        _selection = selection
        self.options = options
        self.font = font
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            ForEach(options, id: \.0) { value, label in
                let on = value == selection
                Button { withAnimation(HaloMotion.ui) { selection = value } } label: {
                    Text(label)
                        .font(font(value))
                        .foregroundStyle(on ? LightColor.ink : LightColor.ink3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// A plain text button: ink2 (or ink when `strong`), ink on hover. No fill, no capsule, no padding, so it
/// lines up with the text around it.
struct TextActionStyle: ButtonStyle {
    var strong = false

    func makeBody(configuration: Configuration) -> some View { StyledBody(configuration: configuration, strong: strong) }

    private struct StyledBody: View {
        let configuration: ButtonStyleConfiguration
        let strong: Bool
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(strong ? HaloFont.bodyStrong : HaloFont.body)
                .foregroundStyle(strong || hover ? HaloColor.ink : HaloColor.ink2)
                .opacity(configuration.isPressed ? 0.5 : (enabled ? 1 : 0.5))
                .contentShape(Rectangle().inset(by: -4))
                .onHover { h in withAnimation(HaloMotion.hover) { hover = h } }
        }
    }
}

// MARK: - Microphone test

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

// MARK: - Shortcuts

/// A global shortcut shown as plain text ("⌥ Space"), like a menu. Click to record a new one.
struct ShortcutRecorder: View {
    var action: HotkeyAction
    @Binding var recording: HotkeyAction?
    var changed: () -> Void
    @State private var monitor: Any?
    @State private var hover = false
    /// Why the last keys pressed weren't accepted.
    @State private var problem: String?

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
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            button
            if let problem, isRecording {
                Text(problem).font(HaloFont.secondary).foregroundStyle(HaloColor.ink2)
            }
        }
    }

    private var button: some View {
        Button {
            isRecording ? stop() : start()
        } label: {
            Group {
                if isRecording {
                    Text("Type a shortcut").foregroundStyle(HaloColor.ink2)
                } else if let combo = HotkeyStore.binding(for: action) {
                    Text(Self.text(combo)).foregroundStyle(HaloColor.ink)
                } else {
                    Text("None").foregroundStyle(HaloColor.ink3)
                }
            }
            .font(HaloFont.body)
            .padding(.horizontal, 6)
            .frame(minWidth: 96, minHeight: 22, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isRecording ? HaloColor.selected : (hover ? HaloColor.hover : .clear))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, -6)
        .onHover { hover = $0 }
        .onChange(of: recording) { _, r in if r != action { removeMonitor() } }
        .onDisappear { removeMonitor() }
        .help("Click, then press the new keys. Delete turns it off; Esc cancels.")
        .accessibilityLabel("\(Self.label(action)) shortcut")
    }

    private func start() {
        recording = action
        problem = nil
        removeMonitor()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let code = Int(e.keyCode)
            if code == kVK_Escape { stop(); return nil }
            if code == kVK_Delete || code == kVK_ForwardDelete { HotkeyStore.set(nil, for: action); stop(); changed(); return nil }
            let combo = KeyCombo(keyCode: UInt32(code), modifiers: ShortcutText.carbonModifiers(e.modifierFlags))
            // Global shortcuts need ⌘ or ⌃ (F-keys excepted) or they'd swallow ordinary typing.
            guard combo.isAllowedGlobally else { problem = "Include ⌘ or ⌃"; NSSound.beep(); return nil }
            if let other = HotkeyStore.action(boundTo: combo, except: action) {
                problem = "Already used for \(Self.label(other).lowercased())"; NSSound.beep(); return nil
            }
            HotkeyStore.set(combo, for: action)
            stop(); changed()
            return nil
        }
    }

    private func stop() {
        removeMonitor()
        problem = nil
        if recording == action { recording = nil }
    }

    private func removeMonitor() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }
}

// MARK: - Options

struct ScreenOption: Identifiable {
    let id: UInt32
    let label: String

    @MainActor static func all() -> [ScreenOption] {
        NSScreen.screens.compactMap { sc in
            guard let id = sc.displayID else { return nil }
            let size = "\(Int(sc.frame.width)) × \(Int(sc.frame.height))"
            return ScreenOption(id: id, label: "\(sc.localizedName), \(size)")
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

// MARK: - Shared with the rehearsal report

extension View {
    /// Row padding kept for the rehearsal report's settings rows.
    func settingsRowPadding() -> some View {
        padding(.horizontal, HaloSpace.l).padding(.vertical, 6).frame(minHeight: 44)
    }
}
