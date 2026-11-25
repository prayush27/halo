import AppKit
import SwiftUI

// Reusable Halo components. Styled per docs/design/DESIGN.md ("Studio Manuscript"), never system defaults.
// Every component reads colours from HaloColor, so it follows light/dark automatically.

// MARK: - Tally light

/// A recessed studio lamp. Unlit it is dark red glass in a bezel; lit it glows tally red with a bloom.
/// Only ever lit when Halo is actually live.
struct TallyLight: View {
    var isLive: Bool
    var size: CGFloat = 10
    @State private var bloom = false

    var body: some View {
        ZStack {
            // Bezel.
            Circle()
                .fill(LinearGradient(colors: [Color.black.opacity(0.55), Color.white.opacity(0.10)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: size + 3, height: size + 3)
            // Glass.
            Circle()
                .fill(RadialGradient(colors: isLive ? [HaloColor.tallyGlow, HaloColor.tally] : [HaloColor.tallyOff, Color.black.opacity(0.85)],
                                     center: UnitPoint(x: 0.4, y: 0.35), startRadius: 0, endRadius: size * 0.6))
                .frame(width: size, height: size)
            // Specular.
            Circle()
                .fill(Color.white.opacity(isLive ? 0.75 : 0.18))
                .frame(width: size * 0.28, height: size * 0.22)
                .offset(x: -size * 0.16, y: -size * 0.2)
                .blur(radius: size * 0.04)
        }
        .shadow(color: HaloColor.tally.opacity(isLive ? (bloom ? 0.85 : 0.5) : 0), radius: isLive ? size * 0.9 : 0)
        .shadow(color: HaloColor.tally.opacity(isLive ? 0.35 : 0), radius: isLive ? size * 2.2 : 0)
        .animation(isLive ? HaloMotion.ignite : HaloMotion.cool, value: isLive)
        .onChange(of: isLive) { _, live in
            withAnimation(HaloMotion.respecting(HaloMotion.bloom)) { bloom = live }
        }
        .onAppear { bloom = isLive }
        .accessibilityLabel(isLive ? "Live" : "Not live")
    }
}

// MARK: - Keycap

/// Keyboard shortcut hint, drawn as small physical keys: `Keycap("⌘", "↩")`.
struct Keycap: View {
    var keys: [String]
    var onDark = false
    init(_ keys: String..., onDark: Bool = false) { self.keys = keys; self.onDark = onDark }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, k in
                Text(k)
                    .font(HaloType.mono(10.5, .medium))
                    .foregroundStyle(onDark ? HaloColor.keyInk.opacity(0.72) : HaloColor.inkSecondary)
                    .frame(minWidth: 15, minHeight: 16)
                    .padding(.horizontal, k.count > 1 ? 4 : 2)
                    .background {
                        RoundedRectangle(cornerRadius: HaloRadius.chip, style: .continuous)
                            .fill(onDark ? Color.white.opacity(0.08) : HaloColor.raised)
                            .overlay(alignment: .bottom) {
                                // Key depth: a slightly darker bottom lip.
                                RoundedRectangle(cornerRadius: HaloRadius.chip, style: .continuous)
                                    .strokeBorder(onDark ? Color.black.opacity(0.4) : HaloColor.hairlineStrong, lineWidth: 1)
                            }
                            .shadow(color: .black.opacity(onDark ? 0.5 : 0.10), radius: 0, y: 1)
                    }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Slate label & readout

/// Silkscreen label: tiny tracked mono caps, like the printing on a piece of studio equipment.
struct SlateLabel: View {
    var text: String
    var color: Color = HaloColor.inkTertiary
    init(_ text: String, color: Color = HaloColor.inkTertiary) { self.text = text; self.color = color }
    var body: some View { Text(text).haloText(.slate).foregroundStyle(color) }
}

/// A labelled numeric readout: `Readout("Run time", "4:07")`.
struct Readout: View {
    var label: String
    var value: String
    var valueColor: Color = HaloColor.ink
    init(_ label: String, _ value: String, valueColor: Color = HaloColor.ink) {
        self.label = label; self.value = value; self.valueColor = valueColor
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            SlateLabel(label)
            Text(value).haloText(.readout).foregroundStyle(valueColor)
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Go live

/// The one big control. A dark console key with a tally lamp, the label, and its shortcut.
/// Idle: "GO LIVE" with an unlit lamp. Live: the key turns oxblood, the lamp lights, and the label becomes
/// "ON AIR" with a running timecode. Tapping while live is the caller's choice (stop or restart).
struct GoLiveButton: View {
    var isLive: Bool
    /// Elapsed seconds while live (shown as timecode). Ignored when idle.
    var elapsed: TimeInterval = 0
    var shortcutHint = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                TallyLight(isLive: isLive, size: 9)
                if isLive {
                    Text("ON AIR").font(HaloType.mono(12, .semibold)).tracking(1.6)
                    Text(HaloFormat.timecode(elapsed)).font(HaloType.mono(12, .medium))
                        .foregroundStyle(HaloColor.keyInk.opacity(0.7))
                        .contentTransition(.numericText())
                } else {
                    Text("GO LIVE").font(HaloType.mono(12, .semibold)).tracking(1.6)
                }
                if shortcutHint {
                    Keycap(isLive ? "⌘" : "⌘", isLive ? "." : "↩", onDark: true).padding(.leading, 4)
                }
            }
            .foregroundStyle(HaloColor.keyInk)
            .padding(.leading, 14).padding(.trailing, shortcutHint ? 8 : 16)
            .frame(height: 36)
        }
        .buttonStyle(ConsoleKeyStyle(live: isLive))
        .accessibilityLabel(isLive ? "On air. Stop" : "Go live")
    }
}

/// Machined dark key surface shared by Go live (and any other console key).
struct ConsoleKeyStyle: ButtonStyle {
    var live = false
    func makeBody(configuration: Configuration) -> some View {
        ConsoleKey(configuration: configuration, live: live)
    }

    private struct ConsoleKey: View {
        let configuration: ButtonStyleConfiguration
        let live: Bool
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let pressed = configuration.isPressed
            configuration.label
                .background {
                    let shape = RoundedRectangle(cornerRadius: HaloRadius.control + 1, style: .continuous)
                    shape.fill(LinearGradient(colors: live ? [HaloColor.liveKeyTop, HaloColor.liveKeyBottom]
                                                           : [HaloColor.keyTop, HaloColor.keyBottom],
                                              startPoint: .top, endPoint: .bottom))
                        .brightness(pressed ? -0.04 : (hover ? 0.025 : 0))
                        .overlay(shape.strokeBorder(Color.black.opacity(0.55), lineWidth: 1))
                        .overlay(alignment: .top) {
                            // Bevel: a 1px highlight along the top edge.
                            shape.inset(by: 1).stroke(LinearGradient(colors: [Color.white.opacity(pressed ? 0.04 : 0.13), .clear],
                                                                     startPoint: .top, endPoint: .center), lineWidth: 1)
                        }
                        .shadow(color: .black.opacity(pressed ? 0.12 : 0.28), radius: pressed ? 0.5 : 1.5, y: pressed ? 0.5 : 1.5)
                }
                .offset(y: pressed ? 0.5 : 0)
                .opacity(enabled ? 1 : 0.45)
                .animation(pressed ? nil : HaloMotion.snap, value: pressed)
                .onHover { h in withAnimation(HaloMotion.hover) { hover = h } }
        }
    }
}

// MARK: - Buttons

/// Halo's ordinary buttons.
/// - primary: ink-filled, inverted text. One per view, for the obvious next step (not Go live — that has its own key).
/// - secondary: raised paper with a hairline.
/// - quiet: text only, for Back / Skip / Cancel.
/// - cue: gold, used only where the action is "take me to my place" (e.g. onboarding "Read it").
struct HaloButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet, cue }
    var kind: Kind = .secondary
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        StyledButton(configuration: configuration, kind: kind, compact: compact)
    }

    private struct StyledButton: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let compact: Bool
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let pressed = configuration.isPressed
            let shape = RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous)
            configuration.label
                .font(HaloType.ui(compact ? 12 : 13, .medium))
                .foregroundStyle(foreground)
                .padding(.horizontal, kind == .quiet ? 6 : (compact ? 10 : 14))
                .frame(height: compact ? 26 : 32)
                .background {
                    switch kind {
                    case .primary:
                        shape.fill(HaloColor.ink).brightness(pressed ? -0.08 : (hover ? 0.06 : 0))
                    case .cue:
                        shape.fill(HaloColor.cue).brightness(pressed ? -0.06 : (hover ? 0.03 : 0))
                            .overlay(shape.strokeBorder(Color.black.opacity(0.12)))
                    case .secondary:
                        shape.fill(HaloColor.raised).brightness(pressed ? -0.03 : 0)
                            .overlay(shape.strokeBorder(hover ? HaloColor.hairlineStrong : HaloColor.hairline))
                            .shadow(color: .black.opacity(0.05), radius: 0, y: 1)
                    case .quiet:
                        shape.fill(HaloColor.ink.opacity(hover ? 0.06 : 0))
                    }
                }
                .contentShape(shape)
                .scaleEffect(pressed ? 0.985 : 1)
                .opacity(enabled ? 1 : 0.4)
                .animation(pressed ? nil : HaloMotion.snap, value: pressed)
                .onHover { h in withAnimation(HaloMotion.hover) { hover = h } }
        }

        private var foreground: Color {
            switch kind {
            case .primary: HaloColor.inkInverse
            case .cue: HaloColor.onCue
            case .secondary: HaloColor.ink
            case .quiet: hover ? HaloColor.ink : HaloColor.inkSecondary
            }
        }
    }
}

