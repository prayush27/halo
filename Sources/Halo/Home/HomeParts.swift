import AppKit
import SwiftUI
import HaloCore

// Pieces of the main window (DESIGN-v3 "Home"): the window notch, a script row, titlebar buttons, the undo
// toast, the drag strip.

// MARK: - Window notch

/// What the window notch is showing.
enum WindowNotchState: Equatable {
    /// The bare notch (editor, or nothing selected).
    case closed
    /// The selected script's next words, exactly as they'll look live.
    case preview(id: UUID, words: [String], now: Int?)
    /// One plain sentence in white (empty library, a file being dragged over the window).
    case message(String)
    /// A session is running.
    case live
}

/// The 1:1 replica of the notch at the top centre of the main window. It springs open (notch spring) into a
/// preview of the selected script; its text arrives 70 ms after the shape settles. Click it (or ⌘↩) to go
/// live; while live it carries the tally dot and the elapsed time, and a click stops.
struct WindowNotch: View {
    var state: WindowNotchState
    /// Width of the open notch, shoulders included (the list column + both shoulders).
    var openWidth: CGFloat
    var enabled = true
    var action: () -> Void = {}

    @State private var hover = false
    @State private var pressed = false

    /// The live prompter's own size, so the preview really is what you'll see under the camera.
    @MainActor static var textSize: CGFloat { min(30, max(16, AppModel.shared.settings.fontSize)) }
    static let band: CGFloat = NotchMetrics.collapsed.height
    static let textInset: CGFloat = 20
    static let bottomInset: CGFloat = 16
    /// Open width for a list column: the live prompter's width, never wider than the column.
    @MainActor static func openWidth(column: CGFloat) -> CGFloat {
        min(column, max(NotchMetrics.collapsed.width + 150, AppModel.shared.settings.width)) + 2 * NotchMetrics.shoulder
    }

    var body: some View {
        let size = Self.size(for: state, openWidth: openWidth, hover: hover && enabled)
        let r = NotchMetrics.radius(for: size.height)
        let shape = NotchShape(shoulder: NotchMetrics.shoulder, bottomRadius: r)
        ZStack(alignment: .top) {
            shape.fill(HaloColor.glass)
            content(width: size.width)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(shape)
        // The edge separates black from a near-black window; it stops short of the top, where the real notch
        // meets the bezel.
        .overlay(shape.stroke(HaloColor.notchEdge, lineWidth: 1).mask(Rectangle().padding(.top, 2)))
        .scaleEffect(pressed ? 0.97 : 1, anchor: .top)
        .contentShape(shape)
        .animation(HaloMotion.notch, value: size)
        .onHover { h in hover = h }
        .simultaneousGesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard enabled, !pressed else { return }
                withAnimation(.easeOut(duration: 0.08)) { pressed = true }
            }
            .onEnded { v in
                withAnimation(HaloMotion.notch) { pressed = false }
                guard enabled, abs(v.translation.width) < 8, abs(v.translation.height) < 8 else { return }
                action()
            })
        .frame(width: max(openWidth, NotchMetrics.collapsed.width), alignment: .top)
        .help(help)
        .accessibilityElement()
        .accessibilityLabel(state == .live ? "Stop" : "Go live")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if enabled { action() } }
    }

    private var help: String {
        guard enabled else { return "" }
        return state == .live ? "Stop (⌘.)" : "Go live (⌘↩)"
    }

    @ViewBuilder
    private func content(width: CGFloat) -> some View {
        let textWidth = width - 2 * NotchMetrics.shoulder - 2 * Self.textInset
        switch state {
        case .closed:
            EmptyView()
        case .preview(let id, let words, let now):
            PrompterText(words: words, now: now, size: Self.textSize, width: textWidth, maxLines: 2)
                .padding(.top, Self.band)
                .id(id)
                .transition(.haloRise)
        case .message(let text):
            PrompterText(words: text.split(separator: " ").map(String.init), now: 0, size: Self.textSize,
                         width: textWidth, maxLines: 2)
                .padding(.top, Self.band)
                .id(text)
                .transition(.haloRise)
        case .live:
            LiveNotchStatus()
                .frame(width: width - 2 * NotchMetrics.shoulder)
                .transition(.haloRise)
        }
    }

    @MainActor static func size(for state: WindowNotchState, openWidth: CGFloat, hover: Bool) -> CGSize {
        let textWidth = openWidth - 2 * NotchMetrics.shoulder - 2 * textInset
        switch state {
        case .closed, .live:
            let c = NotchMetrics.collapsed
            return hover ? CGSize(width: c.width + 12, height: c.height + 3) : c
        case .preview(_, let words, let now):
            let lines = PrompterText.wrap(words, size: textSize, width: textWidth)
            let first = now.flatMap { n in lines.firstIndex { $0.contains(n) } } ?? 0
            let shown = max(1, min(2, lines.count - first))
            return CGSize(width: openWidth, height: band + PrompterText.height(lines: shown, size: textSize) + bottomInset)
        case .message(let text):
            // A sentence: the notch opens just wide enough for it (never wider than the list).
            let natural = PrompterText.naturalWidth(text.split(separator: " ").map(String.init), size: textSize) + 2
            // One sentence may open wider than the prompter so it sits on one line (no orphaned last word).
            let width = min(openWidth * 1.6, natural + 2 * textInset + 2 * NotchMetrics.shoulder)
            let w = width - 2 * NotchMetrics.shoulder - 2 * textInset
            let lines = PrompterText.wrap(text.split(separator: " ").map(String.init), size: textSize, width: w)
            return CGSize(width: width, height: band + PrompterText.height(lines: min(2, lines.count), size: textSize) + bottomInset)
        }
    }
}

