import AppKit
import SwiftUI

/// "Is Halo hidden from screen share?" in the editor: runs `InvisibilityCheck`, keeps the last verdict for the
/// sidebar footer, and shows the result as a popover from the footer (DESIGN-v2 §7.8).
@MainActor
final class HiddenCheck: ObservableObject {
    static let shared = HiddenCheck()

    /// Where the result popover hangs from. Everything now opens from the sidebar footer; `.header` is kept
    /// for older call sites and behaves the same.
    enum Anchor { case header, footer }

    @Published private(set) var running = false
    @Published private(set) var last: InvisibilityResult?
    @Published var presented: Anchor?

    func run(from anchor: Anchor = .footer) {
        presented = .footer
        guard !running else { return }
        running = true
        Task { @MainActor in
            let r = await InvisibilityCheck.run()
            last = r
            running = false
        }
    }

    /// Shows the last result (or runs the check if there isn't one).
    func show() {
        if last == nil && !running { run() } else { presented = .footer }
    }

    enum State { case checking, hidden, visible, unknown }

    var state: State {
        if running { return .checking }
        let hideOn = AppModel.shared.settings.hideFromScreenShare
        guard let last else { return hideOn ? .hidden : .visible }
        switch last.verdict {
        case .hidden: return .hidden
        case .visible: return .visible
        default: return hideOn ? .unknown : .visible
        }
    }

    /// The sidebar footer line.
    var footerText: String {
        switch state {
        case .checking: "Checking…"
        case .hidden: "Hidden from screen share"
        case .visible: "Visible in screen share"
        case .unknown: "Hidden from screen share?"
        }
    }

    var footerSymbol: String { state == .visible ? "eye" : "eye.slash" }

    var footerColor: Color {
        switch state {
        case .hidden: HaloColor.covered
        case .visible: HaloColor.skipped
        case .checking, .unknown: HaloColor.inkSecondary
        }
    }
}

/// The sidebar footer: SF Symbol + one plain sentence. Click to check (the result opens as a popover).
struct HiddenStatusButton: View {
    @ObservedObject var check = HiddenCheck.shared
    @EnvironmentObject var model: AppModel
    @State private var hover = false

    var body: some View {
        Button { check.run() } label: {
            HStack(spacing: 7) {
                Image(systemName: check.footerSymbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(check.footerColor)
                    .frame(width: 18)
                Text(check.footerText)
                    .font(HaloType.sf(12.5))
                    .foregroundStyle(check.state == .visible ? HaloColor.skipped : HaloColor.inkSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if hover && !check.running {
                    Text("Check").font(HaloType.sf(12, .medium)).foregroundStyle(HaloColor.inkSecondary)
                }
            }
            .padding(.horizontal, 8).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous)
                .fill(HaloColor.ink.opacity(hover ? 0.05 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(HaloMotion.respecting(HaloMotion.hover)) { hover = h } }
        .help("Check that people on a call can't see the prompter")
        .popover(isPresented: Binding(get: { check.presented != nil }, set: { if !$0 { check.presented = nil } }),
                 arrowEdge: .trailing) { HiddenCheckResultView() }
        .accessibilityLabel(check.footerText)
        .accessibilityHint("Checks again")
    }
}

/// The verdict: one line in `.title` with an SF Symbol, one sentence under it, at most two buttons.
struct HiddenCheckResultView: View {
    @ObservedObject var check = HiddenCheck.shared
    @EnvironmentObject var model: AppModel
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: HaloSpace.s + 2) {
            if check.running || check.last == nil {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Checking…").haloText(.title).foregroundStyle(HaloColor.ink)
                }
                Text("Halo flashes a pattern where the prompter sits and takes a screenshot the way Zoom does. Nothing is saved.")
                    .haloText(.body).foregroundStyle(HaloColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let r = check.last {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: symbol(r)).font(.system(size: 17, weight: .semibold)).foregroundStyle(color(r))
                    Text(line(r)).haloText(.title).foregroundStyle(HaloColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(note(r)).haloText(.body).foregroundStyle(HaloColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: HaloSpace.s) {
                    switch r.verdict {
                    case .permissionNeeded:
                        Button("Open System Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.haloPrimary)
                    case .visible where !r.hideSettingOn:
                        Button("Fix it") {
                            model.settings.hideFromScreenShare = true
                            check.run()
                        }
                        .buttonStyle(.haloPrimary)
                    default:
                        Button("Check again") { check.run() }.buttonStyle(.haloSecondary)
                    }
                    Spacer(minLength: 0)
                    Button(copied ? "Copied" : "Copy details") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(r.report + "\n\n" + r.matrixRow, forType: .string)
                        copied = true
                    }
                    .buttonStyle(.haloQuiet)
                }
                .padding(.top, 6)
            }
        }
        .padding(20)
        .frame(width: 360, alignment: .leading)
    }

    private func symbol(_ r: InvisibilityResult) -> String {
        switch r.verdict {
        case .hidden: "eye.slash"
        case .visible: "eye"
        case .permissionNeeded: "lock"
        case .inconclusive, .failed: "questionmark.circle"
        }
    }

    private func line(_ r: InvisibilityResult) -> String {
        switch r.verdict {
        case .hidden: "Hidden from screen share."
        case .visible: "Visible in screen share."
        case .inconclusive: "Halo couldn't tell."
        case .permissionNeeded: "Halo needs Screen Recording permission to check."
        case .failed: "The check didn't run."
        }
    }

    private func note(_ r: InvisibilityResult) -> String {
        switch r.verdict {
        case .hidden: "We took a screenshot the way Zoom does, and Halo wasn't in it."
        case .visible: r.hideSettingOn
            ? "This version of macOS lets screen share see it. Share a single window instead of the whole screen."
            : "Hiding is turned off in Settings."
        case .inconclusive: "The screenshot came back blank. Wake the display, make sure it isn't mirrored, and try again."
        case .permissionNeeded: "Turn on Halo in Screen & System Audio Recording, then open Halo again. Nothing is saved."
        case .failed: r.message
        }
    }

    private func color(_ r: InvisibilityResult) -> Color {
        switch r.verdict {
        case .hidden: HaloColor.covered
        case .visible: HaloColor.skipped
        default: HaloColor.inkSecondary
        }
    }
}