extension ButtonStyle where Self == HaloButtonStyle {
    static var haloPrimary: HaloButtonStyle { HaloButtonStyle(kind: .primary) }
    static var haloSecondary: HaloButtonStyle { HaloButtonStyle(kind: .secondary) }
    static var haloQuiet: HaloButtonStyle { HaloButtonStyle(kind: .quiet) }
    static var haloCue: HaloButtonStyle { HaloButtonStyle(kind: .cue) }
}

// MARK: - Segmented switch

/// A machined two-to-four way switch: recessed track, a raised thumb that slides between options.
/// `HaloSegmented(selection: $mode, options: [.init(.script, "Script", glyph: .script), .init(.points, "Talking points", glyph: .points)])`
struct HaloSegmented<Value: Hashable>: View {
    struct Option {
        var value: Value
        var label: String
        var glyph: ModeGlyph.Kind?
        init(_ value: Value, _ label: String, glyph: ModeGlyph.Kind? = nil) {
            self.value = value; self.label = label; self.glyph = glyph
        }
    }

    @Binding var selection: Value
    var options: [Option]
    var compact = false
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { o in
                let on = o.value == selection
                Button {
                    withAnimation(HaloMotion.respecting(HaloMotion.snap)) { selection = o.value }
                } label: {
                    HStack(spacing: 6) {
                        if let g = o.glyph { ModeGlyph(kind: g, size: 11).foregroundStyle(on ? HaloColor.cueInk : HaloColor.inkTertiary) }
                        Text(o.label)
                    }
                    .font(HaloType.ui(compact ? 11.5 : 12.5, on ? .semibold : .medium))
                    .foregroundStyle(on ? HaloColor.ink : HaloColor.inkSecondary)
                    .padding(.horizontal, compact ? 10 : 13)
                    .frame(height: compact ? 22 : 26)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: HaloRadius.control - 2, style: .continuous)
                                .fill(HaloColor.raised)
                                .overlay(RoundedRectangle(cornerRadius: HaloRadius.control - 2, style: .continuous)
                                    .strokeBorder(HaloColor.hairline))
                                .shadow(color: .black.opacity(0.10), radius: 1, y: 1)
                                .matchedGeometryEffect(id: "thumb", in: ns)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background {
            RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous)
                .fill(HaloColor.well)
                .overlay(RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous)
                    .strokeBorder(HaloColor.hairline))
        }
    }
}

