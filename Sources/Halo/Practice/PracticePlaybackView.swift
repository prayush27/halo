import AVFoundation
import AppKit
import SwiftUI
import HaloCore

// The practice playback window: you, large, as others see you (unmirrored, like Photo Booth), with the script
// beside it lighting up word by word in step with the movie. The script is the scrubber: click a word to hear
// yourself say it. One thin line under the movie marks the ums and the long pauses; under that, the playback
// controls float as one glass cluster (DESIGN-v4: glass only on the navigation layer). Then the run's one
// number and three sentences. Always dark, on the void: it's a screening room.

@MainActor
enum PracticePlaybackWindow {
    static let size = CGSize(width: 1120, height: 704)
    private static var window: NSWindow?
    private static var controller: Controller?
    /// The open window and its player (snapshots drive them).
    static var current: NSWindow? { window }
    static var player: PracticePlayer? { controller?.player }
    /// Set by `--snapshot-practice`: glass draws its offscreen stand-in.
    static var snapshot = false

    static func show(_ take: PracticeTake) {
        guard take.movieExists else { return }
        controller?.close()
        let player = PracticePlayer(take: take)
        let w = window ?? makeWindow()
        window = w
        let c = Controller(window: w, player: player)
        controller = c
        w.haloSetContent(PracticePlaybackView(player: player, actions: c.actions)
            .environment(\.haloSnapshot, snapshot), size: size)
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        c.analyzeIfNeeded()
    }

    /// The newest take of a script.
    static func showLatest(for scriptID: UUID) {
        if let t = PracticeLibrary.shared.latest(for: scriptID) { show(t) }
    }

    static func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.title = "Practice"
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(hex: 0x050506)
        w.haloFit(size)
        w.center()
        return w
    }

    /// Keyboard, window lifetime and the three actions.
    @MainActor
    final class Controller: NSObject, NSWindowDelegate {
        let player: PracticePlayer
        weak var window: NSWindow?
        private var monitor: Any?

        init(window: NSWindow, player: PracticePlayer) {
            self.window = window
            self.player = player
            super.init()
            window.delegate = self
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                let code = e.keyCode, mods = e.modifierFlags
                let handled = MainActor.assumeIsolated { self?.handle(code, mods) ?? false }
                return handled ? nil : e
            }
        }

        var actions: PracticePlaybackView.Actions {
            .init(showInFinder: { [weak self] in self?.showInFinder() },
                  delete: { [weak self] in self?.delete() },
                  again: { [weak self] in self?.again() })
        }

        /// Space plays and pauses; ← and → move five seconds.
        private func handle(_ code: UInt16, _ mods: NSEvent.ModifierFlags) -> Bool {
            guard let window, window.isKeyWindow, mods.intersection([.command, .control, .option]).isEmpty else { return false }
            switch code {
            case 49: player.toggle()
            case 123: player.skip(-5)
            case 124: player.skip(5)
            default: return false
            }
            return true
        }

        func analyzeIfNeeded() {
            guard player.take.lookedAway == nil, !PracticeLibrary.shared.ephemeral else { return }
            let id = player.take.id, url = player.take.movieURL
            Task { [weak self] in
                let spans = await GazeAnalysis.analyze(url)
                guard var t = PracticeLibrary.shared.takes.first(where: { $0.id == id }) else { return }
                t.lookedAway = spans
                PracticeLibrary.shared.update(t)
                if let self, self.player.take.id == id { withAnimation(HaloMotion.ui) { self.player.replace(t) } }
            }
        }

        private func showInFinder() { NSWorkspace.shared.activateFileViewerSelecting([player.take.movieURL]) }

        private func delete() {
            let take = player.take
            window?.close()
            PracticeLibrary.shared.delete(take)
        }

        private func again() {
            let take = player.take
            window?.close()
            let doc = take.scriptID.flatMap { id in AppModel.shared.documents.first { $0.id == id } }
                ?? ScriptDocument(title: take.title, body: take.text, mode: .script)
            PracticeSession.shared.start(doc)
        }

        func close() {
            player.close()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        func windowWillClose(_ notification: Notification) { close() }
    }
}

// MARK: - The window's content

struct PracticePlaybackView: View {
    struct Actions {
        var showInFinder: () -> Void
        var delete: () -> Void
        var again: () -> Void
    }

    @ObservedObject var player: PracticePlayer
    var actions: Actions
    @State private var shown = false

    static let video = CGSize(width: 720, height: 405)
    static let margin: CGFloat = 40
    static let gutter: CGFloat = 48
    static let headerHeight: CGFloat = 40

