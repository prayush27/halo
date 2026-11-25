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

/// The prompter that hangs under the camera.
struct PrompterView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var overlay = OverlayState.shared
    @ObservedObject private var stats = RehearsalRecorder.shared

    var body: some View {
        PrompterSurface(content: content, metrics: overlay.metrics, expanded: overlay.expanded,
                        dimmed: overlay.calibrating, actions: actions)
            .overlay(alignment: .top) {
                if overlay.calibrating {
                    CalibrationOverlay(metrics: overlay.metrics, screenName: overlay.screenName)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: overlay.calibrating)
    }

    private var content: PrompterContent {
        guard model.isLive, let doc = model.liveDocument else { return .sample() }
        return PrompterContent(mode: doc.mode, body: doc.body, words: model.words, position: model.position,
                               points: model.pointStates, paused: model.isPaused, speaking: model.isSpeaking,
                               level: model.inputLevel, elapsed: model.elapsed,
                               wpm: model.settings.showPace ? stats.liveWPM : nil, followMode: model.settings.followMode,
                               live: true)
    }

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

struct PrompterSurface: View {
    var content: PrompterContent
    var metrics: PrompterMetrics
    var expanded: Bool
    var dimmed = false
    var actions: PrompterActions = .none
    @State private var hovering = false

    private var s: HaloSettings { metrics.settings }

    var body: some View {
        let full = CGSize(width: metrics.shapeWidth, height: metrics.shapeHeight)
        let collapsed = metrics.collapsedSize
        let size = expanded ? full : collapsed
        let shoulder = expanded ? metrics.shoulder : (metrics.notch.width > 0 ? metrics.shoulder * 0.4 : 0)
        let topPad: CGFloat = metrics.floating ? PrompterMetrics.shadowPad * 0.6 : 0

        ZStack(alignment: .top) {
            NotchShape(shoulder: shoulder,
                       bottomRadius: expanded ? metrics.bottomRadius : min(collapsed.height * 0.45, 12),
                       topRadius: metrics.floating ? metrics.bottomRadius : 0)
                .fill(Color.black.opacity(expanded ? s.backgroundOpacity : 1))
                .overlay {
                    // Hairline rim only on the parts that hang over content; invisible against the menu bar.
                    NotchShape(shoulder: shoulder, bottomRadius: expanded ? metrics.bottomRadius : 8,
                               topRadius: metrics.floating ? metrics.bottomRadius : 0)
                        .stroke(LinearGradient(colors: [.clear, .white.opacity(0.07)], startPoint: .top, endPoint: .bottom),
                                lineWidth: 1)
                }
                .frame(width: size.width + 2 * shoulder, height: size.height)
                .shadow(color: .black.opacity(expanded ? 0.45 : 0), radius: 14, y: 6)

            inner
                .frame(width: full.width, height: full.height)
                .opacity(expanded ? 1 : 0)
                .blur(radius: expanded ? 0 : 10)
                .scaleEffect(expanded ? 1 : 0.9, anchor: .top)
                .animation(expanded ? .easeOut(duration: 0.32).delay(0.1) : .easeIn(duration: 0.14), value: expanded)
        }
        .padding(.top, topPad)
        .frame(width: metrics.panelSize.width, height: metrics.panelSize.height, alignment: .top)
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { hovering = h } }
        .environment(\.colorScheme, .dark)
    }

    private var inner: some View {
        VStack(spacing: 0) {
            EarsBar(content: content, metrics: metrics, hovering: hovering && !dimmed, actions: actions)
                .frame(height: metrics.topBand)
                .padding(.horizontal, max(14, metrics.horizontalInset - 6))
            Spacer(minLength: 0).frame(height: 4)
            ZStack {
                Group {
                    if content.mode == .points {
                        PointsSurface(points: content.points, settings: s, lineAdvance: metrics.lineAdvance, actions: actions)
                            .scaleEffect(x: s.mirror ? -1 : 1, y: 1)
                            .mask(fadeMask)
                    } else {
                        ScriptSurface(config: ScriptSurfaceConfig(body: content.body, words: content.words,
                                                                   style: s.fontStyle, fontSize: s.fontSize,
                                                                   lineAdvance: metrics.lineAdvance,
                                                                   visibleLines: s.visibleLines, mirrored: s.mirror),
                                      position: content.position, onJump: actions.jump,
                                      textAlpha: dimmed ? 0.08 : (content.paused ? 0.4 : 1),
                                      live: content.live,
                                      following: content.live && !content.paused && !dimmed && content.followMode != .manual)
                    }
                }
                .opacity(dimmed ? 0.08 : (content.paused ? 0.4 : 1))
                .blur(radius: content.paused ? 0.6 : 0)
                .animation(.easeInOut(duration: 0.25), value: content.paused)

                if content.paused && !dimmed {
                    PausedChip(action: actions.togglePause).transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .frame(height: metrics.textHeight)
            .padding(.horizontal, metrics.horizontalInset)
            .clipped()
            Spacer(minLength: 0)
            ProgressLine(progress: content.progress, paused: content.paused)
                .padding(.horizontal, metrics.bottomRadius + 4)
                .padding(.bottom, 6)
        }
    }

    /// Spoken lines dissolve upward into the notch; the last line softens at the bottom edge.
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

// MARK: - Ears (status left/right of the notch; controls on hover)

struct EarsBar: View {
    var content: PrompterContent
    var metrics: PrompterMetrics
    var hovering: Bool
    var actions: PrompterActions

    var body: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .leading) {
                if hovering {
                    HStack(spacing: 2) {
                        EarButton(symbol: "backward.fill", help: "Back a sentence", action: actions.back)
                        EarButton(symbol: content.paused ? "play.fill" : "pause.fill",
                                  help: content.paused ? "Resume" : "Pause", prominent: true, action: actions.togglePause)
                        EarButton(symbol: "forward.fill", help: "Next sentence", action: actions.forward)
                    }
                    .transition(.opacity.combined(with: .offset(y: -4)))
                } else {
                    StatusPill(content: content).transition(.opacity.combined(with: .offset(y: 4)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Color.clear.frame(width: metrics.notch.width > 0 ? metrics.notch.width + 8 : 12)

            ZStack(alignment: .trailing) {
                if hovering {
                    HStack(spacing: 2) {
                        EarButton(symbol: "arrow.counterclockwise", help: "Start over", action: actions.restart)
                        EarButton(symbol: "xmark", help: "Stop", action: actions.stop)
                    }
                    .transition(.opacity.combined(with: .offset(y: -4)))
                } else {
                    PaceAndTimer(content: content, showTimer: metrics.settings.showTimer)
                        .transition(.opacity.combined(with: .offset(y: 4)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
        .foregroundStyle(HaloPalette.inkSecondary)
        .padding(.top, metrics.notch.height > 0 ? 0 : 3)
    }
}

struct EarButton: View {
    var symbol: String
    var help: String
    var prominent = false
    var action: (() -> Void)?
    @State private var over = false

    var body: some View {
        Button { action?() } label: {
            Image(systemName: symbol)
                .font(.system(size: prominent ? 12 : 10.5, weight: .bold))
                .foregroundStyle(prominent ? Color.black : .white.opacity(over ? 1 : 0.8))
                .frame(width: 24, height: 20)
                .background(Capsule().fill(prominent ? HaloPalette.accent : .white.opacity(over ? 0.16 : 0.0)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { over = $0 }
        .animation(.easeOut(duration: 0.12), value: over)
    }
}

/// Left ear: what Halo is doing right now.
struct StatusPill: View {
    var content: PrompterContent

    var body: some View {
        HStack(spacing: 6) {
            if content.paused {
                Image(systemName: "pause.fill").font(.system(size: 9, weight: .heavy))
                Text("Paused")
            } else {
                switch content.followMode {
                case .manual:
                    Image(systemName: "hand.point.up.left.fill").font(.system(size: 9.5))
                    Text("Manual")
                case .voice, .autoScroll:
                    LevelBars(level: content.level, active: content.speaking)
                    if content.mode == .points {
                        let done = content.points.filter { $0.status == .covered }.count
                        Text("\(done)/\(content.points.count)").monospacedDigit()
                    }
                }
            }
        }
        .foregroundStyle(content.paused ? HaloPalette.amber : HaloPalette.inkSecondary)
        .animation(.easeInOut(duration: 0.2), value: content.paused)
    }
}

/// A tiny five-bar live meter. Glows in the halo accent while you're speaking.
struct LevelBars: View {
    var level: Float
    var active: Bool
    private let weights: [CGFloat] = [0.55, 0.85, 1.0, 0.75, 0.5]

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(weights.indices, id: \.self) { i in
                Capsule()
                    .fill(active ? HaloPalette.accent : Color.white.opacity(0.35))
                    .frame(width: 2.5, height: barHeight(i))
            }
        }
        .frame(height: 13)
        .animation(.spring(response: 0.18, dampingFraction: 0.7), value: level)
        .animation(.easeOut(duration: 0.25), value: active)
    }

    private func barHeight(_ i: Int) -> CGFloat {
        let l = CGFloat(max(0, min(1, level * 2.2)))
        return 4 + (active ? l : l * 0.3) * 9 * weights[i]
    }
}

/// Right ear: pace hint and timer.
struct PaceAndTimer: View {
    var content: PrompterContent
    var showTimer: Bool

    var body: some View {
        HStack(spacing: 8) {
            if let wpm = content.wpm, wpm > 20, !content.paused {
                let pace = Pace(wpm: wpm)
                HStack(spacing: 3) {
                    if let symbol = pace.symbol {
                        Image(systemName: symbol).font(.system(size: 9.5, weight: .bold))
                    }
                    Text("\(Int(wpm.rounded()))").monospacedDigit()
                    Text("wpm").foregroundStyle(HaloPalette.inkTertiary).font(.system(size: 9.5, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(pace.color)
                .help(pace.help)
            }
            if showTimer {
                Text(Duration.seconds(content.elapsed).formatted(.time(pattern: .minuteSecond)))
                    .monospacedDigit()
                    .foregroundStyle(HaloPalette.ink.opacity(0.78))
            }
        }
    }
}

/// Speaking pace bands (conversational presenting sits around 120–160 wpm).
struct Pace {
    var wpm: Double
    var isFast: Bool { wpm > 175 }
    var isSlow: Bool { wpm < 100 }
    var symbol: String? { isFast ? "hare.fill" : (isSlow ? "tortoise.fill" : nil) }
    var color: Color { isFast || isSlow ? HaloPalette.amber : HaloPalette.inkSecondary }
    var help: String { isFast ? "A little fast — breathe" : (isSlow ? "A little slow" : "Good pace") }
}

struct PausedChip: View {
    var action: (() -> Void)?
    var body: some View {
        Button { action?() } label: {
            HStack(spacing: 7) {
                Image(systemName: "play.fill").font(.system(size: 11, weight: .bold))
                Text("Paused — tap to resume")
            }
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Capsule().fill(Color(white: 0.13)))
            .overlay(Capsule().strokeBorder(HaloPalette.amber.opacity(0.6), lineWidth: 1))
            .shadow(color: .black.opacity(0.6), radius: 10)
        }
        .buttonStyle(.plain)
    }
}

struct ProgressLine: View {
    var progress: Double
    var paused: Bool
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule()
                    .fill(paused ? AnyShapeStyle(HaloPalette.amber.opacity(0.8))
                                 : AnyShapeStyle(LinearGradient(colors: [HaloPalette.accent.opacity(0.55), HaloPalette.accent],
                                                                startPoint: .leading, endPoint: .trailing)))
                    .frame(width: max(2, g.size.width * progress))
                    .shadow(color: HaloPalette.accent.opacity(paused ? 0 : 0.5), radius: 3)
            }
        }
        .frame(height: 2)
        // A critically damped spring retargets without restarting, so bursty updates read as one glide.
        .animation(.spring(response: 0.9, dampingFraction: 1), value: progress)
    }
}

// MARK: - Points mode

/// Points mode: the current point is large; just-covered points tick and float away; skipped points stay as
/// amber reminders; the next couple are previewed small.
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
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(HaloPalette.mint)
                        .symbolEffect(.bounce, value: p.id)
                    Text(p.text).strikethrough(color: .white.opacity(0.35)).foregroundStyle(HaloPalette.inkTertiary).lineLimit(1)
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
                                Image(systemName: "arrow.uturn.backward").font(.system(size: small * 0.62, weight: .bold))
                                Text(p.text).lineLimit(1)
                            }
                            .font(settings.fontStyle.swiftUIFont(size: small * 0.82, weight: .semibold))
                            .foregroundStyle(HaloPalette.amber)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(HaloPalette.amber.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .help("Skipped — click to go back to it")
                    }
                }
                .transition(.opacity)
            }
            if let current {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle().fill(HaloPalette.accent).frame(width: 8, height: 8)
                        .shadow(color: HaloPalette.accent.opacity(0.8), radius: 4)
                        .alignmentGuide(.firstTextBaseline) { d in d[.bottom] + settings.fontSize * 0.08 }
                    Text(current.text)
                        .font(settings.fontStyle.swiftUIFont(size: settings.fontSize))
                        .foregroundStyle(.white)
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
                Label("Every point covered", systemImage: "checkmark.seal.fill")
                    .font(settings.fontStyle.swiftUIFont(size: settings.fontSize * 0.8))
                    .foregroundStyle(HaloPalette.mint)
                    .transition(.scale.combined(with: .opacity))
            }
            ForEach(upcoming.prefix(max(1, settings.visibleLines - 1))) { p in
                HStack(spacing: 10) {
                    Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1.2).frame(width: 8, height: 8)
                    Text(p.text).lineLimit(1)
                }
                .font(settings.fontStyle.swiftUIFont(size: small, weight: .medium))
                .foregroundStyle(HaloPalette.inkSecondary)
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
                Circle().stroke(HaloPalette.accent.opacity(0.5), lineWidth: 1.5)
                    .frame(width: 30, height: 30).scaleEffect(pulse ? 1.25 : 0.85).opacity(pulse ? 0 : 1)
                Image(systemName: "scope").font(.system(size: 18, weight: .semibold)).foregroundStyle(HaloPalette.accent)
            }
            .frame(height: 30)
            .padding(.top, metrics.notch.height > 0 ? metrics.notch.height + 2 : 4)
            Text("Drag so the crosshair sits right under your camera")
                .font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            Text(screenName).font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(HaloPalette.inkTertiary)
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
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(prominent ? .black : .white)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(Capsule().fill(prominent ? HaloPalette.accent : Color.white.opacity(configuration.isPressed ? 0.25 : 0.14)))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
    }
}
