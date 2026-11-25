import AppKit
import SwiftUI

// Halo's signature objects (DESIGN-v2 §5): the ring, the notch, the page.
//   HaloRing        a ring of light around the camera. The app mark, the Go live glyph, the launch.
//   WindowNotch     every Halo window has a small black notch hanging from the top-centre of its frame —
//                   the prompter in miniature. On Home it is the doorway to "Go live".
//   MiniPrompter    the black notch prompter, drawn statically (for Home, onboarding, launch frames).
//   ScriptPage      a script as a sheet of paper: its first lines set in New York. Used for every thumbnail.

// MARK: - Ring

/// A ring of light. `lit` = halo gold with bloom; unlit = white (on the notch) or ink (on paper).
/// `progress` (0…1) draws the ring clockwise from 12 o'clock (launch animation, countdown).
struct HaloRing: View {
    var lit = true
    var size: CGFloat = 16
    var lineWidth: CGFloat = 2
    var progress: Double = 1
    /// Colour when not lit. Defaults to white because the ring usually sits on the notch.
    var idle: Color = .white
    /// Draw the camera lens in the middle (the mark / launch).
    var lens = false
    var glow: Double = 1

    var body: some View {
        ZStack {
            if lens {
                Circle().fill(RadialGradient(colors: [Color(red: 0.16, green: 0.18, blue: 0.26), .black],
                                             center: UnitPoint(x: 0.38, y: 0.34), startRadius: 0, endRadius: size * 0.2))
                    .frame(width: size * 0.34, height: size * 0.34)
                    .overlay(Circle().fill(Color.white.opacity(0.5)).frame(width: size * 0.06, height: size * 0.06)
                        .offset(x: -size * 0.05, y: -size * 0.05))
            }
            Circle()
                .trim(from: 0, to: max(0.0001, min(1, progress)))
                .stroke(lit ? AnyShapeStyle(Self.gold) : AnyShapeStyle(idle),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(lineWidth / 2)
                .shadow(color: HaloColor.haloGlow.opacity(lit ? 0.9 * glow : 0), radius: lit ? max(1.5, size * 0.12) : 0)
                .shadow(color: HaloColor.haloGlow.opacity(lit ? 0.45 * glow : 0), radius: lit ? size * 0.45 : 0)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// Slightly varied gold around the ring so it reads as light, not a flat stroke.
    static let gold = AngularGradient(colors: [Color(red: 1, green: 0.86, blue: 0.52), Color(red: 1, green: 0.74, blue: 0.24),
                                               Color(red: 1, green: 0.93, blue: 0.70), Color(red: 1, green: 0.76, blue: 0.28),
                                               Color(red: 1, green: 0.86, blue: 0.52)], center: .center)
}

// MARK: - Window notch

/// The small black notch at the top-centre of a Halo window. Flush with the window's top edge, with the
/// same concave shoulders as the real prompter. Optionally carries the ring (lit when live) and a line of
/// text (hover preview / live).
struct WindowNotch<Content: View>: View {
    var width: CGFloat = 132
    var height: CGFloat = 26
    var lit = false
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            NotchShape(shoulder: 7, bottomRadius: height * 0.42)
                .fill(HaloColor.notch)
                .overlay(NotchShape(shoulder: 7, bottomRadius: height * 0.42).stroke(HaloColor.notchEdge, lineWidth: 1))
            content.padding(.horizontal, 7 + 10).padding(.bottom, 1)
        }
        .frame(width: width, height: height)
        .shadow(color: HaloColor.haloGlow.opacity(lit ? 0.35 : 0), radius: 10, y: 3)
    }
}

extension WindowNotch where Content == HaloRing {
    init(width: CGFloat = 132, height: CGFloat = 26, lit: Bool = false) {
        self.init(width: width, height: height, lit: lit) { HaloRing(lit: lit, size: 11, lineWidth: 1.8, idle: .white.opacity(0.75)) }
    }
}

// MARK: - Mini prompter

/// A static rendering of the notch prompter: black notch body, script lines in white, the word being read in
/// halo gold, words already read dimmed. `lines` is an array of lines; `reading` = (line, word) index.
struct MiniPrompter: View {
    var lines: [String]
    var reading: (line: Int, word: Int) = (0, 0)
    var width: CGFloat = 420
    var fontSize: CGFloat = 17
    var shoulder: CGFloat = 12
    var showChrome = true
    var elapsed: String? = "1:12"
    var status = "Following your voice"
    var lit = true