// MARK: - Toggle

/// A small hardware switch with an indicator LED on the thumb (cue gold when on). Replaces the system
/// green switch. Use: `Toggle("Show timer", isOn: $x).toggleStyle(.halo)`.
struct HaloToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: HaloSpace.m) {
            configuration.label
                .font(HaloType.ui(13))
                .foregroundStyle(HaloColor.ink)
            Spacer(minLength: HaloSpace.s)
            Switch(isOn: configuration.$isOn)
        }
    }

    private struct Switch: View {
        @Binding var isOn: Bool
        var body: some View {
            let track = RoundedRectangle(cornerRadius: 5.5, style: .continuous)
            ZStack(alignment: isOn ? .trailing : .leading) {
                track.fill(isOn ? HaloColor.ink : HaloColor.well)
                    .overlay(track.strokeBorder(isOn ? Color.clear : HaloColor.hairlineStrong))
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(HaloColor.raised)
                    .overlay(Circle().fill(isOn ? HaloColor.cue : HaloColor.hairlineStrong).frame(width: 4, height: 4)
                        .shadow(color: HaloColor.cue.opacity(isOn ? 0.8 : 0), radius: 2))
                    .frame(width: 15, height: 15)
                    .shadow(color: .black.opacity(0.18), radius: 0.5, y: 0.5)
                    .padding(2)
            }
            .frame(width: 34, height: 19)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(HaloMotion.respecting(HaloMotion.snap)) { isOn.toggle() } }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(isOn ? "On" : "Off")
        }
    }
}

