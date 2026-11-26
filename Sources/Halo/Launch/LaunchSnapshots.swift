import AppKit
import SwiftUI

/// `--snapshot-launch=DIR`: renders the launch canvas as frame sequences over a stand-in desktop (wallpaper,
/// menu bar, and a black hardware notch, which the real screen supplies) for a notched MacBook and a display
/// without a notch. Sample library from `HomeSnapshots`. Exits when done.
@MainActor
enum LaunchSnapshots {
    static func runIfRequested() {
        guard let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot-launch=") }) else { return }
        let dir = URL(fileURLWithPath: String(arg.dropFirst("--snapshot-launch=".count)), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task { @MainActor in await run(dir) }
    }

    private static func run(_ dir: URL) async {
        for w in NSApp.windows where w.isVisible { w.orderOut(nil) }
        ScriptNotes.shared.ephemeral = true
        let docs = HomeSnapshots.sampleDocs()
        AppModel.shared.documents = docs
        ScriptNotes.shared[docs[0].id] = "For the leadership sync on Thursday"
        ReadingProgress.shared.overrideForSnapshot([docs[0].id: .init(word: 22, total: 54, at: Date())])
        HomeStore.shared.overrideForSnapshot(docs: docs, slideApp: .keynote, mic: "MacBook Pro Microphone")
        let words = LaunchController.openingWords()

        let buttons = [CGRect(x: 13, y: 7, width: 14, height: 14), CGRect(x: 33, y: 7, width: 14, height: 14),
                       CGRect(x: 53, y: 7, width: 14, height: 14)]
        let mbp = CGSize(width: 1512, height: 982)
        let notched = LaunchGeometry(size: mbp, notch: CGRect(x: (1512 - 185) / 2, y: 0, width: 185, height: 32), menuBar: 37,
                                     window: CGRect(x: (1512 - 1180) / 2, y: 110, width: 1180, height: 780), buttons: buttons)
        let plain = LaunchGeometry(size: CGSize(width: 1440, height: 900), notch: nil, menuBar: 24,
                                   window: CGRect(x: (1440 - 1180) / 2, y: 70, width: 1180, height: 780), buttons: buttons)
        let only = CommandLine.arguments.first { $0.hasPrefix("--launch-times=") }
            .map { $0.dropFirst(15).split(separator: ",").compactMap { Double($0) } }
        let times = only ?? [0.10, 0.26, 0.38, 0.46, 0.60, 0.72, 0.86, 0.94, 1.04, 1.12, 1.22, 1.34, 1.50, 1.66, 1.75]
        for (tag, geo) in [("notch", notched), ("plain", plain)] {
            for scheme in [ColorScheme.light, .dark] where tag == "notch" || scheme == .light {
                for t in times {
                    let name = "launch-\(tag)-\(scheme == .dark ? "dark-" : "")t\(String(format: "%.2f", t)).png"
                    let view = ZStack(alignment: .topLeading) {
                        Wallpaper()
                        menuBar(geo)
                        LaunchCanvas(t: t, geo: geo, words: words) { HomeView(interactive: false) }
                        if let n = geo.notch {
                            // The hardware notch: no pixels there, so it is always black.
                            NotchShape(shoulder: 6, bottomRadius: 9).fill(Color.black)
                                .frame(width: n.width + 12, height: n.height).position(x: n.midX, y: n.midY)
                        }
                    }
                    await DesignSnapshots.shot(view.environmentObject(AppModel.shared), size: geo.size, scheme: scheme, chrome: false,
                                               to: dir.appendingPathComponent(name))
                }
            }
        }
        print("launch snapshots written to \(dir.path)")
        fflush(stdout)
        exit(0)
    }

    private static func menuBar(_ geo: LaunchGeometry) -> some View {
        HStack(spacing: 20) {
            Image(systemName: "apple.logo").font(.system(size: 14, weight: .medium))
            Text("Finder").font(.system(size: 13, weight: .bold))
            ForEach(["File", "Edit", "View", "Go", "Window", "Help"], id: \.self) { Text($0).font(.system(size: 13)) }
            Spacer()
            Image(systemName: "wifi").font(.system(size: 13))
            Text("Tue 9:41 AM").font(.system(size: 13))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20).frame(width: geo.size.width, height: geo.menuBar)
        .background(Color.black.opacity(0.12))
    }
}