    var body: some View {
        VStack(alignment: .leading, spacing: fontSize * 0.42) {
            Spacer().frame(height: fontSize * 1.3)
            ForEach(Array(lines.enumerated()), id: \.offset) { li, line in
                lineView(li, line)
            }
            if showChrome {
                HStack(spacing: 7) {
                    HaloRing(lit: lit, size: 9, lineWidth: 1.6, idle: .white.opacity(0.6), glow: 0.6)
                    if let elapsed {
                        Text(elapsed).font(HaloType.numeric(10.5, .medium)).foregroundStyle(Color.white.opacity(0.5))
                    }
                    Spacer()
                    Text(status).font(HaloType.sf(10.5)).foregroundStyle(Color.white.opacity(0.42))
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, shoulder + 20)
        .padding(.bottom, 14)
        .frame(width: width, alignment: .leading)
        .background(NotchShape(shoulder: shoulder, bottomRadius: 22).fill(Color.black))
    }

    private func lineView(_ li: Int, _ line: String) -> some View {
        let words = line.split(separator: " ").map(String.init)
        var t = Text("")
        for (wi, w) in words.enumerated() {
            let past = li < reading.line || (li == reading.line && wi < reading.word)
            let now = li == reading.line && wi == reading.word
            let piece = Text(w + (wi < words.count - 1 ? " " : ""))
                .foregroundColor(now ? Color(red: 1, green: 0.80, blue: 0.42) : Color.white.opacity(past ? 0.38 : (li > reading.line ? 0.72 : 0.95)))
            t = t + piece
        }
        return t.font(HaloType.sf(fontSize, .semibold)).lineLimit(1)
    }
}

// MARK: - Script page

/// A script as a sheet of paper: first lines in New York with a little hierarchy, used for Home tiles and
/// the "continue" card. Talking points render as bullets. `leftOff` puts a gold caret + wash on that line.
struct ScriptPage: View {
    var lines: [String]
    var points = false
    var leftOff: Int? = nil
    var size: CGFloat = 12.5
    var padding: CGFloat = 16

    var body: some View {
        // Color.clear takes exactly the proposed size; the text hangs from its top and is clipped by the sheet.
        Color.clear
            .overlay(alignment: .topLeading) { text }
            .clipped()
            .overlay(alignment: .bottom) {
                // Text runs off the bottom of the sheet: fade it, like a page cut by the edge of the card.
                LinearGradient(colors: [HaloColor.page.opacity(0), HaloColor.page], startPoint: .top, endPoint: .bottom)
                    .frame(height: 28)
            }
            .clipShape(RoundedRectangle(cornerRadius: HaloRadius.page, style: .continuous))
            .haloSurface(.page)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: size * 0.55) {
            ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                HStack(alignment: .firstTextBaseline, spacing: size * 0.5) {
                    if points {
                        Circle().fill(HaloColor.inkTertiary).frame(width: size * 0.32, height: size * 0.32)
                            .alignmentGuide(.firstTextBaseline) { d in d[.bottom] + size * 0.28 }
                    }
                    Text(l)
                        .font(l.hasPrefix("[") ? HaloType.serif(size, italic: true) : HaloType.serif(size))
                        .foregroundStyle(l.hasPrefix("[") ? HaloColor.inkTertiary : HaloColor.ink.opacity(0.88))
                        .lineSpacing(size * 0.22)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, leftOff == i ? 2 : 0)
                .background(alignment: .leading) {
                    if leftOff == i {
                        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(HaloColor.haloWash)
                            .padding(.leading, -6).padding(.trailing, -4)
                    }
                }
                .overlay(alignment: .leading) {
                    if leftOff == i { CueMark(size: size * 0.8).offset(x: -padding * 0.62) }
                }
            }
        }
        .padding(padding)
    }
}

/// A blank sheet used as a "New …" tile (the Pages/Keynote "Blank" template idiom, not a feature card).
struct BlankPage: View {
    enum Kind { case script, points }
    var kind: Kind

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if kind == .script {
                HStack(spacing: 0) {
                    Capsule().fill(HaloColor.ink).frame(width: 1.5, height: 15)
                    Text(" Start typing").font(HaloType.serif(12.5)).foregroundStyle(HaloColor.inkTertiary)
                }
            } else {
                ForEach(0..<3, id: \.self) { i in
                    HStack(spacing: 7) {
                        Circle().fill(HaloColor.hairlineStrong).frame(width: 4, height: 4)
                        Capsule().fill(HaloColor.hairline).frame(width: [92, 70, 104][i], height: 5)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .haloSurface(.page)
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "plus")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(HaloColor.inkSecondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(HaloColor.well))
                .padding(10)
        }
    }
}

/// A tile under a page: title (SF Semibold 13) and one line of metadata (SF 11.5 secondary).
struct PageCaption: View {
    var title: String
    var meta: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(HaloType.sf(13, .semibold)).foregroundStyle(HaloColor.ink).lineLimit(1)
            Text(meta).font(HaloType.sf(11.5)).foregroundStyle(HaloColor.inkSecondary).lineLimit(1).monospacedDigit()
        }
    }
}

