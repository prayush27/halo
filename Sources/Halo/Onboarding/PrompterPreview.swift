import AppKit
import Carbon.HIToolbox
import SwiftUI
import HaloCore

/// A self-playing prompter hanging over a stand-in wallpaper (sample text, advancing at a natural pace). Used at
/// the top of Settings › Prompter. Renders the real `PrompterSurface` from Overlay/, so what you see is what the
/// notch will show.
struct AnimatedPreview: View {
    var width: CGFloat
    var settings: HaloSettings = .default
    var notch = CGSize(width: 150, height: 26)
    var playing = true
    var height: CGFloat = 176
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
        // Fit the whole prompter in the frame; it's the real size until it would overflow.
        let scale = min(1, (width - 24) / metrics.panelSize.width, (height - 8) / metrics.panelSize.height)
        return ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.15, green: 0.20, blue: 0.33), Color(red: 0.32, green: 0.25, blue: 0.38)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            // The menu bar the prompter hangs from.
            Rectangle().fill(Color.black.opacity(0.25)).frame(height: n.height * scale)
            PrompterSurface(content: content, metrics: metrics, expanded: true)
                .scaleEffect(scale, anchor: .top)
                .frame(width: metrics.panelSize.width * scale, height: metrics.panelSize.height * scale, alignment: .top)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: HaloRadius.panel, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Prompter preview")
        .onReceive(timer) { _ in
            guard playing else { return }
            let count = TextNormalizer.tokenize(PrompterContent.sampleBody).count
            position = position >= count + 4 ? 0 : position + 1
        }
    }
}

/// Key names for shortcuts. Covers every key a global shortcut can reasonably use (HotkeyStore's own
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
