import SwiftUI
import HaloCore

/// Everything the prompter surface shows. A plain value so the same surface renders the live session, the
/// settings preview and the calibration sample.
struct PrompterContent {
    var mode: PromptMode = .script
    var body: String = ""
    var words: [ScriptWord] = []
    var position: Int = 0
    var points: [PointState] = []
    var paused = false
    var speaking = false
    var level: Float = 0
    var elapsed: TimeInterval = 0
    /// Rolling words-per-minute, nil when unknown.
    var wpm: Double?
    var followMode: FollowMode = .voice
    /// A real live session (not a preview): the script surface reads voice activity and tracker hints.
    var live = false

    var progress: Double {
        switch mode {
        case .script: return words.isEmpty ? 0 : Double(min(position, words.count)) / Double(words.count)
        case .points:
            guard !points.isEmpty else { return 0 }
            return Double(points.filter { $0.status == .covered }.count) / Double(points.count)
        }
    }

    static let sampleBody = """
    Good morning, everyone. Thanks for making the time today.

    [smile — slide 1]

    Over the next ten minutes I'll show you what we built this quarter, what we learned along the way, and the one decision we need from you before Friday.
    """

    static func sample(position: Int = 9) -> PrompterContent {
        let words = TextNormalizer.tokenize(sampleBody)
        return PrompterContent(mode: .script, body: sampleBody, words: words, position: min(position, words.count),
                               speaking: true, level: 0.4, elapsed: 74, wpm: 142)
    }
}

/// Callbacks from the surface. All optional so previews can be inert.
struct PrompterActions {
    var togglePause: (() -> Void)?
    var back: (() -> Void)?
    var forward: (() -> Void)?
    var restart: (() -> Void)?
    var stop: (() -> Void)?
    var jump: ((Int) -> Void)?
    var markPoint: ((Int) -> Void)?
    var focusPoint: ((Int) -> Void)?
    static let none = PrompterActions()
}

// MARK: - Live overlay

/// Where the prompter is in its go-live / end choreography (driven by `OverlayController`).
struct PrompterStage: Equatable {
    /// Script text is on screen (false while the shape grows and counts in).
    var textShown = true
    /// Count-in running.
    var countingIn = false
    /// Extra depth pushed into the lower edge by a count-in tick.
    var pulse: CGFloat = 0
    /// Morph progress driven frame by frame on the notch spring (0 tucked, 1 out). nil: follow `expanded`
    /// with a SwiftUI spring (previews and onboarding).
    var grow: CGFloat?
    /// End summary chin progress (0...1).
    var chin: CGFloat = 0
    /// End summary in a short chin under the notch (shown while collapsed).
    var summary: String?
    /// Silence: the shape breathes.
    var breathing = false
}

/// The prompter that hangs under the camera.
struct PrompterView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var overlay = OverlayState.shared
    @ObservedObject private var stats = RehearsalRecorder.shared
    @State private var breathing = false

    var body: some View {
        PrompterSurface(content: content, metrics: overlay.metrics, expanded: overlay.expanded,
                        dimmed: overlay.calibrating, actions: actions, stage: stage)
            .overlay(alignment: .top) {
                if overlay.calibrating {
                    CalibrationOverlay(metrics: overlay.metrics, screenName: overlay.screenName)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: overlay.calibrating)
            // Breathe only after a real pause, not the gaps between words.
            .task(id: quiet) {
                guard quiet else { breathing = false; return }
                try? await Task.sleep(for: .seconds(NotchMotion.breathAfter))
                if !Task.isCancelled { breathing = true }
            }
    }

    private var quiet: Bool {
        model.isLive && !model.isPaused && !model.isSpeaking
            && (AppModel.simulatedDemo || model.settings.followMode == .voice)
            && overlay.textShown && !overlay.calibrating
    }

    private var stage: PrompterStage {
        PrompterStage(textShown: overlay.textShown, countingIn: overlay.countingIn, pulse: overlay.pulse,
                      grow: overlay.grow, chin: overlay.chin, summary: overlay.summary, breathing: breathing && quiet)
    }

    private var content: PrompterContent {
        if let g = overlay.greeting, !model.isLive {
            return PrompterContent(mode: .script, body: g, words: TextNormalizer.tokenize(g), position: 0)
        }
        guard model.isLive, let doc = model.liveDocument else {
            // Retracting after a session: keep showing what was on screen, not the sample.
            if !overlay.calibrating, let last = Self.lastLive { return last }
            return .sample()
        }
        let c = PrompterContent(mode: doc.mode, body: doc.body, words: model.words, position: model.position,
                                points: model.pointStates, paused: model.isPaused, speaking: model.isSpeaking,
                                level: model.inputLevel, elapsed: model.elapsed,
                                wpm: model.settings.showPace ? stats.liveWPM : nil,
                                // The simulated speaker is voice follow, whatever the saved setting says.
                                followMode: AppModel.simulatedDemo ? .voice : model.settings.followMode,
                                live: true)
        Self.lastLive = c
        return c
    }

    /// The last live frame's content (a cache, not view state: it never triggers a render).
    @MainActor private static var lastLive: PrompterContent?

    private var actions: PrompterActions {
        PrompterActions(
            togglePause: { model.togglePause() },
            back: { model.stepSentence(-1) },
            forward: { model.stepSentence(1) },
            restart: { model.restart() },
            stop: { model.stop() },
            jump: { model.jump(toWord: $0) },
            markPoint: { model.markPoint($0) },
            focusPoint: { model.focusPoint($0) })
    }
}