// MARK: - Glass

extension View {
    /// Liquid Glass for a floating control (toolbar button group, notch popover). Navigation layer only —
    /// never on content, never glass on glass (WWDC25 "Meet Liquid Glass").
    func haloGlass<S: Shape>(in shape: S, interactive: Bool = true) -> some View {
        modifier(HaloGlassModifier(shape: shape, interactive: interactive))
    }
}

private struct HaloSnapshotKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True while rendering design snapshots: `cacheDisplay` can't capture Liquid Glass (it samples the
    /// window server), so snapshots draw a static approximation instead.
    var haloSnapshot: Bool {
        get { self[HaloSnapshotKey.self] }
        set { self[HaloSnapshotKey.self] = newValue }
    }
}

private struct HaloGlassModifier<S: Shape>: ViewModifier {
    var shape: S
    var interactive: Bool
    @Environment(\.haloSnapshot) private var snapshot
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        if snapshot {
            content.background {
                shape.fill(scheme == .dark ? Color(white: 0.22).opacity(0.78) : Color.white.opacity(0.80))
                    .overlay(shape.stroke(LinearGradient(colors: [Color.white.opacity(scheme == .dark ? 0.22 : 0.95), Color.white.opacity(scheme == .dark ? 0.04 : 0.3)],
                                                         startPoint: .top, endPoint: .bottom), lineWidth: 1))
                    .overlay(shape.stroke(Color.black.opacity(scheme == .dark ? 0.35 : 0.06), lineWidth: 0.5))
                    .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.08), radius: 6, y: 2)
            }
        } else {
            content.glassEffect(Glass.regular.interactive(interactive), in: shape)
        }
    }
}

/// A toolbar icon button on glass: `GlassIconButton(symbol: "chevron.left") { … }`.
struct GlassIconButton: View {
    var symbol: String
    var size: CGFloat = 32
    var action: () -> Void = {}
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                .foregroundStyle(HaloColor.ink)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .haloGlass(in: Circle())
    }
}

// MARK: - Status

/// One quiet status item: SF Symbol + plain sentence. `ok` tints the symbol green; otherwise secondary.
struct StatusItem: View {
    var symbol: String
    var text: String
    var ok = false
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(ok ? HaloColor.covered : HaloColor.inkSecondary)
            Text(text).font(HaloType.sf(12)).foregroundStyle(HaloColor.inkSecondary)
        }
    }
}
