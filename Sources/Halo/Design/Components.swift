import AppKit
import SwiftUI

// Halo components. v3 ("Black Glass", DESIGN-v3.md) restyles these v2 pieces: no gold, no pills. Rules these follow (DESIGN-v2.md §4):
//   • Native first: if macOS has the control, wrap it (Toggle → .switch, menus, pickers) rather than fake it.
//   • No fake hardware: no keycaps, lamps, bezels or bevels. Shortcuts are plain "⌘↩" text.
//   • Sentence case everywhere. No uppercase, no letter-spaced labels, no mono font.
//   • Gold is light, not decoration: it appears only where your eyes should go or when you're live.
// v1 type names are kept (TallyLight, Keycap, SlateLabel, GoLiveButton, HaloSegmented, RundownRow, …) so
// existing screens compile and shift toward v2 immediately; their doc comments say what they are now.

// MARK: - Live dot (was: TallyLight)

/// v3: the live dot. Idle it is a hollow ring in tertiary ink; live it is the 6 pt tally red (#FF3B2F),
/// the only colour in Halo. Kept under the v1 name `TallyLight`.
struct TallyLight: View {
    var isLive: Bool
    var size: CGFloat = 10

    var body: some View {
        ZStack {
            Circle().strokeBorder(HaloColor.inkTertiary, lineWidth: max(1.2, size * 0.14)).opacity(isLive ? 0 : 1)
            Circle().fill(HaloColor.tally).padding(size * 0.2).opacity(isLive ? 1 : 0)
        }
        .frame(width: size, height: size)
        .shadow(color: HaloColor.tally.opacity(isLive ? 0.5 : 0), radius: isLive ? size * 0.4 : 0)
        .animation(isLive ? HaloMotion.ignite : HaloMotion.cool, value: isLive)
        .accessibilityLabel(isLive ? "Live" : "Not live")
    }
}

typealias LiveDot = TallyLight

// MARK: - Shortcut hint (was: Keycap)

/// v2: a keyboard shortcut is plain text in the secondary colour ("⌘↩"), exactly like a macOS menu.
/// No drawn keys. Kept under the v1 name `Keycap`.
struct Keycap: View {
    var keys: [String]
    var onDark = false
    init(_ keys: String..., onDark: Bool = false) { self.keys = keys; self.onDark = onDark }
    init(keys: [String], onDark: Bool = false) { self.keys = keys; self.onDark = onDark }

    var body: some View {
        Text(keys.map { $0 == "esc" ? "esc" : $0 }.joined(separator: keys.contains { $0.count > 1 } ? " " : ""))
            .font(HaloType.sf(12, .regular))
            .foregroundStyle(onDark ? Color.white.opacity(0.5) : HaloColor.inkTertiary)
            .accessibilityHidden(true)
    }
}

typealias ShortcutHint = Keycap

// MARK: - Labels and readouts

/// v2: a sentence-case caption (SF Pro Medium 11.5, secondary). The v1 uppercase tracked mono "slate" is
/// banned; prefer not labelling at all (DESIGN-v2 §3.3). Kept under the v1 name.
struct SlateLabel: View {
    var text: String
    var color: Color = HaloColor.inkSecondary
    init(_ text: String, color: Color = HaloColor.inkSecondary) { self.text = text; self.color = color }
    var body: some View { Text(Self.sentence(text)).haloText(.slate).foregroundStyle(color) }

    /// "RUN TIME" → "Run time". v1 call sites sometimes pass shouty strings.
    static func sentence(_ s: String) -> String {
        guard s == s.uppercased(), s.contains(where: \.isLetter) else { return s }
        let lower = s.lowercased()
        return lower.prefix(1).uppercased() + lower.dropFirst()
    }
}