// MARK: - Surface

/// One black shape. It grows out of the notch on the notch spring; its content follows 80 ms later, rising.
struct PrompterSurface: View {
    var content: PrompterContent
    var metrics: PrompterMetrics
    var expanded: Bool
    var dimmed = false
    var actions: PrompterActions = .none
    var stage = PrompterStage()
    @State private var hovering = false
    @State private var inhale = false

    private var s: HaloSettings { metrics.settings }

    var body: some View {
        let full = CGSize(width: metrics.shapeWidth, height: metrics.shapeHeight + stage.pulse)
        let collapsed = metrics.collapsedSize
        let hasNotch = metrics.notch.width > 0
        let tucked = (shoulder: hasNotch ? metrics.shoulder * 0.4 : 0, radius: min(collapsed.height * 0.4, 10))
        let summarySize = metrics.summarySize(textWidth: Self.width(of: stage.summary))
        let driven = stage.grow != nil
        let g = stage.grow ?? (expanded ? 1 : 0)
        let c = stage.chin
        // The chin only opens once the prompter has gone back in.
        let chinOpen = c > 0.001 && g < 0.02
        let size = chinOpen ? Self.lerp(collapsed, summarySize, c) : Self.lerp(collapsed, full, g)
        let t = min(1, max(0, chinOpen ? c : g))
        let shoulder = tucked.shoulder + (metrics.shoulder - tucked.shoulder) * t
        let radius = tucked.radius + ((chinOpen ? min(summarySize.height * 0.42, 20) : metrics.bottomRadius) - tucked.radius) * t
        let topPad: CGFloat = metrics.floating ? PrompterMetrics.shadowPad * 0.6 : 0
        // Content lags the container: it starts once the shape is ~10% out (≈80 ms), rising as it fades in,
        // and leaves early on the way back.
        let contentAlpha = driven ? (expanded ? Self.smooth((g - 0.1) / 0.6) : Self.smooth((g - 0.55) / 0.35))
                                  : (expanded ? 1 : 0)

        let notch = MorphingNotch(size: size, shoulder: shoulder, bottomRadius: radius,
                                  topRadius: metrics.floating ? radius : 0, scale: inhale ? 1 + NotchMotion.breathScale : 1)
        let area = CGSize(width: metrics.panelSize.width, height: metrics.panelSize.height - topPad)

        ZStack(alignment: .top) {
            notch
                .fill(Color.black.opacity(expanded ? s.backgroundOpacity : 1))
                // Shadow only once it's out: tucked in, it should read as the hardware itself.
                .shadow(color: .black.opacity(0.3 * min(1, max(0, g))), radius: 12, y: 5)
                .animation(driven ? nil : NotchMotion.notch, value: expanded)
                .frame(width: metrics.panelSize.width, height: metrics.panelSize.height - topPad, alignment: .top)
                .onChange(of: stage.breathing && expanded, initial: true) { _, on in
                    // Silence: the shape breathes (1.5%, 3 s) instead of showing a warning. Off with Reduce Motion.
                    if on && !NotchMotion.reduceMotion {
                        withAnimation(.easeInOut(duration: NotchMotion.breathPeriod / 2).repeatForever(autoreverses: true)) {
                            inhale = true
                        }
                    } else if inhale {
                        withAnimation(.easeOut(duration: 0.6)) { inhale = false }
                    }
                }

            inner
                .frame(width: metrics.shapeWidth, height: metrics.shapeHeight)
                .opacity(contentAlpha)
                .offset(y: NotchMotion.rise * (1 - contentAlpha))
                .animation(driven ? nil : (expanded ? .easeOut(duration: 0.3).delay(NotchMotion.contentLag) : .easeIn(duration: 0.1)),
                           value: expanded)
                .frame(width: area.width, height: area.height, alignment: .top)
                // Content never draws outside the glass, whatever the morph is doing.
                .mask(notch.fill(.black).animation(driven ? nil : NotchMotion.notch, value: expanded))

            SummaryChin(text: stage.summary ?? "", progress: chinOpen ? Self.smooth((c - 0.45) / 0.45) : 0)
                .frame(width: summarySize.width, height: summarySize.height)
        }
        .padding(.top, topPad)
        .frame(width: metrics.panelSize.width, height: metrics.panelSize.height, alignment: .top)
        .onHover { h in withAnimation(NotchMotion.ui) { hovering = h } }
        .environment(\.colorScheme, .dark)
    }

