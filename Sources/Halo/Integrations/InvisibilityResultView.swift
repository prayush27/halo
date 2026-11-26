import AppKit
import SwiftUI

// "Am I hidden?" result (DESIGN-v2 §7.8). A small, calm window: the result as one line with an SF Symbol, a
// sentence on what it means, a quarter-size picture of what the screenshot saw, and plain steps.
// Presentation only; the capture logic lives in InvisibilityCheck.swift.

/// The most recent result, for Settings › Privacy. In memory only.
@MainActor
final class InvisibilityResultStore: ObservableObject {
    static let shared = InvisibilityResultStore()
    @Published var last: InvisibilityResult?
}

@MainActor
enum InvisibilityResultWindow {
    private static var window: NSWindow?
    static let size = CGSize(width: 440, height: 440)

    static func show(_ r: InvisibilityResult) {
        InvisibilityResultStore.shared.last = r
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
        w.backgroundColor = HaloColor.canvasNS
        w.haloFit(size)
        w.center()
        return w
    }
}

struct InvisibilityResultView: View {
    var result: InvisibilityResult
    var close: () -> Void
    @EnvironmentObject var model: AppModel

    static func word(for v: InvisibilityResult.Verdict) -> String {
        switch v {
        case .hidden: "Hidden"
        case .visible: "Visible"
        case .inconclusive: "No result"
        case .permissionNeeded: "Needs permission"
        case .failed: "Didn't run"
        }
    }

