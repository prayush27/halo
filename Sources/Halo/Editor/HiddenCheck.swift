import AppKit
import SwiftUI

/// "Is Halo hidden from screen share?": runs `InvisibilityCheck`, keeps the last verdict (Home's titlebar
/// glyph, the menu bar item, Settings) and asks Home to show the result as a popover.
@MainActor
final class HiddenCheck: ObservableObject {
    static let shared = HiddenCheck()

    /// Where the result popover hangs from. Home shows it under its titlebar buttons; both values are kept
    /// for older call sites and behave the same.
    enum Anchor { case header, footer }

    @Published private(set) var running = false
    @Published private(set) var last: InvisibilityResult?
    @Published var presented: Anchor?

    /// Runs the check and asks Home to show the result.
    func run(from anchor: Anchor = .footer) {
        presented = .footer
        Task { await check() }
    }

    /// Runs the check without presenting anything (Settings shows the result in its own popover).
    func check() async {
        guard !running else { return }
        running = true
        let r = await InvisibilityCheck.run()
        record(r)
        running = false
    }

    /// Remembers a result, wherever it came from.
    func record(_ r: InvisibilityResult) {
        last = r
        InvisibilityResultStore.shared.last = r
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
        case .hidden: return hideOn ? .hidden : .visible
        case .visible: return .visible
        default: return hideOn ? .unknown : .visible
        }
    }

    /// One plain line for the menu bar item and tooltips.
    var footerText: String {
        switch state {
        case .checking: "Checking…"
        case .hidden: "Hidden from screen share"
        case .visible: "Visible in screen share"
        case .unknown: "Hidden from screen share?"
        }
    }

    var footerSymbol: String { state == .visible ? "eye" : "eye.slash" }
}

/// The verdict in a popover (Home's titlebar, Settings › Check now).
struct HiddenCheckResultView: View {
    @ObservedObject var check = HiddenCheck.shared

    var body: some View {
        HiddenVerdict(result: check.last, checking: check.running || check.last == nil) {
            Task { await check.check() }
        }
        .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 22)
        .frame(width: 380, alignment: .leading)
    }
}