extension ToggleStyle where Self == HaloToggleStyle {
    static var halo: HaloToggleStyle { HaloToggleStyle() }
}

// MARK: - Surfaces

enum HaloSurfaceKind {
    /// The manuscript page: paper fill, page radius, hairline.
    case page
    /// A raised panel (report sections, popovers inside windows).
    case panel
    /// A recessed well (fields, meters).
    case well
    /// Console chrome (sidebar, transport bar). No border, no radius.
    case chrome
}

extension View {
    /// Places the view on a Halo surface. Depth is hairline + bevel; no drop shadow.
    func haloSurface(_ kind: HaloSurfaceKind) -> some View {
        modifier(HaloSurfaceModifier(kind: kind))
    }
}

private struct HaloSurfaceModifier: ViewModifier {
    var kind: HaloSurfaceKind
    func body(content: Content) -> some View {
        switch kind {
        case .chrome:
            content.background(HaloColor.chrome)
        case .page:
            let s = RoundedRectangle(cornerRadius: HaloRadius.page, style: .continuous)
            content.background(s.fill(HaloColor.page).overlay(s.strokeBorder(HaloColor.hairline)))
        case .panel:
            let s = RoundedRectangle(cornerRadius: HaloRadius.panel, style: .continuous)
            content.background(s.fill(HaloColor.raised)
                .overlay(s.strokeBorder(HaloColor.hairline))
                .overlay(alignment: .top) { s.inset(by: 0.5).stroke(LinearGradient(colors: [HaloColor.bevel, .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.08))) })
        case .well:
            let s = RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous)
            content.background(s.fill(HaloColor.well).overlay(s.strokeBorder(HaloColor.hairline)))
        }
    }
}