    static func lerp(_ a: CGSize, _ b: CGSize, _ t: CGFloat) -> CGSize {
        CGSize(width: max(0, a.width + (b.width - a.width) * t), height: max(0, a.height + (b.height - a.height) * t))
    }

    static func smooth(_ x: CGFloat) -> CGFloat {
        let t = min(1, max(0, x))
        return t * t * (3 - 2 * t)
    }

    static func width(of text: String?) -> CGFloat {
        guard let text else { return 0 }
        return ceil((text as NSString).size(withAttributes: [.font: NotchType.summaryNS]).width)
    }

    private var textOn: Bool { stage.textShown }

    private var inner: some View {
        VStack(spacing: 0) {
            EarsBar(content: content, metrics: metrics, hovering: hovering && !dimmed && textOn,
                    live: textOn && content.live, actions: actions)
                .frame(height: metrics.topBand)
                .padding(.horizontal, 12)
                .opacity(textOn ? 1 : 0)
                .animation(textOn ? .easeOut(duration: 0.3).delay(NotchMotion.contentLag) : nil, value: textOn)
            Spacer(minLength: 0).frame(height: 2)
            ZStack {
                Group {
                    if content.mode == .points {
                        PointsSurface(points: content.points, settings: s, lineAdvance: metrics.lineAdvance, actions: actions)
                            .scaleEffect(x: s.mirror ? -1 : 1, y: 1)
                            .mask(fadeMask)
                            .opacity(textOn ? 1 : 0)
                            .offset(y: textOn ? 0 : NotchMotion.rise)
                    } else {
                        ScriptSurface(config: ScriptSurfaceConfig(body: content.body, words: content.words,
                                                                   style: s.fontStyle, fontSize: s.fontSize,
                                                                   lineAdvance: metrics.lineAdvance,
                                                                   visibleLines: s.visibleLines, mirrored: s.mirror),
                                      position: content.position, onJump: actions.jump,
                                      textAlpha: dimmed ? 0.08 : (content.paused ? 0.35 : 1),
                                      live: content.live,
                                      following: content.live && !content.paused && !dimmed && content.followMode != .manual,
                                      revealed: textOn)
                    }
                }
                .animation(.easeInOut(duration: 0.25), value: content.paused)
                .animation(.easeOut(duration: 0.34).delay(NotchMotion.contentLag), value: textOn)

                if content.paused && !dimmed {
                    ResumeGlyph(action: actions.togglePause)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
            .frame(height: metrics.textHeight)
            .padding(.horizontal, metrics.horizontalInset)
            .clipped()
            Spacer(minLength: 0)
        }
    }

    /// Points mode: covered points dissolve upward into the notch; the last row softens at the bottom edge.
    private var fadeMask: some View {
        let h = max(1, metrics.textHeight)
        let top = min(0.45, metrics.lineAdvance * 0.62 / h)
        let bottom = min(0.25, metrics.lineAdvance * 0.3 / h)
        return LinearGradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: .black.opacity(0.55), location: top * 0.55),
            .init(color: .black, location: top),
            .init(color: .black, location: 1 - bottom),
            .init(color: .black.opacity(0.4), location: 1),
        ], startPoint: .top, endPoint: .bottom)
    }
}

