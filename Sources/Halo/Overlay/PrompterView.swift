import SwiftUI
import HaloCore

/// The prompter that hangs under the camera.
struct PrompterView: View {
    @EnvironmentObject var model: AppModel
    @State private var hovering = false

    var body: some View {
        let s = model.settings
        ZStack(alignment: .top) {
            NotchShape(cornerRadius: 18)
                .fill(Color.black.opacity(s.backgroundOpacity))
            VStack(spacing: 0) {
                Color.clear.frame(height: max(model.notchHeight, 6))
                Group {
                    if model.liveDocument?.mode == .points {
                        PointsPrompter()
                    } else {
                        ScriptPrompter()
                    }
                }
                .scaleEffect(x: s.mirror ? -1 : 1, y: 1)
                .padding(.horizontal, 22)
                .padding(.bottom, 10)
            }
            if hovering { ControlStrip().padding(.top, max(model.notchHeight, 6) + 2).transition(.opacity) }
        }
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
    }
}

/// Script mode: spoken words dim, the next word glows, upcoming text is bright. The current sentence stays
/// near the top so your eyes barely move.
struct ScriptPrompter: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let s = model.settings
        let sentences = Dictionary(grouping: model.words.indices, by: { model.words[$0].sentence })
            .sorted { $0.key < $1.key }
        let currentSentence = model.position < model.words.count ? model.words[model.position].sentence : (sentences.last?.key ?? 0)
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: s.fontSize * 0.35) {
                    ForEach(sentences, id: \.key) { sentence, idxs in
                        Text(attributed(idxs))
                            .font(.system(size: s.fontSize, weight: .semibold, design: .rounded))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(sentence)
                            .onTapGesture { if let first = idxs.first { model.jump(toWord: first) } }
                    }
                    Color.clear.frame(height: s.fontSize * CGFloat(s.visibleLines))
                }
            }
            .onChange(of: currentSentence) { _, new in
                withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(new, anchor: .top) }
            }
        }
    }

    private func attributed(_ idxs: [Int]) -> AttributedString {
        var out = AttributedString()
        for (n, i) in idxs.enumerated() {
            var w = AttributedString(model.words[i].display + (n == idxs.count - 1 ? "" : " "))
            if i < model.position {
                w.foregroundColor = .white.opacity(0.35)
            } else if i == model.position {
                w.foregroundColor = Color(red: 1.0, green: 0.84, blue: 0.35)
            } else {
                w.foregroundColor = .white
            }
            out += w
        }
        return out
    }
}

/// Points mode: the current point is big; covered points check off; skipped points stay amber.
struct PointsPrompter: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let s = model.settings
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(model.pointStates) { p in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: icon(p.status))
                                .foregroundStyle(color(p.status))
                            Text(p.text)
                                .font(.system(size: p.status == .current ? s.fontSize : s.fontSize * 0.72,
                                              weight: p.status == .current ? .semibold : .regular, design: .rounded))
                                .foregroundStyle(p.status == .covered ? .white.opacity(0.35) : .white)
                                .strikethrough(p.status == .covered, color: .white.opacity(0.3))
                        }
                        .id(p.id)
                        .contentShape(Rectangle())
                        .onTapGesture { p.status == .covered ? model.focusPoint(p.id) : model.markPoint(p.id) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: model.pointStates.first { $0.status == .current }?.id) { _, id in
                if let id { withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(id, anchor: .top) } }
            }
        }
    }

    private func icon(_ s: PointStatus) -> String {
        switch s {
        case .covered: "checkmark.circle.fill"
        case .current: "circle.inset.filled"
        case .skipped: "exclamationmark.circle"
        case .upcoming: "circle"
        }
    }

    private func color(_ s: PointStatus) -> Color {
        switch s {
        case .covered: .green.opacity(0.7)
        case .current: Color(red: 1.0, green: 0.84, blue: 0.35)
        case .skipped: .orange
        case .upcoming: .white.opacity(0.4)
        }
    }
}

/// Small controls shown on hover.
struct ControlStrip: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 14) {
            Button { model.togglePause() } label: { Image(systemName: model.isPaused ? "play.fill" : "pause.fill") }
            Button { model.stepSentence(-1) } label: { Image(systemName: "backward.fill") }
            Button { model.stepSentence(1) } label: { Image(systemName: "forward.fill") }
            Button { model.restart() } label: { Image(systemName: "arrow.counterclockwise") }
            if model.settings.showTimer {
                Text(Duration.seconds(model.elapsed).formatted(.time(pattern: .minuteSecond)))
                    .monospacedDigit()
            }
            Circle().fill(model.isSpeaking ? Color.green : Color.white.opacity(0.25)).frame(width: 7, height: 7)
            Button { model.stop() } label: { Image(systemName: "xmark") }
        }
        .buttonStyle(.plain)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(Capsule().fill(.black.opacity(0.85)))
        .overlay(Capsule().stroke(.white.opacity(0.15)))
    }
}

/// Flat top (flush with the screen edge / notch), rounded bottom corners, with small concave "shoulders"
/// at the top so it reads as part of the notch.
struct NotchShape: Shape {
    var cornerRadius: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = cornerRadius
        let sh: CGFloat = 8
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + sh, y: r.minY + sh), control: CGPoint(x: r.minX + sh, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + sh, y: r.maxY - c))
        p.addQuadCurve(to: CGPoint(x: r.minX + sh + c, y: r.maxY), control: CGPoint(x: r.minX + sh, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - sh - c, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - sh, y: r.maxY - c), control: CGPoint(x: r.maxX - sh, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - sh, y: r.minY + sh))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - sh, y: r.minY))
        p.closeSubpath()
        return p
    }
}
