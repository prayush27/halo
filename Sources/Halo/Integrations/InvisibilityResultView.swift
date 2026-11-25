import AppKit
import SwiftUI

// "Am I hidden?" result, styled as a test card. Presentation only; the capture logic lives in
// InvisibilityCheck.swift. Hidden = calm ink + mint, visible = amber with numbered steps.

/// The most recent result, for Settings › Privacy. In memory only.
@MainActor
final class InvisibilityResultStore: ObservableObject {
    static let shared = InvisibilityResultStore()
    @Published var last: InvisibilityResult?
}

@MainActor
enum InvisibilityResultWindow {
    private static var window: NSWindow?
    static let size = CGSize(width: 500, height: 470)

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
        w.title = "Am I hidden?"
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.haloFit(size)
        w.center()
        return w
    }
}

struct InvisibilityResultView: View {
    var result: InvisibilityResult
    var close: () -> Void
    @EnvironmentObject var model: AppModel

    private var calm: Bool { result.verdict == .hidden }
    private var tone: Color { calm ? HaloColor.covered : HaloColor.skipped }

    static func word(for v: InvisibilityResult.Verdict) -> String {
        switch v {
        case .hidden: "Hidden"
        case .visible: "Visible"
        case .inconclusive: "No verdict"
        case .permissionNeeded: "Needs permission"
        case .failed: "Didn't run"
        }
    }

    /// "25 NOV 14:02", slate style.
    static func stamp(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "d MMM HH:mm"
        return f.string(from: d)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: 40)
            HStack(alignment: .firstTextBaseline) {
                SlateLabel("Self-test · \(Self.stamp(result.date))")
                Spacer()
                SlateLabel("macOS \(result.macOS)")
            }
            .padding(.bottom, HaloSpace.m)

            HStack(alignment: .top, spacing: HaloSpace.xl) {
                VStack(alignment: .leading, spacing: HaloSpace.s) {
                    SlateLabel(Self.word(for: result.verdict), color: tone)
                    Text(headline).haloText(.headline).foregroundStyle(HaloColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(lede).haloText(.body).foregroundStyle(HaloColor.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if result.verdict == .hidden || result.verdict == .visible || result.verdict == .inconclusive {
                    testCard
                }
            }

            VStack(alignment: .leading, spacing: HaloSpace.s) {
                SlateLabel(calm ? "Before you present" : "Do this")
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(String(format: "%02d", i + 1)).font(HaloType.mono(11, .medium))
                            .foregroundStyle(calm ? HaloColor.inkTertiary : HaloColor.skipped)
                        Text(s).haloText(.body).foregroundStyle(HaloColor.ink)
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
                Button("Copy the report") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(result.report + "\n\n" + result.matrixRow, forType: .string)
                }
                .buttonStyle(HaloButtonStyle(kind: .quiet, compact: true))
                Spacer()
                actions
            }
        }
        .padding(.horizontal, 28).padding(.bottom, 20)
        .frame(width: InvisibilityResultWindow.size.width, height: InvisibilityResultWindow.size.height)
        .background(HaloColor.canvas)
        .ignoresSafeArea()
    }

    private var headline: String {
        switch result.verdict {
        case .hidden: "They can't see it."
        case .visible: "They can see it."
        case .inconclusive: "The test saw nothing at all."
        case .permissionNeeded: "Halo needs to look once."
        case .failed: "The test didn't run."
        }
    }

    private var lede: String {
        switch result.verdict {
        case .hidden: "Zoom, Meet and QuickTime capture this display the way the test did, and the prompter wasn't in it."
        case .visible:
            result.hideSettingOn
                ? "macOS put the prompter in a capture even though Halo asked to be left out."
                : "Hide from screen share is off, so the prompter shows up in captures."
        case .inconclusive: "Even the visible test card was missing, so there's nothing to judge. The display may be asleep or mirrored."
        case .permissionNeeded: "One test capture of the prompter's spot, to check it's left out. Nothing is saved or sent."
        case .failed: result.message
        }
    }