/// A number with a quiet caption under it: `Readout("Run time", "4:07")` → **4:07** / Run time.
/// Value first (it's what you scan for), caption second, like the Weather and Fitness apps.
struct Readout: View {
    var label: String
    var value: String
    var valueColor: Color = HaloColor.ink
    init(_ label: String, _ value: String, valueColor: Color = HaloColor.ink) {
        self.label = label; self.value = value; self.valueColor = valueColor
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).haloText(.readout).foregroundStyle(valueColor)
                .contentTransition(.numericText())
            Text(SlateLabel.sentence(label)).haloText(.caption).foregroundStyle(HaloColor.inkSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Go live (the notch button)

/// The one big control, and Halo's signature object: a miniature of the notch prompter. A black capsule
/// with a halo ring on the left. Idle: ring is white, label "Go live", shortcut "⌘↩". Live: the ring lights
/// gold and glows, the label becomes the elapsed time and "Stop".
struct GoLiveButton: View {
    var isLive: Bool
    /// Elapsed seconds while live. Ignored when idle.
    var elapsed: TimeInterval = 0
    var shortcutHint = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if isLive { TallyDot() }
                if isLive {
                    Text(HaloFormat.timecode(elapsed)).font(HaloType.numeric(13, .semibold))
                        .contentTransition(.numericText())
                    Text("Stop").font(HaloType.sf(13, .medium)).foregroundStyle(HaloColor.notchInkSecondary)
                } else {
                    Text("Go live").font(HaloType.sf(13, .semibold))
                }
                if shortcutHint {
                    Text(isLive ? "⌘." : "⌘↩").font(HaloType.sf(12)).foregroundStyle(Color.white.opacity(0.42))
                }
            }
            .foregroundStyle(HaloColor.notchInk)
            .padding(.leading, 12).padding(.trailing, 16)
            .frame(height: 34)
        }
        .buttonStyle(NotchButtonStyle())
        .accessibilityLabel(isLive ? "Live. Stop" : "Go live")
    }
}

/// Black notch-glass capsule shared by Go live and any other "this talks to the prompter" button.
/// Kept also under the v1 name `ConsoleKeyStyle`.
struct NotchButtonStyle: ButtonStyle {
    var live = false
    func makeBody(configuration: Configuration) -> some View { NotchKey(configuration: configuration) }

    private struct NotchKey: View {
        let configuration: ButtonStyleConfiguration
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            let pressed = configuration.isPressed
            configuration.label
                .background {
                    Capsule().fill(HaloColor.notch)
                        .overlay(Capsule().fill(Color.white.opacity(pressed ? 0.04 : (hover ? 0.09 : 0))))
                        .overlay(Capsule().strokeBorder(HaloColor.notchEdge, lineWidth: 1))
                        .overlay(Capsule().inset(by: 0.5).stroke(LinearGradient(colors: [Color.white.opacity(0.16), .clear],
                                                                               startPoint: .top, endPoint: .center), lineWidth: 1))
                        .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.22), radius: pressed ? 1 : 4, y: pressed ? 0.5 : 2)
                }
                .scaleEffect(pressed ? 0.97 : 1)
                .opacity(enabled ? 1 : 0.4)
                .animation(pressed ? nil : HaloMotion.snap, value: pressed)
                .onHover { h in withAnimation(HaloMotion.hover) { hover = h } }
        }
    }
}

typealias ConsoleKeyStyle = NotchButtonStyle

// MARK: - Buttons

/// Halo's ordinary buttons. macOS 26 shapes: regular size is a capsule, compact is a rounded rect.
/// - primary: ink-filled (black in light, white in dark). One per view, the obvious next step.
/// - secondary: neutral fill, no border.
/// - quiet: text only (Back, Skip, Cancel).
/// - cue: halo gold fill. Only for "take me to my place" moments (rare; onboarding "Read it").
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
            let shape = RoundedRectangle(cornerRadius: compact ? HaloRadius.control - 1 : HaloRadius.control, style: .continuous)
            configuration.label
                .font(HaloType.sf(compact ? 12 : 13, kind == .primary || kind == .cue ? .semibold : .medium))
                .foregroundStyle(foreground)
                .padding(.horizontal, kind == .quiet ? 8 : (compact ? 10 : 16))
                .frame(height: compact ? 26 : 32)
                .background {
                    switch kind {
                    case .primary: shape.fill(HaloColor.ink).opacity(pressed ? 0.8 : (hover ? 0.9 : 1))
                    case .cue: shape.fill(HaloColor.halo).brightness(pressed ? -0.06 : (hover ? 0.03 : 0))
                    case .secondary: shape.fill(HaloColor.well).overlay(shape.fill(HaloColor.ink.opacity(pressed ? 0.08 : (hover ? 0.04 : 0))))
                    case .quiet: shape.fill(HaloColor.ink.opacity(pressed ? 0.08 : (hover ? 0.05 : 0)))
                    }
                }
                .contentShape(shape)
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

extension ButtonStyle where Self == NotchButtonStyle {
    static var haloNotch: NotchButtonStyle { NotchButtonStyle() }
}

// MARK: - Segmented control