/// A 1px hairline rule. Prefer spacing; use rules only where structure needs saying.
struct HaloRule: View {
    var vertical = false
    var body: some View {
        Rectangle().fill(HaloColor.hairline)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

// MARK: - Cue mark & mode glyphs

/// The teleprompter cue arrow: a small gold wedge pointing at "your place". Marks the active script in the
/// rundown, the current line in the manuscript gutter, the next step in onboarding.
struct CueMark: View {
    var size: CGFloat = 8
    var color: Color = HaloColor.cue
    var body: some View {
        CueWedge().fill(color).frame(width: size * 0.8, height: size)
            .accessibilityHidden(true)
    }
}

private struct CueWedge: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let k = r.height * 0.12
        p.move(to: CGPoint(x: r.minX, y: r.minY + k))
        p.addQuadCurve(to: CGPoint(x: r.minX + k, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - k * 0.6, y: r.midY - k * 0.5))
        p.addQuadCurve(to: CGPoint(x: r.maxX - k * 0.6, y: r.midY + k * 0.5), control: CGPoint(x: r.maxX + k * 0.3, y: r.midY))
        p.addLine(to: CGPoint(x: r.minX + k, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - k), control: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Drawn glyphs for the two modes (instead of generic SF Symbols).
/// script: three ruled lines, the last one short. points: three bullets with short rules.
struct ModeGlyph: View {
    enum Kind { case script, points }
    var kind: Kind
    var size: CGFloat = 12

    var body: some View {
        Canvas { ctx, sz in
            let w = sz.width, h = sz.height
            let lw = max(1.1, size * 0.11)
            let ys = [h * 0.2, h * 0.5, h * 0.8]
            for (i, y) in ys.enumerated() {
                var p = Path()
                switch kind {
                case .script:
                    p.move(to: CGPoint(x: lw / 2, y: y))
                    p.addLine(to: CGPoint(x: i == 2 ? w * 0.55 : w - lw / 2, y: y))
                    ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: lw, lineCap: .round))
                case .points:
                    let d = lw * 1.9
                    ctx.fill(Path(ellipseIn: CGRect(x: 0, y: y - d / 2, width: d, height: d)), with: .foreground)
                    p.move(to: CGPoint(x: d + w * 0.16, y: y))
                    p.addLine(to: CGPoint(x: i == 1 ? w * 0.75 : w - lw / 2, y: y))
                    ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: lw, lineCap: .round))
                }
            }
        }
        .frame(width: size, height: size * 0.85)
        .accessibilityHidden(true)
    }
}

// MARK: - Meter

/// LED-ladder level meter with VU ballistics. Lit segments are ink; the top two go cue gold (healthy peak);
/// only the last one is tally red (clipping). Use for the onboarding sound check and settings mic test.
struct HaloLevelMeter: View {
    /// 0…1.
    var level: Float
    var segments = 16
    var segmentSize = CGSize(width: 5, height: 14)

    var body: some View {
        let lit = Int((Double(max(0, min(1, level))) * Double(segments)).rounded())
        HStack(spacing: 2.5) {
            ForEach(0..<segments, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                    .fill(i < lit ? color(i) : HaloColor.hairline)
                    .shadow(color: i < lit && i >= segments - 3 ? color(i).opacity(0.6) : .clear, radius: 3)
                    .frame(width: segmentSize.width, height: segmentSize.height)
            }
        }
        .padding(6)
        .haloSurface(.well)
        .animation(HaloMotion.respecting(HaloMotion.ballistics), value: lit)
        .accessibilityLabel("Input level")
        .accessibilityValue("\(Int(level * 100)) percent")
    }

    private func color(_ i: Int) -> Color {
        if i == segments - 1 { return HaloColor.tally }
        if i >= segments - 3 { return HaloColor.cue }
        return HaloColor.inkSecondary
    }
}

// MARK: - Rundown row