    var body: some View {
        HStack(alignment: .top, spacing: Self.gutter) {
            VStack(alignment: .leading, spacing: 0) {
                header
                VideoSurface(player: player.player, still: player.still) { player.toggle() }
                    .frame(width: Self.video.width, height: Self.video.height)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    // The rim: one hairline of light along the top edge, like the edge of a screen.
                    .overlay(alignment: .top) {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.14), .clear],
                                                         startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.08)),
                                          lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                    .lightShadow()
                    .padding(.top, 16)
                PracticeScrubber(player: player)
                    .frame(width: Self.video.width, height: 24)
                    .padding(.top, 12)
                controls
                    .frame(width: Self.video.width)
                    .padding(.top, 8)
                    .lightEntrance(shown, delay: 0.12)
                summary
                    .padding(.top, 32)
                    .lightEntrance(shown, delay: 0.2)
                Spacer(minLength: 0)
            }
            .frame(width: Self.video.width)

            PracticeScript(player: player)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.03),
                                             .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .lightEntrance(shown, delay: 0.14)
                // The script's first line sits level with the top of the movie.
                .padding(.top, Self.headerHeight + 16 - 14)
        }
        .padding(.horizontal, Self.margin)
        .padding(.top, 40)
        .padding(.bottom, 24)
        .frame(width: PracticePlaybackWindow.size.width, height: PracticePlaybackWindow.size.height, alignment: .topLeading)
        .background(VoidBackground())
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
        .onAppear { shown = true }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(player.take.title.isEmpty ? "Untitled" : player.take.title)
                .font(LightType.rowTitle)
                .foregroundStyle(LightColor.ink).lineLimit(1)
            Text(caption).font(LightType.secondary).monospacedDigit().foregroundStyle(LightColor.ink2).lineLimit(1)
        }
        .frame(height: Self.headerHeight, alignment: .topLeading)
    }

    /// "Today 14:02 · 1:24"
    private var caption: String {
        let d = player.take.date
        let time = d.formatted(date: .omitted, time: .shortened)
        let cal = Calendar.current
        let day = cal.isDateInToday(d) ? "Today \(time)" : cal.isDateInYesterday(d) ? "Yesterday \(time)"
            : d.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).hour().minute())
        return "\(day) · \(HaloFormat.runTime(player.duration))"
    }

    /// The playback controls, one floating glass cluster centred under the movie: play/pause, the time,
    /// Practice again, and "…" (Show in Finder, Delete).
    private var controls: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 8) {
                Button { player.toggle() } label: {
                    Image(systemName: player.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 20, height: 20)
                        .contentTransition(.symbolEffect(.replace))
                }
                .lightGlassButton(circle: true)
                .help(player.playing ? "Pause (Space)" : "Play (Space)")
                .accessibilityLabel(player.playing ? "Pause" : "Play")
                HStack(spacing: 6) {
                    Text(HaloFormat.timecode(player.time)).foregroundStyle(LightColor.ink)
                    Text("/").foregroundStyle(LightColor.ink3)
                    Text(HaloFormat.runTime(player.duration)).foregroundStyle(LightColor.ink2)
                }
                .font(HaloType.numeric(12))
                .padding(.horizontal, 16)
                .frame(height: 36)
                .lightGlass(in: Capsule())
                .accessibilityElement(children: .combine)
                Button("Practice again", action: actions.again)
                    .lightGlassButton()
                Menu {
                    Button("Show in Finder", action: actions.showInFinder)
                    Divider()
                    Button("Delete", role: .destructive, action: actions.delete)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 20, height: 20)
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .lightGlassButton(circle: true)
                .fixedSize()
                .help("More")
                .accessibilityLabel("More")
            }
        }
        .controlSize(.large)
    }

    /// The run's one number and its sentences, side by side.
    private var summary: some View {
        let h = player.hero
        return HStack(alignment: .top, spacing: 28) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(h.value).font(LightType.hero).tracking(-1.5).foregroundStyle(LightColor.ink)
                    .contentTransition(.numericText())
                Text(h.unit).font(LightType.rowTitle).foregroundStyle(LightColor.ink2)
            }
            .lineLimit(1)
            .padding(.top, -12)
            .padding(.leading, -2)
            .fixedSize()
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(player.sentences.enumerated()), id: \.element) { i, s in
                    Text(s).font(LightType.body).foregroundStyle(i == 0 ? LightColor.ink : LightColor.ink2)
                        .lineLimit(1).minimumScaleFactor(0.9)
                        .transition(.haloRise)
                }
            }
            .padding(.top, 4)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Video

/// The movie, filling a 16:9 frame. Click to play or pause.
struct VideoSurface: NSViewRepresentable {
    var player: AVPlayer
    var still: CGImage?
    var onClick: () -> Void

    func makeNSView(context: Context) -> SurfaceView {
        let v = SurfaceView()
        v.playerLayer.player = player
        v.onClick = onClick
        return v
    }

    func updateNSView(_ v: SurfaceView, context: Context) {
        v.onClick = onClick
        if v.playerLayer.player !== player { v.playerLayer.player = player }
        v.still = still
    }

