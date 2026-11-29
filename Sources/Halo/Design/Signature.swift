import AppKit
import SwiftUI

// Halo's signature object (DESIGN-v3): the black notch, and the spoken word drawn in white light on it.
//   NotchReplica    a 1:1 replica of the notch hanging from the top edge of a window. Home, editor, settings.
//   PrompterText    script words exactly as the live prompter draws them: read / ahead / now (+ bloom).
//   TallyDot        the 6 pt red dot. The only colour in Halo, and only while live.
//   HaloRing        v2's ring, kept for older surfaces. It is white light now, never gold.

// MARK: - Notch replica

/// The notch, flush with the top of its container: concave shoulders, continuous bottom corners, pure black
/// in both appearances. `size` includes the shoulders. Content is laid out in the body (inside the shoulders).
struct NotchReplica<Content: View>: View {
    var size: CGSize = NotchMetrics.collapsed
    var shoulder: CGFloat = NotchMetrics.shoulder
    var bottomRadius: CGFloat? = nil
    @ViewBuilder var content: Content

    var body: some View {
        let r = bottomRadius ?? NotchMetrics.radius(for: size.height)
        ZStack(alignment: .top) {
            NotchShape(shoulder: shoulder, bottomRadius: r).fill(HaloColor.glass)
                .overlay(NotchShape(shoulder: shoulder, bottomRadius: r).stroke(HaloColor.notchEdge, lineWidth: 1).mask(Rectangle().padding(.top, 2)))
            content.padding(.horizontal, shoulder)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
    }
}

extension NotchReplica where Content == EmptyView {
    init(size: CGSize = NotchMetrics.collapsed, shoulder: CGFloat = NotchMetrics.shoulder, bottomRadius: CGFloat? = nil) {
        self.init(size: size, shoulder: shoulder, bottomRadius: bottomRadius) { EmptyView() }
    }
}

/// Geometry shared by every notch replica.
enum NotchMetrics {
    /// Collapsed: about the size of a MacBook notch, shoulders included.
    static let collapsed = CGSize(width: 200, height: 34)
    static let shoulder: CGFloat = 8
    /// Bottom corner radius for a replica of this height (the real notch's ratio when small, 24 when open).
    static func radius(for height: CGFloat) -> CGFloat { min(24, max(10, height * 0.36)) }
}

/// The 6 pt live dot (#FF3B2F). Lit only while live.
struct TallyDot: View {
    var size: CGFloat = 6
    var body: some View {
        Circle().fill(HaloColor.tally)
            .frame(width: size, height: size)
            .shadow(color: HaloColor.tally.opacity(0.6), radius: size * 0.6)
            .accessibilityLabel("Live")
    }
}

// MARK: - Prompter text

/// Words laid out the way the notch prompter lays them out (SF Pro Display Medium, tracking −0.4, 1.18
/// line height), wrapped to `width`, with three levels of white: read (28%), ahead (62%), now (100% + a soft
/// bloom). The highlight moves by luminance only. Draw it on black.
struct PrompterText: View {
    var words: [String]
    /// Index of the word being spoken. Words before it are read. Pass nil for "all ahead".
    var now: Int? = 0
    var size: CGFloat = 26
    var width: CGFloat
    var maxLines = 2

    var body: some View {
        let lines = PrompterText.wrap(words, size: size, width: width)
        let first = firstLine(lines)
        VStack(alignment: .leading, spacing: HaloFont.prompterLineSpacing(size)) {
            ForEach(Array(lines.dropFirst(first).prefix(maxLines).enumerated()), id: \.offset) { _, line in
                HStack(spacing: 0) {
                    ForEach(line, id: \.self) { i in
                        Text(words[i] + (i == line.last ? "" : " "))
                            .font(HaloFont.prompter(size))
                            .tracking(HaloFont.prompterTracking)
                            .foregroundStyle(color(i))
                            .haloBloom(6, on: i == now && !HaloMotion.reduceMotion)
                    }
                }
                .lineLimit(1)
                .fixedSize()
            }
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement()
        .accessibilityLabel(words.joined(separator: " "))
    }

    private func color(_ i: Int) -> Color {
        guard let now else { return HaloColor.wordAhead }
        return i < now ? HaloColor.wordRead : (i == now ? HaloColor.wordNow : HaloColor.wordAhead)
    }

    /// Keep the current word on the first visible line.
    private func firstLine(_ lines: [[Int]]) -> Int {
        guard let now else { return 0 }
        return lines.firstIndex { $0.contains(now) } ?? 0
    }

    /// Greedy wrap by measured width (tracking included). Returns word indices per line. A word that is
    /// exactly "\n" ends the line.
    static func wrap(_ words: [String], size: CGFloat, width: CGFloat) -> [[Int]] {
        let attrs: [NSAttributedString.Key: Any] = [.font: HaloFont.nsPrompter(size), .kern: HaloFont.prompterTracking]
        func w(_ s: String) -> CGFloat { ceil(NSAttributedString(string: s, attributes: attrs).size().width) }
        let space = w(" ")
        var lines: [[Int]] = [], cur: [Int] = [], x: CGFloat = 0
        for (i, word) in words.enumerated() {
            // A lone "\n" forces a line break (talking points: one point per line).
            if word == "\n" {
                if !cur.isEmpty { lines.append(cur); cur = []; x = 0 }
                continue
            }
            let ww = w(word)
            if !cur.isEmpty, x + space + ww > width { lines.append(cur); cur = []; x = 0 }
            x += (cur.isEmpty ? 0 : space) + ww
            cur.append(i)
        }
        if !cur.isEmpty { lines.append(cur) }
        return lines
    }

    /// Width of `words` set on one line, measured exactly the way `wrap` measures them.
    static func naturalWidth(_ words: [String], size: CGFloat) -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [.font: HaloFont.nsPrompter(size), .kern: HaloFont.prompterTracking]
        func w(_ s: String) -> CGFloat { ceil(NSAttributedString(string: s, attributes: attrs).size().width) }
        let real = words.filter { $0 != "\n" }
        return real.map(w).reduce(0, +) + CGFloat(max(0, real.count - 1)) * w(" ")
    }

    /// Height of `lines` lines at `size`.
    static func height(lines: Int, size: CGFloat = 26) -> CGFloat {
        let f = HaloFont.nsPrompter(size)
        let natural = ceil(f.ascender - f.descender + f.leading)
        return CGFloat(lines) * natural + CGFloat(max(0, lines - 1)) * HaloFont.prompterLineSpacing(size)
    }
}

// MARK: - Ring (v2, kept for older surfaces)

/// A ring of light. v3: white light, never gold. `progress` (0…1) draws it clockwise from 12 o'clock.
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
                Circle().fill(RadialGradient(colors: [Color(white: 0.2), .black],
                                             center: UnitPoint(x: 0.38, y: 0.34), startRadius: 0, endRadius: size * 0.2))
                    .frame(width: size * 0.34, height: size * 0.34)
            }
            Circle()
                .trim(from: 0, to: max(0.0001, min(1, progress)))
                .stroke(lit ? AnyShapeStyle(Self.gold) : AnyShapeStyle(idle),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(lineWidth / 2)
                .shadow(color: HaloColor.haloGlow.opacity(lit ? 0.6 * glow : 0), radius: lit ? max(1.5, size * 0.12) : 0)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// The lit stroke. Name kept from v2; it is white light now.
    static let gold = AngularGradient(colors: [.white, Color(white: 0.86), .white, Color(white: 0.9), .white], center: .center)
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