/// A macOS 26-style segmented control: neutral capsule track, white (light) / grey (dark) capsule thumb that
/// slides. Optional SF Symbol per option. Same API as v1.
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
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { o in
                let on = o.value == selection
                Button {
                    withAnimation(HaloMotion.respecting(HaloMotion.snap)) { selection = o.value }
                } label: {
                    HStack(spacing: 5) {
                        if let g = o.glyph { ModeGlyph(kind: g, size: compact ? 10 : 11) }
                        Text(o.label)
                    }
                    .font(HaloType.sf(compact ? 11.5 : 12.5, on ? .semibold : .regular))
                    .foregroundStyle(on ? HaloColor.ink : HaloColor.inkSecondary)
                    .padding(.horizontal, compact ? 10 : 13)
                    .frame(height: compact ? 22 : 26)
                    .background {
                        if on {
                            Capsule().fill(scheme == .dark ? Color(white: 0.36) : .white)
                                .shadow(color: .black.opacity(scheme == .dark ? 0.3 : 0.12), radius: 1.5, y: 0.5)
                                .matchedGeometryEffect(id: "thumb", in: ns)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(HaloColor.well))
    }
}

// MARK: - Toggle

/// v2: the native macOS switch, small, with a label in Halo's body style. (v1 drew a fake hardware switch.)
/// Use: `Toggle("Show timer", isOn: $x).toggleStyle(.halo)`.
struct HaloToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: HaloSpace.m) {
            configuration.label
                .font(HaloType.sf(13))
                .foregroundStyle(HaloColor.ink)
            Spacer(minLength: HaloSpace.s)
            Toggle("", isOn: configuration.$isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
    }
}

extension ToggleStyle where Self == HaloToggleStyle {
    static var halo: HaloToggleStyle { HaloToggleStyle() }
}

// MARK: - Surfaces

enum HaloSurfaceKind {
    /// A sheet of paper on the desk: white page, page radius, soft real shadow.
    case page
    /// A grouped section (settings, report): raised fill, panel radius, no border in light mode.
    case panel
    /// A recessed well (fields, tracks).
    case well
    /// Window background. No border, no radius.
    case chrome
}

extension View {
    func haloSurface(_ kind: HaloSurfaceKind) -> some View {
        modifier(HaloSurfaceModifier(kind: kind))
    }
}

private struct HaloSurfaceModifier: ViewModifier {
    var kind: HaloSurfaceKind
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        switch kind {
        case .chrome:
            content.background(HaloColor.canvas)
        case .page:
            let s = RoundedRectangle(cornerRadius: HaloRadius.page, style: .continuous)
            let sh = HaloElevation.pageShadow(scheme)
            content.background(s.fill(HaloColor.page)
                .shadow(color: sh.color, radius: sh.radius, y: sh.y)
                .overlay(s.strokeBorder(HaloColor.hairline, lineWidth: scheme == .dark ? 1 : 0.5)))
        case .panel:
            let s = RoundedRectangle(cornerRadius: HaloRadius.panel, style: .continuous)
            content.background(s.fill(HaloColor.raised).overlay(s.strokeBorder(HaloColor.hairline, lineWidth: scheme == .dark ? 1 : 0)))
        case .well:
            let s = RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous)
            content.background(s.fill(HaloColor.well))
        }
    }
}

/// A hairline rule. Prefer spacing; use rules only where structure needs saying.
struct HaloRule: View {
    var vertical = false
    var body: some View {
        Rectangle().fill(HaloColor.hairline)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

// MARK: - Place mark & mode glyphs

/// "Your place": a short vertical halo-gold bar (a caret, not an arrow). Marks where you left off and the
/// selected row. Kept under the v1 name `CueMark`.
struct CueMark: View {
    var size: CGFloat = 8
    var color: Color = HaloColor.halo
    var body: some View {
        Capsule().fill(color).frame(width: max(2.5, size * 0.32), height: size * 1.6)
            .accessibilityHidden(true)
    }
}

/// Mode icons are SF Symbols in v2 (one icon language, the system's).
struct ModeGlyph: View {
    enum Kind {
        case script, points
        var symbol: String { self == .script ? "text.alignleft" : "list.bullet" }
    }
    var kind: Kind
    var size: CGFloat = 12

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: size, weight: .medium))
            .accessibilityHidden(true)
    }
}

// MARK: - Level meter