    private var steps: [String] {
        switch result.verdict {
        case .hidden:
            return ["Share one window (your slides or browser) rather than the whole screen when you can.",
                    "In Zoom: Settings › Share Screen › Advanced › Screen capture mode › Advanced capture with window filtering.",
                    "Run this again after a macOS update."]
        case .visible:
            var s: [String] = []
            if !result.hideSettingOn { s.append("Turn on Hide from screen share, then run the check again.") }
            else { s.append("Don't share your whole screen on this version of macOS.") }
            s.append("Share one window instead: an overlay is never part of another app's window share.")
            s.append("In Zoom: Settings › Share Screen › Advanced › Screen capture mode › Advanced capture with window filtering.")
            return s
        case .inconclusive:
            return ["Wake the prompter's display and make sure it isn't mirrored.", "Run the check again."]
        case .permissionNeeded:
            return ["Open System Settings › Privacy & Security › Screen & System Audio Recording.",
                    "Turn on Halo.", "Quit and reopen Halo, then run the check again."]
        case .failed:
            return ["Run the check again.", "If it keeps failing, copy the report and send it along with your macOS version."]
        }
    }

    @ViewBuilder private var actions: some View {
        switch result.verdict {
        case .visible where !result.hideSettingOn:
            Button("Turn it on") { model.settings.hideFromScreenShare = true; rerun() }
                .buttonStyle(.haloPrimary)
        case .permissionNeeded:
            Button("Open System Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.haloSecondary)
            Button("Done", action: close).buttonStyle(.haloPrimary).keyboardShortcut(.defaultAction)
        case .hidden:
            Button("Done", action: close).buttonStyle(.haloPrimary).keyboardShortcut(.defaultAction)
        default:
            Button("Run it again") { rerun() }.buttonStyle(.haloSecondary)
            Button("Done", action: close).buttonStyle(.haloPrimary).keyboardShortcut(.defaultAction)
        }
    }

    private func rerun() {
        close()
        InvisibilityCheck.runAndPresent()
    }

    /// Two little capture frames: the control card (should be seen) and the prompter (should not).
    private var testCard: some View {
        HStack(spacing: HaloSpace.s) {
            frame(label: "Control", match: result.controlMatch, expectSeen: true)
            frame(label: "Prompter", match: result.testMatch, expectSeen: false)
        }
    }

    private func frame(label: String, match: Double, expectSeen: Bool) -> some View {
        let seen = match > (expectSeen ? 0.5 : 0.02)
        let ok = seen == expectSeen
        return VStack(alignment: .leading, spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: HaloRadius.chip, style: .continuous).fill(HaloColor.well)
                if seen {
                    Checker().fill(HaloColor.ink.opacity(0.75))
                        .clipShape(RoundedRectangle(cornerRadius: HaloRadius.chip, style: .continuous))
                        .padding(5)
                } else {
                    Path { p in p.move(to: CGPoint(x: 8, y: 8)); p.addLine(to: CGPoint(x: 56, y: 40)) }
                        .stroke(HaloColor.hairlineStrong, lineWidth: 1)
                }
                RoundedRectangle(cornerRadius: HaloRadius.chip, style: .continuous)
                    .strokeBorder(ok ? HaloColor.hairlineStrong : HaloColor.skipped, lineWidth: 1)
            }
            .frame(width: 64, height: 48)
            SlateLabel(label)
            Text("\(Int((match * 100).rounded()))%").font(HaloType.mono(13, .medium))
                .foregroundStyle(ok ? HaloColor.ink : HaloColor.skipped)
        }
    }
}

private struct Checker: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c: CGFloat = 6
        var y: CGFloat = 0, row = 0
        while y < r.height {
            var x: CGFloat = 0, col = 0
            while x < r.width {
                if (row + col) % 2 == 0 { p.addRect(CGRect(x: r.minX + x, y: r.minY + y, width: min(c, r.width - x), height: min(c, r.height - y))) }
                x += c; col += 1
            }
            y += c; row += 1
        }
        return p
    }
}
