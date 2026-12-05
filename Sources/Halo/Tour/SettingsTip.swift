import Foundation
import SwiftUI
import TipKit

// The second time Home opens, the settings gear gets a TipKit popover (DESIGN-v4: the system look, not
// restyled). Written without TipKit's macros (`@Parameter`, `#Rule`): their compiler plugin ships with Xcode,
// not the Command Line Tools, so the parameter and rule are spelled out by hand.

struct SettingsTip: Tip {
    /// How many times Home has opened (once per launch).
    nonisolated(unsafe) static var homeOpens = Tips.Parameter<Int>(SettingsTip.self, "homeOpens", 0)

    var id: String { "halo.tip.settings" }
    var title: Text { Text("Tune the prompter") }
    var message: Text? { Text("Text size, width and how it follows you.") }

    var rules: [Rule] {
        [Rule(Self.homeOpens) { n in
            PredicateExpressions.build_Comparison(lhs: n, rhs: PredicateExpressions.build_Arg(2), op: .greaterThanOrEqual)
        }]
    }
}

@MainActor
enum HaloTips {
    /// TipKit needs a bundle identifier for its store: an unbundled `swift run` goes without tips.
    static private(set) var enabled = false

    static func configure() {
        let args = CommandLine.arguments
        guard Bundle.main.bundleIdentifier != nil, !args.contains(where: { $0.hasPrefix("--snapshot") }) else { return }
        if args.contains("--reset-tips") { try? Tips.resetDatastore() }
        do {
            try Tips.configure([.displayFrequency(.immediate)])
            enabled = true
        } catch {
            return
        }
        // Home opens once per launch, after the opening animation.
        NotificationCenter.default.addObserver(forName: .haloLaunchFinished, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SettingsTip.homeOpens.wrappedValue += 1 }
        }
        if args.contains("--show-tips") { Tips.showAllTipsForTesting() }
    }
}

extension View {
    /// The settings tip on the gear, unless the tour is up (one guide at a time) or TipKit isn't available.
    @ViewBuilder
    func settingsTip(hidden: Bool) -> some View {
        if HaloTips.enabled && !hidden {
            popoverTip(SettingsTip(), arrowEdge: .top)
        } else {
            self
        }
    }
}