    final class SurfaceView: NSView {
        let playerLayer = AVPlayerLayer()
        var onClick: () -> Void = {}
        var still: CGImage? { didSet { needsDisplay = true; playerLayer.isHidden = still != nil } }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.backgroundColor = NSColor.black.cgColor
            playerLayer.videoGravity = .resizeAspectFill
            layer?.addSublayer(playerLayer)
        }
        required init?(coder: NSCoder) { fatalError() }

        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            playerLayer.frame = bounds
            CATransaction.commit()
        }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.black.setFill()
            bounds.fill()
            guard let still, let ctx = NSGraphicsContext.current?.cgContext else { return }
            // Aspect fill, like the player layer.
            let s = max(bounds.width / CGFloat(still.width), bounds.height / CGFloat(still.height))
            let w = CGFloat(still.width) * s, h = CGFloat(still.height) * s
            ctx.saveGState()
            ctx.translateBy(x: 0, y: bounds.height); ctx.scaleBy(x: 1, y: -1)
            ctx.draw(still, in: CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h))
            ctx.restoreGState()
        }

        override func mouseUp(with event: NSEvent) { onClick() }
    }
}

// MARK: - The line under the movie

/// One 2 pt line: bright where you've watched, faint ahead, broken where you paused for two seconds or more.
/// Small ticks above it mark the ums and uhs; faint bands behind it mark where you looked away. Drag or click to
/// move through the movie.
struct PracticeScrubber: View {
    @ObservedObject var player: PracticePlayer
    @State private var hover = false

    var body: some View {
        let tl = player.timeline
        let d = max(1, player.duration)
        GeometryReader { g in
            let w = g.size.width, mid = g.size.height / 2
            let x = { (t: Double) -> CGFloat in CGFloat(max(0, min(1, t / d))) * w }
            Canvas { ctx, size in
                // The line, with gaps at the long pauses, dimmed where you looked away.
                let head = x(player.time)
                var cuts: [(CGFloat, CGFloat)] = tl.pauses.map { (x($0.start) + 2, x($0.end) - 2) }.filter { $0.1 > $0.0 + 2 }
                cuts.sort { $0.0 < $1.0 }
                var segments: [(CGFloat, CGFloat)] = []
                var a: CGFloat = 0
                for c in cuts where c.0 > a { segments.append((a, c.0)); a = c.1 }
                if a < w { segments.append((a, w)) }
                let away = (player.take.lookedAway ?? []).map { (x($0.start), x($0.end)) }
                func fill(_ s: CGFloat, _ e: CGFloat, _ opacity: Double) {
                    guard e > s else { return }
                    ctx.fill(Path(roundedRect: CGRect(x: s, y: mid - 1, width: e - s, height: 2), cornerRadius: 1),
                             with: .color(.white.opacity(opacity)))
                }
                for (s, e) in segments {
                    fill(s, e, 0.16)
                    fill(s, min(e, head), 0.85)
                    for (as_, ae) in away where ae > s && as_ < e {
                        // Erase, then redraw at a lower level: a stretch of the line goes quiet.
                        let lo = max(s, as_), hi = min(e, ae)
                        ctx.blendMode = .clear
                        ctx.fill(Path(CGRect(x: lo, y: mid - 1, width: hi - lo, height: 2)), with: .color(.black))
                        ctx.blendMode = .normal
                        fill(lo, hi, 0.07)
                        fill(lo, min(hi, head), 0.32)
                    }
                }
                // Fillers: a small tick above the line.
                for f in tl.fillers where f >= 0 {
                    let r = CGRect(x: x(f) - 0.5, y: mid - 8, width: 1, height: 4)
                    ctx.fill(Path(r), with: .color(.white.opacity(f <= player.time ? 0.7 : 0.4)))
                }
                // Playhead.
                let r = CGRect(x: head - 1, y: mid - (hover ? 7 : 5), width: 2, height: hover ? 14 : 10)
                ctx.fill(Path(roundedRect: r, cornerRadius: 1), with: .color(.white))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                player.seek(Double(max(0, min(1, v.location.x / w))) * d)
            })
            .onHover { h in withAnimation(HaloMotion.hover) { hover = h } }
        }
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue("\(HaloFormat.runTime(player.time)) of \(HaloFormat.runTime(player.duration))")
        .accessibilityAdjustableAction { dir in player.skip(dir == .increment ? 5 : -5) }
    }
}

// MARK: - Buttons

/// A plain text action, like `.haloQuiet` but with an optional tint (Delete is tally red) and a stronger ink.
struct PracticeTextButton: ButtonStyle {
    var tint: Color? = nil
    var strong = false
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, tint: tint, strong: strong) }

    private struct Styled: View {
        let configuration: ButtonStyleConfiguration
        let tint: Color?
        let strong: Bool
        @State private var hover = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous)
            let ink = tint ?? (strong || hover ? HaloColor.ink : HaloColor.ink2)
            configuration.label
                .font(HaloType.sf(13, .medium))
                .foregroundStyle(ink.opacity(tint != nil && !hover ? 0.85 : 1))
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background(shape.fill(HaloColor.ink.opacity(configuration.isPressed ? 0.08 : (hover ? 0.05 : 0))))
                .contentShape(shape)
                .onHover { h in withAnimation(HaloMotion.hover) { hover = h } }
        }
    }
}

/// A bare glyph: ink2, ink on hover.
struct PracticeGlyphButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }
    private struct Styled: View {
        let configuration: ButtonStyleConfiguration
        @State private var hover = false
        var body: some View {
            configuration.label
                .foregroundStyle(hover ? HaloColor.ink : HaloColor.ink2)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .onHover { hover = $0 }
        }
    }
}
