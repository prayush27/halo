import AppKit
import SwiftUI
import HaloCore

// The stage (DESIGN-v4 "Home"): the selected script typeset in the light that falls from the lens. Title 40 pt,
// one quiet line of metadata, then the first lines at 24 pt, each word as bright as it is close to the lens.
// The first word is the one you'll say first: white, with the prompter's bloom.

/// What the stage shows.
enum StageContent: Equatable {
    /// A script: its title, its numbers, its opening lines.
    case script(ScriptDocument, practised: Int)
    /// One sentence in the light (empty library, nothing matches, a file over the window).
    case message(String)

    var key: String {
        switch self {
        case .script(let d, _): d.id.uuidString
        case .message(let m): m
        }
    }
}

struct HomeStage: View {
    var content: StageContent
    /// Where the lens is, in `HomeView.space`.
    var lens: CGPoint
    /// Measure of the stage text.
    var width: CGFloat
    var onEdit: (UUID) -> Void = { _ in }

    static let textSize: CGFloat = 24
    static let lines = 6

    var body: some View {
        ZStack(alignment: .topLeading) {
            Group {
                switch content {
                case .script(let d, let practised):
                    ScriptStage(doc: d, practised: practised, lens: lens, width: width)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { onEdit(d.id) }
                        .accessibilityAction(named: "Edit") { onEdit(d.id) }
                case .message(let m):
                    MessageStage(text: m, lens: lens, width: width)
                }
            }
            .id(content.key)
            .transition(StageTransition())
            .tourAnchor(.stage) // the typeset words, not the empty room around them
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(HaloMotion.ui, value: content.key)
    }
}

/// Blur-to-sharp: the new script rises out of a 6 pt blur a beat after the old one has blurred away.
private struct StageTransition: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        let reduce = HaloMotion.reduceMotion
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .blur(radius: phase.isIdentity || reduce ? 0 : 6)
            .offset(y: reduce ? 0 : (phase == .willAppear ? 6 : (phase == .didDisappear ? -3 : 0)))
            .animation(phase == .willAppear ? HaloMotion.content : .easeOut(duration: 0.16), value: phase)
    }
}

// MARK: - A script

private struct ScriptStage: View {
    var doc: ScriptDocument
    var practised: Int
    var lens: CGPoint
    var width: CGFloat

    var body: some View {
        let stats = ScriptStats(doc, wpm: AppModel.shared.deskWPM)
        VStack(alignment: .leading, spacing: 0) {
            Text(doc.title.isEmpty ? "Untitled" : doc.title)
                .font(LightType.stageTitle)
                .tracking(-1)
                .foregroundStyle(doc.title.isEmpty ? LightColor.ink3 : LightColor.ink)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .tourObstacle() // [Tour] the tour's caption keeps off the title
            Text(Self.meta(stats, practised: practised))
                .font(LightType.secondary)
                .monospacedDigit()
                .foregroundStyle(LightColor.ink2)
                .padding(.top, 8)
            Group {
                if stats.isEmpty {
                    LitText(words: ["Nothing", "here", "yet."], lens: lens, width: width, firstLit: false)
                } else {
                    LitText(words: Self.openingWords(doc), lens: lens, width: width)
                }
            }
            .padding(.top, 40)
            .tourObstacle() // [Tour] …and the opening lines
        }
    }

    /// "1:20 · 212 words · practised 3 times". Talking points: "6 points · practised once".
    static func meta(_ s: ScriptStats, practised: Int) -> String {
        var parts: [String] = []
        if s.isEmpty { parts.append(s.mode == .points ? "No points yet" : "Empty") }
        else if s.mode == .points { parts.append(s.runTime) }
        else { parts += [s.runTime, s.detail] }
        switch practised {
        case 0: break
        case 1: parts.append("practised once")
        case 2: parts.append("practised twice")
        default: parts.append("practised \(practised) times")
        }
        return parts.joined(separator: " · ")
    }

    /// Enough words for the stage, paragraph breaks kept ("\n" ends a line). Talking points: one per line.
    static func openingWords(_ d: ScriptDocument) -> [String] {
        if d.mode == .points {
            return Array(d.points.prefix(HomeStage.lines).map { $0.split(separator: " ").map(String.init) }
                .joined(separator: ["\n"]))
        }
        var out: [String] = []
        var para: Int?
        for w in TextNormalizer.tokenize(d.body).prefix(90) {
            if let p = para, p != w.paragraph { out.append("\n") }
            para = w.paragraph
            out.append(w.display)
        }
        return out
    }
}

// MARK: - One sentence

private struct MessageStage: View {
    var text: String
    var lens: CGPoint
    var width: CGFloat
    var body: some View {
        LitText(words: text.split(separator: " ").map(String.init), lens: lens, width: width)
            .padding(.top, 72)
    }
}

// MARK: - Text in the light

/// Lines of prompter type lit by the lens: each point of the text is as bright as it is near the lens (a
/// radial falloff measured from the lens itself, so a long first line dims toward its far end too). The first
/// word is the white "now" word with the prompter's bloom.
struct LitText: View {
    var words: [String]
    var lens: CGPoint
    var width: CGFloat
    var size: CGFloat = HomeStage.textSize
    var maxLines = HomeStage.lines
    var firstLit = true

    @State private var frame: CGRect = .zero

    var body: some View {
        let lines = PrompterText.wrap(words, size: size, width: width)
        let shown = Array(lines.prefix(maxLines))
        let block = VStack(alignment: .leading, spacing: HaloFont.prompterLineSpacing(size)) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, line in
                Text(line.map { words[$0] }.joined(separator: " "))
                    .font(HaloFont.prompter(size))
                    .tracking(HaloFont.prompterTracking)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .frame(width: width, alignment: .topLeading)

        Rectangle()
            .fill(light)
            .mask(alignment: .topLeading) { block }
            .overlay(alignment: .topLeading) {
                if firstLit, let i = shown.first?.first {
                    Text(words[i])
                        .font(HaloFont.prompter(size))
                        .tracking(HaloFont.prompterTracking)
                        .foregroundStyle(HaloColor.wordNow)
                        .fixedSize()
                        .haloBloom(6, on: !HaloMotion.reduceMotion)
                }
            }
            .frame(width: width, height: PrompterText.height(lines: max(1, shown.count), size: size), alignment: .topLeading)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(HomeView.space)) } action: { frame = $0 }
            .accessibilityElement()
            .accessibilityLabel(words.filter { $0 != "\n" }.joined(separator: " "))
    }

    /// The falloff, in points from the lens: full white near it, dimming to a floor that still reads.
    private var light: RadialGradient {
        let r: CGFloat = 660
        let w = max(frame.width, 1), h = max(frame.height, 1)
        let c = UnitPoint(x: (lens.x - frame.minX) / w, y: (lens.y - frame.minY) / h)
        let stops: [(CGFloat, Double)] = [(0, 1), (200, 0.95), (260, 0.82), (320, 0.62), (380, 0.42), (440, 0.28), (520, 0.18), (660, 0.1)]
        return RadialGradient(stops: stops.map { .init(color: Color.white.opacity($0.1), location: $0.0 / r) },
                              center: c, startRadius: 0, endRadius: r)
    }
}
