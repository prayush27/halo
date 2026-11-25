import AppKit
import Carbon.HIToolbox
import SwiftUI
import HaloCore

/// A self-playing prompter on a dark monitor well (sample text, advancing at a natural pace). Used in Settings.
/// Renders the real `PrompterSurface` from Overlay/, so what you see is what the notch will show.
struct AnimatedPreview: View {
    var width: CGFloat
    var settings: HaloSettings = .default
    var notch = CGSize(width: 150, height: 26)
    var playing = true
    @State private var position = 9
    @State private var timer = Timer.publish(every: 0.38, on: .main, in: .common).autoconnect()

    var body: some View {
        var s = settings
        s.width = max(s.width, 300)
        let n = notch == .zero ? CGSize(width: 150, height: 26) : notch
        let metrics = PrompterMetrics(settings: s, notch: n, floating: false)
        var content = PrompterContent.sample(position: position)
        content.level = Float(0.25 + 0.2 * sin(Double(position)))
        content.followMode = s.followMode
        let scale = min(1, (width - 24) / metrics.panelSize.width)
        return ZStack(alignment: .top) {
            Color(nsColor: NSColor(hex: 0x070706))
            // The menu bar the prompter hangs from.
            Rectangle().fill(Color.white.opacity(0.045)).frame(height: n.height * scale)
            PrompterSurface(content: content, metrics: metrics, expanded: true)
                .scaleEffect(scale, anchor: .top)
                .frame(width: metrics.panelSize.width * scale, height: metrics.panelSize.height * scale, alignment: .top)
        }
        .frame(width: width, height: metrics.panelSize.height * scale + 10)
        .clipShape(RoundedRectangle(cornerRadius: HaloRadius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: HaloRadius.panel, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
        .environment(\.colorScheme, .dark)
        .onReceive(timer) { _ in
            guard playing else { return }
            let count = TextNormalizer.tokenize(PrompterContent.sampleBody).count
            position = position >= count + 4 ? 0 : position + 1
        }
    }
}

/// Key names for keycaps. Covers every key a global shortcut can reasonably use (HotkeyStore's own
/// `KeyCombo.display` only names the defaults).
enum ShortcutText {
    static func keys(for combo: KeyCombo) -> [String] {
        var k: [String] = []
        if combo.modifiers & UInt32(controlKey) != 0 { k.append("⌃") }
        if combo.modifiers & UInt32(optionKey) != 0 { k.append("⌥") }
        if combo.modifiers & UInt32(shiftKey) != 0 { k.append("⇧") }
        if combo.modifiers & UInt32(cmdKey) != 0 { k.append("⌘") }
        k.append(keyName(combo.keyCode))
        return k
    }

    static func keyName(_ code: UInt32) -> String {
        let table: [Int: String] = [
            kVK_Space: "Space", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_LeftArrow: "←", kVK_RightArrow: "→",
            kVK_Return: "↩", kVK_Escape: "esc", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
            kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
            kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
            kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E", kVK_ANSI_F: "F",
            kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
            kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R",
            kVK_ANSI_S: "S", kVK_ANSI_T: "T", kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
            kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
            kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
            kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
            kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
            kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".",
            kVK_ANSI_Slash: "/", kVK_ANSI_Backslash: "\\", kVK_ANSI_Grave: "`",
        ]
        return table[Int(code)] ?? "#\(code)"
    }

    static let fKeys: Set<Int> = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]

    /// Carbon modifier mask from AppKit flags.
    static func carbonModifiers(_ f: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }
}

/// Reaches the hosting NSWindow from SwiftUI, for windows whose creation code lives elsewhere (Settings).
struct WindowConfigurator: NSViewRepresentable {
    var configure: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView { Probe(configure: configure) }
    func updateNSView(_ v: NSView, context: Context) {}

    private final class Probe: NSView {
        let configure: (NSWindow) -> Void
        private var done = false
        init(configure: @escaping (NSWindow) -> Void) { self.configure = configure; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let w = window, !done else { return }
            done = true
            configure(w)
        }
    }
}

extension NSWindow {
    /// With `.fullSizeContentView` the content view covers the titlebar too; make the whole frame `size`
    /// (keeping the top edge where it is) so a fixed-size SwiftUI root fills it exactly.
    func haloFit(_ size: CGSize) {
        let f = frame
        setFrame(NSRect(x: f.minX, y: f.maxY - size.height, width: size.width, height: size.height), display: false)
    }