/// The end summary: "3:42 · 138 wpm" in the chin under the camera. Rises in after the chin opens.
struct SummaryChin: View {
    var text: String
    /// 0 hidden ... 1 in place.
    var progress: CGFloat

    var body: some View {
        Text(text)
            .font(NotchType.summary)
            .foregroundStyle(Color.white.opacity(0.92))
            .lineLimit(1)
            .fixedSize()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 8)
            .opacity(progress)
            .offset(y: NotchMotion.rise * (1 - progress))
            .accessibilityHidden(progress < 0.5)
    }
}

// MARK: - Shoulders (status left/right of the notch; controls on hover)
//
// v3: the left shoulder holds the tally (a 6 pt red dot, the only colour on screen, hollow while paused); the
// right shoulder holds the elapsed time in white 45%, tabular. Voice follow is the default and gets no label;
// manual / steady / points progress get a small one. No wpm, no pace warnings.

struct EarsBar: View {
    var content: PrompterContent
    var metrics: PrompterMetrics
    var hovering: Bool
    var live = true
    var actions: PrompterActions

    var body: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .leading) {
                if hovering {
                    HStack(spacing: 0) {
                        EarButton(symbol: "backward.fill", help: "Back a sentence", action: actions.back)
                        EarButton(symbol: content.paused ? "play.fill" : "pause.fill",
                                  help: content.paused ? "Resume" : "Pause", prominent: true, action: actions.togglePause)
                        EarButton(symbol: "forward.fill", help: "Next sentence", action: actions.forward)
                    }
                    .transition(.opacity.combined(with: .offset(y: -4)))
                } else {
                    StatusPill(content: content, live: live).transition(.opacity.combined(with: .offset(y: 4)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Color.clear.frame(width: metrics.notch.width > 0 ? metrics.notch.width + 8 : 12)

            ZStack(alignment: .trailing) {
                if hovering {
                    HStack(spacing: 0) {
                        EarButton(symbol: "arrow.counterclockwise", help: "Start over", action: actions.restart)
                        EarButton(symbol: "xmark", help: "Stop", action: actions.stop)
                    }
                    .transition(.opacity.combined(with: .offset(y: -4)))
                } else if metrics.settings.showTimer {
                    Text(NotchType.clock(content.elapsed))
                        .font(NotchType.time)
                        .foregroundStyle(NotchInk.ink2)
                        .transition(.opacity.combined(with: .offset(y: 4)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(NotchType.status)
        .foregroundStyle(NotchInk.ink2)
        .padding(.top, metrics.notch.height > 0 ? 0 : 4)
    }
}

/// A hover control: a bare SF Symbol; a faint round fill only under the pointer.
struct EarButton: View {
    var symbol: String
    var help: String
    var prominent = false
    var action: (() -> Void)?
    @State private var over = false

    var body: some View {
        Button { action?() } label: {
            Image(systemName: symbol)
                .font(.system(size: prominent ? 11.5 : 10, weight: .semibold))
                .foregroundStyle(Color.white.opacity(over ? 1 : (prominent ? 0.9 : 0.62)))
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.white.opacity(over ? 0.12 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { over = $0 }
        .animation(.easeOut(duration: 0.12), value: over)
    }
}

/// Left shoulder: the tally, plus a word only when it says something voice-follow doesn't.
struct StatusPill: View {
    var content: PrompterContent
    var live = true

    private var text: String? {
        if content.paused { return "Paused" }
        if content.mode == .points, !content.points.isEmpty {
            let done = content.points.filter { $0.status == .covered }.count
            return "\(done) of \(content.points.count)"
        }
        switch content.followMode {
        case .voice: return nil
        case .autoScroll: return "Steady"
        case .manual: return "Manual"
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            // Previews (Settings, Home) aren't live, so they carry no tally at all.
            if live { Tally(lit: !content.paused) }
            if let text {
                // Narrow prompters drop the word before they'd truncate it.
                ViewThatFits(in: .horizontal) {
                    Text(text).monospacedDigit()
                    Color.clear.frame(width: 0, height: 0)
                }
                .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(content.paused ? "Paused" : (text.map { "Live. \($0)" } ?? "Live"))
    }
}

/// The tally light: 6 pt #FF3B2F while live, a dim hollow ring while paused.
struct Tally: View {
    var lit: Bool
    var body: some View {
        ZStack {
            Circle().fill(NotchInk.tally).opacity(lit ? 1 : 0)
                .shadow(color: NotchInk.tally.opacity(lit ? 0.55 : 0), radius: 3)
            Circle().strokeBorder(Color.white.opacity(lit ? 0 : 0.4), lineWidth: 1)
        }
        .frame(width: 6, height: 6)
        .animation(NotchMotion.ui, value: lit)
    }
}

/// While paused the text dims and the tally goes hollow; nothing is drawn over the words. A click anywhere on
/// the text resumes.
struct ResumeGlyph: View {
    var action: (() -> Void)?
    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { action?() }
            .help("Click to resume")
            .accessibilityElement()
            .accessibilityLabel("Resume")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action?() }
    }
}

// MARK: - Points mode

/// Points mode: the current point is large and white; just-covered points tick and float away; skipped points
/// stay as quiet reminders; the next couple are previewed small at the "ahead" luminance.
struct PointsSurface: View {
    var points: [PointState]
    var settings: HaloSettings
    var lineAdvance: CGFloat
    var actions: PrompterActions
    @State private var justCovered: [PointState] = []
    @State private var seenCovered: Set<Int> = []
    /// Rows share geometry ids across roles (upcoming → current → just covered), so a point *moves* between
    /// slots instead of one row vanishing while another appears.
    @Namespace private var rows
    /// Critically damped (no bounce): moves settle without wobble and retarget smoothly if points change mid-move.
    private let move = Animation.spring(duration: 0.55, bounce: 0)

    var body: some View {
        let current = points.first { $0.status == .current }
        let skipped = points.filter { $0.status == .skipped }
        let upcoming = points.filter { $0.status == .upcoming }
        let small = max(12, settings.fontSize * 0.62)

        VStack(alignment: .leading, spacing: lineAdvance * 0.18) {
            ForEach(justCovered) { p in
                HStack(spacing: 8) {
                    Image(systemName: "checkmark").foregroundStyle(Color.white.opacity(0.62))
                        .symbolEffect(.bounce, value: p.id)
                    Text(p.text).foregroundStyle(NotchInk.wordRead).lineLimit(1)
                }
                .font(settings.fontStyle.swiftUIFont(size: small, weight: .medium))
                .matchedGeometryEffect(id: p.id, in: rows, properties: .position, anchor: .leading)
                .transition(.asymmetric(insertion: .opacity, removal: .move(edge: .top).combined(with: .opacity)))
            }
            if !skipped.isEmpty {
                HStack(spacing: 6) {
                    ForEach(skipped.prefix(3)) { p in
                        Button { actions.focusPoint?(p.id) } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "minus").font(.system(size: small * 0.62, weight: .bold))
                                Text(p.text).lineLimit(1)
                            }
                            .font(settings.fontStyle.swiftUIFont(size: small * 0.82, weight: .semibold))
                            .foregroundStyle(NotchInk.ink2)
                        }
                        .buttonStyle(.plain)
                        .help("Skipped. Click to go back to it.")
                    }
                }
                .transition(.opacity)
            }
            if let current {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle().fill(Color.white).frame(width: 6, height: 6)
                        .shadow(color: .white.opacity(0.6), radius: 4)
                        .alignmentGuide(.firstTextBaseline) { d in d[.bottom] + settings.fontSize * 0.08 }
                    Text(current.text)
                        .font(settings.fontStyle.swiftUIFont(size: settings.fontSize))
                        .foregroundStyle(.white)
                        .shadow(color: .white.opacity(0.35), radius: 6)
                        .lineLimit(max(1, settings.visibleLines - 1))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .id(current.id)
                .matchedGeometryEffect(id: current.id, in: rows, properties: .position, anchor: .leading)
                .contentShape(Rectangle())
                .onTapGesture { actions.markPoint?(current.id) }
                .help("Click to check off")
                .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.92, anchor: .leading))
                                            .animation(move.delay(0.1)),
                                        // Leave fast: the checked-off copy of this row is already sliding up.
                                        removal: .opacity.animation(.easeOut(duration: 0.08))))
            } else if !points.isEmpty {
                Label("Every point covered", systemImage: "checkmark")
                    .font(settings.fontStyle.swiftUIFont(size: settings.fontSize * 0.8))
                    .foregroundStyle(.white)
                    .transition(.scale.combined(with: .opacity))
            }
            ForEach(upcoming.prefix(max(1, settings.visibleLines - 1))) { p in
                HStack(spacing: 10) {
                    Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1).frame(width: 6, height: 6)
                    Text(p.text).lineLimit(1)
                }
                .font(settings.fontStyle.swiftUIFont(size: small, weight: .medium))
                .foregroundStyle(NotchInk.wordAhead)
                .contentShape(Rectangle())
                .onTapGesture { actions.focusPoint?(p.id) }
                .matchedGeometryEffect(id: p.id, in: rows, properties: .position, anchor: .leading)
                .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                        removal: .opacity.animation(.easeOut(duration: 0.1))))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, lineAdvance * 0.2)
        .animation(move, value: points)
        .animation(move, value: justCovered.map(\.id))
        .onAppear { seenCovered = Set(points.filter { $0.status == .covered }.map(\.id)) }
        .onChange(of: points) { _, new in
            let covered = new.filter { $0.status == .covered }
            let fresh = covered.filter { !seenCovered.contains($0.id) }
            seenCovered = Set(covered.map(\.id))
            guard !fresh.isEmpty else { return }
            justCovered.append(contentsOf: fresh)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                justCovered.removeAll { p in fresh.contains { $0.id == p.id } }
            }
        }
    }
}

