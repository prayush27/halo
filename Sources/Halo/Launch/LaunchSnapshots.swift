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
        // The main window at its default size (MainWindow.defaultSize), placed the way NSWindow.center() does:
        // centred across, a little above centre down. Traffic lights where macOS 26 draws them.
        let win = MainWindow.defaultSize
        let buttons = [CGRect(x: 9, y: 9, width: 14, height: 14), CGRect(x: 32, y: 9, width: 14, height: 14),
                       CGRect(x: 55, y: 9, width: 14, height: 14)]
        func centred(_ screen: CGSize, menuBar: CGFloat) -> CGRect {
            let free = screen.height - menuBar - win.height
            return CGRect(x: (screen.width - win.width) / 2, y: menuBar + free / 3, width: win.width, height: win.height)
        }
        let mbp = CGSize(width: 1512, height: 982)
        let notched = LaunchGeometry(size: mbp, notch: CGRect(x: (1512 - 185) / 2, y: 0, width: 185, height: 32), menuBar: 37,
                                     window: centred(mbp, menuBar: 37), buttons: buttons)
        let plainSize = CGSize(width: 1440, height: 900)
        let plain = LaunchGeometry(size: plainSize, notch: nil, menuBar: 24,
                                   window: centred(plainSize, menuBar: 24), buttons: buttons)
        let only = CommandLine.arguments.first { $0.hasPrefix("--launch-times=") }
            .map { $0.dropFirst(15).split(separator: ",").compactMap { Double($0) } }
        let times = only ?? LaunchCurves.keyFrames + [LaunchCurves.total]
        for (tag, geo) in [("notch", notched), ("plain", plain)] {
            for scheme in [ColorScheme.light, .dark] where tag == "notch" || scheme == .light {
                for t in times {
                    let name = "launch-\(tag)-\(scheme == .dark ? "dark-" : "")t\(String(format: "%.2f", t)).png"
                    let view = ZStack(alignment: .topLeading) {
                        Wallpaper()
                        menuBar(geo)
                        LaunchCanvas(t: t, geo: geo) { HomeView(interactive: false) }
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