    /// Installs a fixed-size SwiftUI root edge to edge (under the transparent titlebar). The hosting view must not
    /// size the window itself, or it adds the titlebar inset on top of `size`.
    func haloSetContent<V: View>(_ view: V, size: CGSize) {
        let host = NSHostingView(rootView: view.ignoresSafeArea())
        host.sizingOptions = []
        contentView = host
        haloFit(size)
    }
}

/// A Halo slider: recessed well track, ink fill, a small machined thumb. Replaces the system slider, whose
/// tint macOS ignores. Arrow keys adjust it via the accessibility action.
struct HaloSlider<V: BinaryFloatingPoint>: View where V.Stride: BinaryFloatingPoint {
    @Binding var value: V
    var range: ClosedRange<V>
    var step: V
    @State private var dragging = false
    @State private var hover = false

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, thumb: CGFloat = 14
            let t = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            let x = (w - thumb) * max(0, min(1, t))
            ZStack(alignment: .leading) {
                Capsule().fill(HaloColor.well).frame(height: 4)
                    .overlay(Capsule().strokeBorder(HaloColor.hairline, lineWidth: 0.5))
                Capsule().fill(HaloColor.ink.opacity(0.8)).frame(width: x + thumb / 2, height: 4)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(HaloColor.raised)
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(hover || dragging ? HaloColor.hairlineStrong : HaloColor.hairline))
                    .overlay(Rectangle().fill(dragging ? HaloColor.cue : HaloColor.inkTertiary).frame(width: 1.5, height: 6))
                    .shadow(color: .black.opacity(0.16), radius: 1, y: 1)
                    .frame(width: thumb, height: thumb)
                    .offset(x: x)
            }
            .frame(height: g.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    dragging = true
                    set(V(max(0, min(1, (d.location.x - thumb / 2) / (w - thumb)))))
                }
                .onEnded { _ in dragging = false })
            .onHover { hover = $0 }
        }
        .frame(height: 18)
        .accessibilityElement()
        .accessibilityValue(Text("\(Double(value), specifier: "%.0f")"))
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: value = min(range.upperBound, value + step)
            case .decrement: value = max(range.lowerBound, value - step)
            @unknown default: break
            }
        }
    }

    private func set(_ t: V) {
        let raw = range.lowerBound + t * (range.upperBound - range.lowerBound)
        let snapped = (raw / step).rounded() * step
        value = min(range.upperBound, max(range.lowerBound, snapped))
    }
}

/// A pop-up choice drawn as a Halo control (the SwiftUI Menu on macOS drops custom label styling).
struct PopUpChoice: View {
    struct Item { var title: String; var checked: Bool; var separatorBefore = false; var action: () -> Void }
    var value: String
    var items: () -> [Item]
    @State private var hover = false

    var body: some View {
        Button {
            let menu = NSMenu()
            for item in items() {
                if item.separatorBefore { menu.addItem(.separator()) }
                let mi = ClosureMenuItem(title: item.title, action: item.action)
                mi.state = item.checked ? .on : .off
                menu.addItem(mi)
            }
            menu.popUp(positioning: menu.items.first { $0.state == .on }, at: NSEvent.mouseLocation, in: nil)
        } label: {
            HStack(spacing: 8) {
                Text(value).font(HaloType.ui(12.5, .medium)).foregroundStyle(HaloColor.ink).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(HaloColor.inkTertiary)
            }
            .padding(.horizontal, 10).frame(height: 26)
            .frame(maxWidth: 250).fixedSize()
            .background(RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous).fill(HaloColor.raised)
                .overlay(RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous)
                    .strokeBorder(hover ? HaloColor.hairlineStrong : HaloColor.hairline))
                .shadow(color: .black.opacity(0.05), radius: 0, y: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(HaloMotion.hover) { hover = h } }
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, action: @escaping () -> Void) {
        run = action
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}