/// Tally dot at the left shoulder, elapsed time at the right. Observes the model only here, so the ticking
/// clock never re-renders the window.
private struct LiveNotchStatus: View {
    @ObservedObject private var model = AppModel.shared
    var body: some View {
        HStack {
            TallyDot()
            Spacer()
            Text(HaloFormat.timecode(model.elapsed))
                .font(HaloType.numeric(12, .medium))
                .foregroundStyle(HaloColor.notchInk2)
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 16)
        .frame(height: NotchMetrics.collapsed.height)
    }
}

// MARK: - Script row

/// One script in the list: title (15 Semibold) and first line (12, ink2) on the left, duration (13, tabular,
/// ink2) on the right. 56 pt tall. Hover and selection are fills, radius 8 continuous; no separators.
struct ScriptListRow: View {
    var title: String
    var firstLine: String
    var duration: String
    var selected: Bool
    var live = false
    /// Practice on camera with this script. Offered as a quiet text action while the pointer is on the row.
    var practice: (() -> Void)? = nil

    @State private var hover = false

    static let height: CGFloat = 56
    /// Text inset inside the row; the notch's text uses the same inset, so the two left edges line up.
    static let inset: CGFloat = 20

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title.isEmpty ? "Untitled" : title)
                    .font(HaloFont.rowTitle)
                    .foregroundStyle(title.isEmpty ? HaloColor.ink3 : HaloColor.ink)
                    .lineLimit(1)
                if !firstLine.isEmpty {
                    Text(firstLine)
                        .font(HaloFont.secondary)
                        .foregroundStyle(HaloColor.ink2)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if live { TallyDot() }
            Text(duration)
                .font(HaloFont.duration)
                .foregroundStyle(HaloColor.ink2)
        }
        .padding(.horizontal, Self.inset)
        .frame(height: Self.height)
        .overlay(alignment: .trailing) { if let practice, hover { practiceAction(practice) } }
        .background {
            RoundedRectangle(cornerRadius: HaloRadius.row, style: .continuous)
                .fill(selected ? HaloColor.selected : (hover ? HaloColor.hover : Color.clear))
        }
        .contentShape(RoundedRectangle(cornerRadius: HaloRadius.row, style: .continuous))
        .onHover { hover = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    /// "Practice", left of the duration, over the end of the first line (which fades out under it). Hover only,
    /// so the list itself stays titles and durations.
    private func practiceAction(_ action: @escaping () -> Void) -> some View {
        let fill = ZStack { HaloColor.window; selected ? HaloColor.selected : HaloColor.hover }
        return HStack(spacing: 16) {
            Button("Practice", action: action)
                .buttonStyle(.plain)
                .font(HaloFont.secondary)
                .foregroundStyle(HaloColor.ink2)
                .padding(.leading, 28)
                .frame(maxHeight: .infinity)
                .background(fill.mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.45)],
                                                     startPoint: .leading, endPoint: .trailing)))
                .help("Practice on camera (⌥⌘↩)")
            Text(duration).font(HaloFont.duration).hidden()
        }
        .padding(.trailing, Self.inset)
        .padding(.vertical, 1)
        .transition(.haloRise)
    }
}

// MARK: - Titlebar

/// A titlebar glyph button (gear, plus, back): ink2, a quiet fill on hover, no border, no glass.
struct TitlebarButton: View {
    var symbol: String
    var help: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .regular))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(TitlebarButtonStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}

struct TitlebarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { StyledBody(configuration: configuration) }
    private struct StyledBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hover = false
        var body: some View {
            configuration.label
                .foregroundStyle(hover ? HaloColor.ink : HaloColor.ink2)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(configuration.isPressed ? HaloColor.selected : (hover ? HaloColor.hover : .clear)))
                .onHover { hover = $0 }
        }
    }
}

// MARK: - Toast

/// "“Best man toast” deleted   Undo" — rises at the bottom for a few seconds after a delete.
struct UndoToast: View {
    var text: String
    var onUndo: () -> Void
    var body: some View {
        HStack(spacing: 16) {
            Text(text).font(HaloFont.body).foregroundStyle(HaloColor.ink).lineLimit(1)
            Button("Undo", action: onUndo)
                .buttonStyle(.plain)
                .font(HaloFont.bodyStrong).foregroundStyle(HaloColor.ink)
        }
        .padding(.horizontal, 16).frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(HaloColor.raised)
            .shadow(color: .black.opacity(0.18), radius: 16, y: 6))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HaloColor.hairline))
    }
}

// MARK: - Window drag strip

/// The top strip of a full-size-content window: drag it to move the window, double-click to zoom (the
/// titlebar's own behaviour, which SwiftUI content would otherwise swallow).
struct WindowDragStrip: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil); return }
            window?.performDrag(with: event)
        }
    }
}
