import AppKit
import SwiftUI
import HaloCore

/// `--snapshot-tour=DIR`: renders the real main window (`MainRootView`, sample library, dark) with the tour at
/// each step (tour-1-lens … tour-5-practice) and the finish (tour-6-finish), at 2×. Nothing is saved; the app
/// exits. The caption's Liquid Glass can't be captured by `cacheDisplay`, so it draws a still stand-in here.
@MainActor
enum TourSnapshots {
    static func runIfRequested() {
        guard let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot-tour=") }) else { return }
        let dir = URL(fileURLWithPath: String(arg.dropFirst("--snapshot-tour=".count)), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task { @MainActor in await run(dir) }
    }

    private static func run(_ dir: URL) async {
        let model = AppModel.shared
        ScriptNotes.shared.ephemeral = true
        PracticeLibrary.shared.ephemeral = true
        try? await Task.sleep(for: .milliseconds(400))
        for w in NSApp.windows where w.isVisible { w.orderOut(nil) }
        let docs = SampleScripts.library()
        model.documents = docs
        model.selectedID = docs[0].id
        ReadingProgress.shared.overrideForSnapshot([:])
        HomeStore.shared.overrideForSnapshot(docs: docs, slideApp: nil, mic: nil)
        for t in PracticeLibrary.shared.takes { PracticeLibrary.shared.delete(t) }
        let size = CommandLine.arguments.first { $0.hasPrefix("--snapshot-size=") }
            .flatMap { a -> NSSize? in
                let p = a.dropFirst("--snapshot-size=".count).split(separator: "x").compactMap { Double($0) }
                return p.count == 2 ? NSSize(width: p[0], height: p[1]) : nil
            } ?? HomeSnapshots.size
        let w = HomeSnapshots.window(size: size)
        let tour = TourController.shared
        let names = ["tour-1-lens", "tour-2-library", "tour-3-stage", "tour-4-golive", "tour-5-practice"]
        for (i, name) in names.enumerated() {
            tour.showForSnapshot(i)
            try? await Task.sleep(for: .milliseconds(1200))
            HomeSnapshots.capture(w, to: dir.appendingPathComponent("\(name).png"))
        }
        tour.showForSnapshot(nil)
        try? await Task.sleep(for: .milliseconds(1200))
        HomeSnapshots.capture(w, to: dir.appendingPathComponent("tour-6-finish.png"))
        print("tour snapshots written to \(dir.path)")
        fflush(stdout)
        exit(0)
    }
}
