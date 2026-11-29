import AppKit
import SwiftUI

// "Am I hidden?" result (DESIGN-v3). One verdict in big type, one plain sentence, one action, and a quiet
// "Copy report". No panels, no badges, no colour except tally red when the prompter is visible.
// The same `HiddenVerdict` is the result window (Settings › Check now, the menu bar, `--self-test`) and the
// popover on Home. Presentation only; the capture logic lives in InvisibilityCheck.swift.

/// The most recent result. In memory only.
@MainActor
final class InvisibilityResultStore: ObservableObject {
    static let shared = InvisibilityResultStore()
    @Published var last: InvisibilityResult?
}

@MainActor
enum InvisibilityResultWindow {
    private static var window: NSWindow?
    static let size = CGSize(width: 440, height: 226)

    static func show(_ r: InvisibilityResult) {
        HiddenCheck.shared.record(r)
        if window == nil {
            window = makeWindow()
        }
        window?.haloSetContent(InvisibilityResultView(result: r) { window?.close() }
            .environmentObject(AppModel.shared), size: size)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    static func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.title = "Screen share check"
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.backgroundColor = HaloColor.windowNS
        w.haloFit(size)
        w.center()
        return w
    }
}

/// The result window's content: the verdict, set under the traffic lights.
struct InvisibilityResultView: View {
    var result: InvisibilityResult
    var close: () -> Void

    var body: some View {
        HiddenVerdict(result: result, checking: false, rerun: {
            close()
            InvisibilityCheck.runAndPresent()
        })
        .padding(.horizontal, 32).padding(.top, 52).padding(.bottom, 28)
        .frame(width: InvisibilityResultWindow.size.width, height: InvisibilityResultWindow.size.height, alignment: .topLeading)
        .background(HaloColor.window)
        .background {
            // Esc closes, like a sheet.
            Button("Close", action: close).keyboardShortcut(.cancelAction).hidden()
        }
        .ignoresSafeArea()
    }
}

/// "Hidden." / "Visible." / "Couldn’t tell." in big type, one sentence under it, then text buttons.
struct HiddenVerdict: View {
    /// nil while the first check is still running.
    var result: InvisibilityResult?
    var checking: Bool
    var rerun: () -> Void
    @EnvironmentObject var model: AppModel
    @State private var copied = false

    /// The verdict's size: big enough to read from across the room, the one large thing in the window.
    static let wordSize: CGFloat = 44

    static func word(for v: InvisibilityResult.Verdict) -> String {
        switch v {
        case .hidden: "Hidden."
        case .visible: "Visible."
        case .inconclusive: "Couldn’t tell."
        case .permissionNeeded, .failed: "Couldn’t check."
        }
    }

    static func sentence(for r: InvisibilityResult) -> String {
        switch r.verdict {
        case .hidden:
            "A test screenshot, the kind Zoom and Meet take, didn’t include the prompter."
        case .visible:
            r.hideSettingOn
                ? "This version of macOS let the prompter into a test screenshot. Share a single window, not the whole screen."
                : "Hiding is off, so anyone you share your screen with can see the prompter."
        case .inconclusive:
            "The test screenshot came back blank. Wake the display, make sure it isn’t mirrored, and try again."
        case .permissionNeeded:
            "Halo needs Screen Recording permission to take one test screenshot. Nothing is saved."
        case .failed:
            r.message.isEmpty ? "The test screenshot failed." : r.message
        }
    }

    private var showing: InvisibilityResult? { checking ? nil : result }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(showing.map { Self.word(for: $0.verdict) } ?? "Checking…")
                .font(.system(size: Self.wordSize, weight: .semibold))
                .tracking(-1.1)
                .foregroundStyle(showing?.verdict == .visible ? HaloColor.tally : HaloColor.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .id(showing.map { Self.word(for: $0.verdict) } ?? "checking")
                .transition(.haloRise)

            Text(showing.map(Self.sentence) ?? "Taking a test screenshot of the spot under the camera.")
                .font(HaloFont.body).lineSpacing(2)
                .foregroundStyle(HaloColor.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            HStack(spacing: 22) {
                if let r = showing {
                    primary(r)
                    Button(copied ? "Copied" : "Copy report") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(r.report + "\n\n" + r.matrixRow, forType: .string)
                        copied = true
                    }
                    .buttonStyle(TextActionStyle())
                    .help("Copies the technical details, for a bug report")
                }
            }
            .frame(height: 18)
            .padding(.top, 20)
            .opacity(showing == nil ? 0 : 1)
        }
        .animation(HaloMotion.ui, value: showing?.verdict)
        .animation(HaloMotion.ui, value: checking)
    }

    @ViewBuilder private func primary(_ r: InvisibilityResult) -> some View {
        switch r.verdict {
        case .visible where !r.hideSettingOn:
            Button("Turn on hiding") {
                model.settings.hideFromScreenShare = true
                rerun()
            }
            .buttonStyle(TextActionStyle(strong: true))
        case .permissionNeeded:
            Button("Open System Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(TextActionStyle(strong: true))
        default:
            Button("Check again", action: rerun).buttonStyle(TextActionStyle(strong: true))
        }
    }
}