/// Input level: a row of round dots (like the macOS Sound settings input meter). Lit dots are ink; the top
/// two are halo gold. No red, no LED ladder. Same API as v1.
struct HaloLevelMeter: View {
    /// 0…1.
    var level: Float
    var segments = 16
    var segmentSize = CGSize(width: 5, height: 14)

    var body: some View {
        let lit = Int((Double(max(0, min(1, level))) * Double(segments)).rounded())
        let d = min(segmentSize.width, segmentSize.height)
        HStack(spacing: d * 0.6) {
            ForEach(0..<segments, id: \.self) { i in
                Capsule()
                    .fill(i < lit ? color(i) : HaloColor.hairlineStrong)
                    .frame(width: segmentSize.width, height: segmentSize.height)
            }
        }
        .animation(HaloMotion.respecting(HaloMotion.ballistics), value: lit)
        .accessibilityLabel("Input level")
        .accessibilityValue("\(Int(level * 100)) percent")
    }

    private func color(_ i: Int) -> Color {
        i >= segments - 2 ? HaloColor.halo : HaloColor.ink
    }
}

// MARK: - Script row (was: RundownRow)

/// One script in the sidebar, Notes-style: title, then "4 min · first line of the script…".
/// No numbering. Selected rows get a neutral fill; the gold caret appears only on the row that is live.
/// Kept under the v1 name `RundownRow` (`index` is ignored).
struct RundownRow: View {
    var index: Int
    var title: String
    var mode: ModeGlyph.Kind
    var detail: String
    var runTime: String
    var selected = false
    var live = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title.isEmpty ? "Untitled" : title)
                        .font(HaloType.sf(13, .semibold))
                        .foregroundStyle(title.isEmpty ? HaloColor.inkTertiary : HaloColor.ink)
                        .lineLimit(1)
                    if live { TallyLight(isLive: true, size: 8) }
                }
                HStack(spacing: 5) {
                    Text(runTime).monospacedDigit()
                    if !detail.isEmpty {
                        Text(detail).foregroundStyle(HaloColor.inkTertiary).lineLimit(1)
                    }
                }
                .font(HaloType.sf(11.5))
                .foregroundStyle(HaloColor.inkSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7).padding(.horizontal, 10)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: HaloRadius.row, style: .continuous).fill(HaloColor.ink.opacity(0.07))
            }
        }
        .contentShape(Rectangle())
    }
}

typealias ScriptRow = RundownRow

// MARK: - Empty state (was: StageDirection)

/// An empty state: one plain sentence (SF Pro Semibold 17), an optional note, at most two actions.
/// No stage-direction jokes, no slate. Kept under the v1 name; `slate` is ignored.
struct StageDirection<Actions: View>: View {
    var slate: String
    var line: String
    var note: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: HaloSpace.s) {
            Text(line)
                .font(HaloType.sf(17, .semibold))
                .foregroundStyle(HaloColor.ink)
                .multilineTextAlignment(.center)
            if let note {
                Text(note).haloText(.body).foregroundStyle(HaloColor.inkSecondary)
                    .multilineTextAlignment(.center).frame(maxWidth: 340).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: HaloSpace.s) { actions }.padding(.top, HaloSpace.s)
        }
        .padding(HaloSpace.xxl)
    }
}

extension StageDirection where Actions == EmptyView {
    init(slate: String, line: String, note: String? = nil) {
        self.init(slate: slate, line: line, note: note) { EmptyView() }
    }
}

typealias EmptyState = StageDirection

// MARK: - Countdown

/// The 3-2-1 before the prompter starts: the halo ring empties around a big number. Stateless: drive
/// `number` and `progress` (0…1 through the current second) from a timer. Same API as v1.
struct CountdownLeader: View {
    var number: Int
    var progress: Double
    var size: CGFloat = 180

    var body: some View {
        ZStack {
            Circle().stroke(HaloColor.hairlineStrong, lineWidth: size * 0.022)
            Circle().trim(from: 0, to: 1 - max(0, min(1, progress)))
                .stroke(HaloColor.halo, style: StrokeStyle(lineWidth: size * 0.03, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: HaloColor.haloGlow.opacity(0.6), radius: size * 0.04)
            Text("\(number)")
                .font(HaloType.sf(size * 0.46, .semibold, width: .expanded))
                .monospacedDigit()
                .foregroundStyle(HaloColor.ink)
                .contentTransition(.numericText(countsDown: true))
        }
        .frame(width: size, height: size)
        .accessibilityLabel("\(number)")
    }
}