// MARK: - Calibration

/// Drag-to-place: a crosshair marks where the camera should be; drag anywhere to move.
struct CalibrationOverlay: View {
    var metrics: PrompterMetrics
    var screenName: String
    @State private var pulse = false

    var body: some View {
        let topPad: CGFloat = metrics.floating ? PrompterMetrics.shadowPad * 0.6 : 0
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.5), lineWidth: 1.5)
                    .frame(width: 30, height: 30).scaleEffect(pulse ? 1.25 : 0.85).opacity(pulse ? 0 : 1)
                Image(systemName: "scope").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(height: 30)
            .padding(.top, metrics.notch.height > 0 ? metrics.notch.height + 2 : 4)
            Text("Drag so the crosshair sits right under your camera.")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            Text(screenName).font(.system(size: 11)).foregroundStyle(NotchInk.ink2)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Button("Reset") { OverlayController.shared.resetCalibration() }
                    .buttonStyle(CalibrationButtonStyle(prominent: false))
                Button("Cancel") { OverlayController.shared.endCalibration(save: false) }
                    .buttonStyle(CalibrationButtonStyle(prominent: false))
                Button("Done") { OverlayController.shared.endCalibration(save: true) }
                    .buttonStyle(CalibrationButtonStyle(prominent: true))
            }
            .padding(.bottom, 14)
        }
        .frame(width: metrics.shapeWidth, height: metrics.shapeHeight)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { _ in OverlayController.shared.calibrationDragChanged() }
            .onEnded { _ in OverlayController.shared.calibrationDragEnded() })
        .padding(.top, topPad)
        .onAppear { withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { pulse = true } }
    }
}

struct CalibrationButtonStyle: ButtonStyle {
    var prominent: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: prominent ? .semibold : .medium))
            .foregroundStyle(prominent ? .black : .white)
            .padding(.horizontal, 14).frame(height: 26)
            .background(Capsule().fill(prominent ? Color.white.opacity(configuration.isPressed ? 0.8 : 1)
                                                 : Color.white.opacity(configuration.isPressed ? 0.2 : 0.1)))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
    }
}
