import AppKit
import SwiftUI

/// "Am I hidden?" on the desk: runs `InvisibilityCheck` and keeps the last verdict, so the rundown footer
/// can show it and the result opens as a popover from whichever button asked, instead of an alert.
@MainActor
final class HiddenCheck: ObservableObject {
    static let shared = HiddenCheck()

    enum Anchor { case header, footer }

    @Published private(set) var running = false
    @Published private(set) var last: InvisibilityResult?
    @Published var presented: Anchor?

    func run(from anchor: Anchor) {
        guard !running else { presented = anchor; return }
        running = true
        presented = anchor
        Task { @MainActor in
            let r = await InvisibilityCheck.run()
            last = r
            running = false
        }
    }

    /// Sidebar footer line.
    var footerText: String {
        if running { return "Checking the share path…" }
        let hideOn = AppModel.shared.settings.hideFromScreenShare
        guard let last else { return hideOn ? "Hidden from screen share" : "Visible to screen share" }
        switch last.verdict {
        case .hidden: return "Hidden · checked \(last.date.formatted(date: .omitted, time: .shortened))"
        case .visible: return "Visible to screen share"
        case .inconclusive: return "Couldn't tell. Check again"
        case .permissionNeeded: return "Needs screen recording access"
        case .failed: return "Check didn't run"
        }
    }

    var footerColor: Color {
        guard let last, !running else { return AppModel.shared.settings.hideFromScreenShare ? HaloColor.inkTertiary : HaloColor.skipped }
        switch last.verdict {
        case .hidden: return HaloColor.covered
        case .visible: return HaloColor.skipped
        default: return HaloColor.inkTertiary
        }
    }
}

/// Small status LED for the footer: hollow until a check has proved something, then a colour that means it.
struct ShareStatusDot: View {
    @ObservedObject var check = HiddenCheck.shared
    @EnvironmentObject var model: AppModel

    var body: some View {
        let verdict = check.last?.verdict
        ZStack {
            Circle().fill(HaloColor.well).frame(width: 9, height: 9)
                .overlay(Circle().strokeBorder(HaloColor.hairlineStrong))
            if check.running {
                Circle().fill(HaloColor.cue).frame(width: 5, height: 5).opacity(0.85)
            } else if verdict == .hidden {
                Circle().fill(HaloColor.covered).frame(width: 5, height: 5)
            } else if verdict == .visible || !model.settings.hideFromScreenShare {
                Circle().fill(HaloColor.skipped).frame(width: 5, height: 5)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The verdict, written like a stage manager would say it.
struct HiddenCheckResultView: View {
    @ObservedObject var check = HiddenCheck.shared
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: HaloSpace.m) {
            if check.running || check.last == nil {
                SlateLabel("Checking")
                Text("Taking a test capture…").font(HaloType.display(24)).foregroundStyle(HaloColor.ink)
                Text("Halo flashes a pattern where the prompter sits and looks for it the way Zoom and Meet do. Nothing is saved.")
                    .haloText(.caption).foregroundStyle(HaloColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let r = check.last {
                HStack(spacing: 6) {
                    Circle().fill(color(r)).frame(width: 6, height: 6)
                    SlateLabel(slate(r), color: color(r))
                }
                Text(line(r)).font(HaloType.display(24)).tracking(-0.2).foregroundStyle(HaloColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(note(r)).haloText(.caption).foregroundStyle(HaloColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if r.verdict != .permissionNeeded {
                    Text("test \(Int(r.testMatch * 100))% · control \(Int(r.controlMatch * 100))% · macOS \(r.macOS)")
                        .font(HaloType.mono(10)).foregroundStyle(HaloColor.inkTertiary)
                }
                HStack(spacing: HaloSpace.s) {
                    if r.verdict == .permissionNeeded {
                        Button("Open Privacy settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(HaloButtonStyle(kind: .secondary, compact: true))
                    } else {
                        Button("Check again") { check.run(from: check.presented ?? .header) }
                            .buttonStyle(HaloButtonStyle(kind: .secondary, compact: true))
                    }
                    Button(copied ? "Copied" : "Copy report") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(r.report + "\n\n" + r.matrixRow, forType: .string)
                        copied = true
                    }
                    .buttonStyle(HaloButtonStyle(kind: .quiet, compact: true))
                }
                .padding(.top, 2)
            }
        }
        .padding(HaloSpace.l + 2)
        .frame(width: 320, alignment: .leading)
        .background(HaloColor.raised)
    }

    private func slate(_ r: InvisibilityResult) -> String {
        switch r.verdict {
        case .hidden: "Hidden"
        case .visible: "Visible"
        case .inconclusive: "Inconclusive"
        case .permissionNeeded: "Needs permission"
        case .failed: "No result"
        }
    }

    private func line(_ r: InvisibilityResult) -> String {
        switch r.verdict {
        case .hidden: "Hidden. Zoom, Meet and QuickTime can't see it."
        case .visible: r.hideSettingOn ? "They can see it on this Mac." : "They can see it. Hiding is off."
        case .inconclusive: "The capture came back blank."
        case .permissionNeeded: "Halo needs to look at the screen once."
        case .failed: "The check didn't run."
        }
    }

    private func note(_ r: InvisibilityResult) -> String {
        switch r.verdict {
        case .hidden: "Safest still: share one window, not the whole screen."
        case .visible: r.hideSettingOn
            ? "Share a single window instead of the whole screen with this macOS version."
            : "Turn on “Hide from screen share” in Settings, then check again."
        case .inconclusive: "Wake the prompter's display, make sure it isn't mirrored, and try again."
        case .permissionNeeded: "Turn on Halo under Screen & System Audio Recording, then reopen Halo. One test capture, nothing saved."
        case .failed: r.message
        }
    }

    private func color(_ r: InvisibilityResult) -> Color {
        switch r.verdict {
        case .hidden: HaloColor.covered
        case .visible: HaloColor.skipped
        default: HaloColor.inkTertiary
        }
    }
}