/// One script in the library, styled like a line on a broadcast rundown:
///  `03  Q3 product update                    4:10`
///  `    ≡ Script · 612 words                     `
struct RundownRow: View {
    var index: Int
    var title: String
    var mode: ModeGlyph.Kind
    var detail: String
    var runTime: String
    var selected = false
    var live = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            ZStack(alignment: .leading) {
                Text(String(format: "%02d", index))
                    .font(HaloType.mono(11, .medium))
                    .foregroundStyle(selected ? HaloColor.cueInk : HaloColor.inkTertiary)
                    .opacity(live ? 0 : 1)
                if live { TallyLight(isLive: true, size: 7).offset(x: 3, y: -1) }
            }
            .frame(width: 20, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(title.isEmpty ? "Untitled" : title)
                    .font(HaloType.ui(13, selected ? .semibold : .medium))
                    .foregroundStyle(title.isEmpty ? HaloColor.inkTertiary : HaloColor.ink)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    ModeGlyph(kind: mode, size: 9)
                    Text(detail).font(HaloType.ui(11))
                }
                .foregroundStyle(HaloColor.inkTertiary)
            }
            Spacer(minLength: 4)
            Text(runTime).font(HaloType.mono(11)).foregroundStyle(HaloColor.inkSecondary)
        }
        .padding(.vertical, 8).padding(.leading, 10).padding(.trailing, 10)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: HaloRadius.row, style: .continuous).fill(HaloColor.page)
                    .overlay(RoundedRectangle(cornerRadius: HaloRadius.row, style: .continuous).strokeBorder(HaloColor.hairline))
            }
        }
        .overlay(alignment: .leading) {
            if selected { CueMark(size: 8).offset(x: -6) }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Stage direction (empty states)

/// Empty states are written as stage directions: an italic serif line, a slate label, and at most one action.
/// `StageDirection(slate: "Empty stage", line: "Enter, stage left: your first script.") { Button(...) }`
struct StageDirection<Actions: View>: View {
    var slate: String
    var line: String
    var note: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: HaloSpace.m) {
            SlateLabel(slate)
            Text(line)
                .font(HaloType.display(28, italic: true)).tracking(-0.2)
                .foregroundStyle(HaloColor.ink)
                .multilineTextAlignment(.center)
            if let note {
                Text(note).haloText(.body).foregroundStyle(HaloColor.inkSecondary)
                    .multilineTextAlignment(.center).frame(maxWidth: 360).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: HaloSpace.s) { actions }.padding(.top, HaloSpace.xs)
        }
        .padding(HaloSpace.xxl)
    }
}

extension StageDirection where Actions == EmptyView {
    init(slate: String, line: String, note: String? = nil) {
        self.init(slate: slate, line: line, note: note) { EmptyView() }
    }
}

// MARK: - Countdown leader

/// Academy-leader countdown (the 3-2-1 before film rolls). Stateless: drive `number` and `progress`
/// (0…1 through the current second) from a timer. For onboarding's "You're on" and optional pre-roll.
struct CountdownLeader: View {
    var number: Int
    var progress: Double
    var size: CGFloat = 180

    var body: some View {
        ZStack {
            Circle().fill(HaloColor.page)
            // Sweep.
            SweepWedge(progress: progress).fill(HaloColor.ink.opacity(0.08))
            // Crosshair and rings.
            Path { p in
                p.move(to: CGPoint(x: size / 2, y: 0)); p.addLine(to: CGPoint(x: size / 2, y: size))
                p.move(to: CGPoint(x: 0, y: size / 2)); p.addLine(to: CGPoint(x: size, y: size / 2))
            }
            .stroke(HaloColor.ink.opacity(0.35), lineWidth: 1)
            Circle().strokeBorder(HaloColor.ink.opacity(0.6), lineWidth: 1.5).padding(size * 0.08)
            Circle().strokeBorder(HaloColor.ink.opacity(0.35), lineWidth: 1).padding(size * 0.16)
            Text("\(number)")
                .font(HaloType.display(size * 0.52))
                .foregroundStyle(HaloColor.ink)
                .contentTransition(.numericText(countsDown: true))
                .offset(y: size * 0.02)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("\(number)")
    }
}

private struct SweepWedge: Shape {
    var progress: Double
    var animatableData: Double { get { progress } set { progress = newValue } }
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY)
        p.move(to: c)
        p.addArc(center: c, radius: r.width / 2, startAngle: .degrees(-90),
                 endAngle: .degrees(-90 + 360 * max(0, min(1, progress))), clockwise: false)
        p.closeSubpath()
        return p
    }
}