    /// "25 Nov 14:02".
    static func stamp(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "d MMM HH:mm"
        return f.string(from: d)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: 46)
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    if let s = symbol {
                        Image(systemName: s.name).font(.system(size: 22, weight: .semibold)).foregroundStyle(s.color)
                            .frame(height: 26)
                    }
                    Text(headline).haloText(.title).foregroundStyle(HaloColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(lede).font(HaloType.sf(13)).lineSpacing(2).foregroundStyle(HaloColor.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if result.verdict == .hidden || result.verdict == .visible {
                    CaptureThumbnail(prompterVisible: result.verdict == .visible)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text(result.verdict == .hidden ? "Before you present" : "What to do")
                    .font(HaloType.sf(13, .semibold)).foregroundStyle(HaloColor.ink)
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1).").font(HaloType.numeric(13)).foregroundStyle(HaloColor.inkTertiary)
                            .frame(width: 16, alignment: .leading)
                        Text(s).font(HaloType.sf(13)).lineSpacing(2).foregroundStyle(HaloColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(HaloSpace.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .haloSurface(.panel)
            .padding(.top, HaloSpace.xl)

            Spacer(minLength: HaloSpace.m)
            HStack(spacing: HaloSpace.s) {
                Button("Copy details") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(result.report + "\n\n" + result.matrixRow, forType: .string)
                }
                .buttonStyle(.haloQuiet)
                .help("Copies the technical details, for a bug report")
                Spacer()
                actions
            }
        }
        .padding(.horizontal, 28).padding(.bottom, 22)
        .frame(width: InvisibilityResultWindow.size.width, height: InvisibilityResultWindow.size.height)
        .background(HaloColor.canvas)
        .ignoresSafeArea()
    }

    private var symbol: (name: String, color: Color)? {
        switch result.verdict {
        case .hidden: ("eye.slash", HaloColor.covered)
        case .visible: ("eye", HaloColor.skipped)
        case .permissionNeeded: ("lock", HaloColor.inkSecondary)
        case .inconclusive, .failed: ("questionmark.circle", HaloColor.inkSecondary)
        }
    }

    private var headline: String {
        switch result.verdict {
        case .hidden: "Hidden from screen share."
        case .visible: "Visible in screen share."
        case .inconclusive: "The check couldn't see the screen."
        case .permissionNeeded: "Halo needs Screen Recording permission to check."
        case .failed: "The check didn't run."
        }
    }

    private var lede: String {
        switch result.verdict {
        case .hidden: "We took a screenshot the way Zoom does, and Halo wasn't in it."
        case .visible:
            result.hideSettingOn
                ? "macOS let the prompter into a screenshot, even though Halo asked to stay out."
                : "Hiding is turned off, so the prompter shows up when you share your screen."
        case .inconclusive: "Even the visible test pattern was missing. The display may be asleep or mirrored."
        case .permissionNeeded: "It takes one test screenshot of the spot under the camera. Nothing is saved or sent."
        case .failed: result.message.isEmpty ? "Something went wrong taking the test screenshot." : result.message
        }
    }

    private var steps: [String] {
        switch result.verdict {
        case .hidden:
            return ["When you can, share one window, like your slides or browser, instead of the whole screen.",
                    "In Zoom, turn on Settings › Share Screen › Advanced › Advanced capture with window filtering.",
                    "Check again after a macOS update."]
        case .visible:
            var s: [String] = []
            if !result.hideSettingOn { s.append("Click Fix it to turn hiding back on and check again.") }
            else { s.append("Don't share your whole screen on this version of macOS.") }
            s.append("Share one window instead. Halo is never part of another app's window.")
            s.append("In Zoom, turn on Settings › Share Screen › Advanced › Advanced capture with window filtering.")
            return s
        case .inconclusive:
            return ["Wake the prompter's display and make sure it isn't mirrored.", "Check again."]
        case .permissionNeeded:
            return ["Open System Settings › Privacy & Security › Screen & System Audio Recording.",
                    "Turn on Halo.", "Quit and reopen Halo, then check again."]
        case .failed:
            return ["Check again.", "If it keeps failing, copy the details and send them to us with your macOS version."]
        }
    }

    @ViewBuilder private var actions: some View {
        switch result.verdict {
        case .visible where !result.hideSettingOn:
            Button("Fix it") { model.settings.hideFromScreenShare = true; rerun() }
                .buttonStyle(.haloPrimary).keyboardShortcut(.defaultAction)
        case .permissionNeeded:
            Button("Open System Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.haloPrimary).keyboardShortcut(.defaultAction)
        case .hidden:
            Button("Done", action: close).buttonStyle(.haloPrimary).keyboardShortcut(.defaultAction)
        default:
            Button("Check again") { rerun() }.buttonStyle(.haloSecondary)
            Button("Done", action: close).buttonStyle(.haloPrimary).keyboardShortcut(.defaultAction)
        }
    }

    private func rerun() {
        close()
        InvisibilityCheck.runAndPresent()
    }
}

/// What the test screenshot saw, at a quarter size on a page: the desktop and menu bar, the notch, and the
/// prompter only if it leaked into the capture (a dashed outline marks where it would have been).
private struct CaptureThumbnail: View {
    var prompterVisible: Bool

    var body: some View {
        let w: CGFloat = 124, h: CGFloat = 80
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.15, green: 0.20, blue: 0.33), Color(red: 0.32, green: 0.25, blue: 0.38)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Rectangle().fill(Color.black.opacity(0.28)).frame(height: 7)
            if prompterVisible {
                NotchShape(shoulder: 3, bottomRadius: 7).fill(Color.black)
                    .frame(width: 64, height: 30)
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 3) {
                            Capsule().fill(Color.white.opacity(0.8)).frame(width: 40, height: 2.5)
                            Capsule().fill(Color.white.opacity(0.5)).frame(width: 30, height: 2.5)
                        }
                        .padding(.leading, 11).padding(.top, 12)
                    }
            } else {
                NotchShape(shoulder: 2, bottomRadius: 3).fill(Color.black).frame(width: 26, height: 7)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 2.5]))
                    .frame(width: 60, height: 26)
                    .offset(y: 3)
            }
        }
        .frame(width: w, height: h)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .padding(5)
        .haloSurface(.page)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(prompterVisible ? "The screenshot shows the prompter" : "The screenshot doesn't show the prompter")
    }
}
