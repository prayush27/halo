import AppKit
import SwiftUI

// MARK: - Launch hook

/// One call at launch. With `--design-snapshot=DIR`, renders the v2 mockups (launch frames, Home, editor,
/// settings, onboarding, components; light + dark) to PNGs through real windows (`NSHostingView` +
/// `cacheDisplay`, so materials and the real traffic lights render), prints the font report, and quits.
@MainActor
enum HaloDesign {
    static func launch() {
        HaloFonts.register()
        guard let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--design-snapshot=") }) else { return }
        let dir = URL(fileURLWithPath: String(arg.dropFirst("--design-snapshot=".count)), isDirectory: true)
        Task { @MainActor in
            for w in NSApp.windows where w.isVisible { w.orderOut(nil) }
            await DesignSnapshots.render(to: dir)
            print(HaloFonts.report())
            print("design snapshots written to \(dir.path)")
            fflush(stdout)
            exit(0)
        }
    }
}

@MainActor
enum DesignSnapshots {
    static func render(to dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let only = CommandLine.arguments.first { $0.hasPrefix("--design-only=") }.map { String($0.dropFirst(14)) }
        func want(_ name: String) -> Bool { only.map { name.hasPrefix($0) } ?? true }

        if want("launch") {
            for (i, t) in LaunchTimeline.keyFrames.enumerated() {
                await shot(LaunchFrame(t: t), size: LaunchFrame.screen, scheme: .light, chrome: false,
                           to: dir.appendingPathComponent("launch-\(i + 1)-t\(String(format: "%.2f", t)).png"))
            }
        }
        for scheme in [ColorScheme.light, .dark] {
            let tag = scheme == .dark ? "dark" : "light"
            if want("home") {
                await shot(HomeMock(), size: HomeMock.size, scheme: scheme, to: dir.appendingPathComponent("home-\(tag).png"))
                await shot(HomeMock(notchOpen: true), size: HomeMock.size, scheme: scheme, to: dir.appendingPathComponent("home-notch-hover-\(tag).png"))
            }
            if want("editor") { await shot(EditorMockV2(), size: EditorMockV2.size, scheme: scheme, to: dir.appendingPathComponent("editor-\(tag).png")) }
            if want("settings") { await shot(SettingsMock(), size: SettingsMock.size, scheme: scheme, to: dir.appendingPathComponent("settings-\(tag).png")) }
            if want("onboarding") { await shot(OnboardingMock(), size: OnboardingMock.size, scheme: scheme, to: dir.appendingPathComponent("onboarding-1-\(tag).png")) }
            if want("components") {
                await shot(ComponentSheet().padding(40).background(HaloColor.canvas), size: CGSize(width: 1100, height: 640),
                           scheme: scheme, chrome: false, to: dir.appendingPathComponent("components-\(tag).png"))
            }
        }
    }

    /// Hosts `view` in a real window (titled, full-size content, transparent titlebar → real traffic lights),
    /// waits for layout, and captures the window's frame view.
    static func shot<V: View>(_ view: V, size: CGSize, scheme: ColorScheme, chrome: Bool = true, to url: URL) async {
        let style: NSWindow.StyleMask = chrome ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.borderless]
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        w.backgroundColor = HaloColor.canvasNS
        let host = NSHostingView(rootView: view
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, scheme)
            .environment(\.haloSnapshot, true))
        host.sizingOptions = []
        host.safeAreaRegions = []   // draw under the transparent titlebar, like the real full-size-content windows
        w.contentView = host
        w.setContentSize(size)
        w.setFrameOrigin(NSPoint(x: 40, y: 40))
        NSApp.activate()
        if chrome { w.makeKeyAndOrderFront(nil) } else { w.orderFrontRegardless() }
        try? await Task.sleep(for: .milliseconds(700))
        guard let v = w.contentView?.superview ?? w.contentView else { return }
        v.layoutSubtreeIfNeeded()
        v.displayIfNeeded()
        // Always 2× (Retina) regardless of the display the window happens to be on.
        let b = v.bounds
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * 2), pixelsHigh: Int(b.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = b.size
        v.cacheDisplay(in: b, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        w.orderOut(nil)
    }
}

// MARK: - Component sheet

/// Every v2 component in its states.
struct ComponentSheet: View {
    @State private var mode = 0
    @State private var follow = 0
    @State private var on = true
    @State private var off = false

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("Halo").haloText(.voice).foregroundStyle(HaloColor.ink)
                Text("Components, v2").font(HaloType.sf(15)).foregroundStyle(HaloColor.inkSecondary)
            }
            HStack(alignment: .center, spacing: 22) {
                GoLiveButton(isLive: false) {}
                GoLiveButton(isLive: true, elapsed: 41) {}
                Button("New script") {}.buttonStyle(.haloPrimary)
                Button("Import…") {}.buttonStyle(.haloSecondary)
                Button("Skip") {}.buttonStyle(.haloQuiet)
                Button("Read it") {}.buttonStyle(.haloCue)
            }
            HStack(alignment: .center, spacing: 22) {
                HaloSegmented(selection: $mode, options: [.init(0, "Script", glyph: .script), .init(1, "Talking points", glyph: .points)])
                HaloSegmented(selection: $follow, options: [.init(0, "Voice"), .init(1, "Steady"), .init(2, "Manual")], compact: true)
                HStack(spacing: 12) { TallyLight(isLive: false, size: 10); TallyLight(isLive: true, size: 10) }
                HaloRing(lit: true, size: 28, lineWidth: 3, lens: true)
                    .padding(8).background(Circle().fill(Color.black))
                WindowNotch(lit: true)
                Keycap("⌘", "↩")
            }
            HStack(alignment: .top, spacing: 36) {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Show elapsed time", isOn: $on).toggleStyle(.halo)
                    Toggle("Mirror text", isOn: $off).toggleStyle(.halo)
                    HaloLevelMeter(level: 0.72, segments: 14, segmentSize: CGSize(width: 6, height: 6))
                }
                .frame(width: 220)
                HStack(spacing: 22) {
                    Readout("Run time", "4:22"); Readout("Words", "612"); Readout("Pace", "142 wpm")
                }
                VStack(alignment: .leading, spacing: 2) {
                    RundownRow(index: 1, title: "Q3 product update", mode: .script, detail: "Good morning, everyone…", runTime: "4:22", selected: true)
                    RundownRow(index: 2, title: "Investor call — opener", mode: .script, detail: "We started Halo because…", runTime: "2:26", live: true)
                }
                .frame(width: 250)
                CountdownLeader(number: 3, progress: 0.35, size: 96)
            }
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    ScriptPage(lines: Sample.q3Lines, leftOff: 2).frame(width: 190, height: 130)
                    PageCaption(title: "Q3 product update", meta: "4:22 · Edited 2 min ago")
                }
                VStack(alignment: .leading, spacing: 8) {
                    BlankPage(kind: .script).frame(width: 190, height: 130)
                    PageCaption(title: "New script", meta: "⌘N")
                }
                MiniPrompter(lines: Array(Sample.prompterLines.prefix(2)), reading: (0, 5), width: 380, fontSize: 15)
                VStack(alignment: .leading, spacing: 8) {
                    StatusItem(symbol: "eye.slash", text: "Hidden from screen share", ok: true)
                    StatusItem(symbol: "play.rectangle", text: "Keynote is open")
                    StatusItem(symbol: "mic", text: "MacBook Pro Microphone")
                }
            }
        }
    }
}

// MARK: - Sample content

enum Sample {
    static let q3Lines = [
        "Good morning, everyone. Thanks for making the time today — I know Thursdays are full.",
        "[smile — slide 1]",
        "Over the next ten minutes I'll show you what we built this quarter, what we learned, and the one decision we need from you before Friday.",
        "Signups doubled after the redesign. Not a typo: doubled.",
    ]
    static let prompterLines = [
        "Over the next ten minutes I'll show you",
        "what we built this quarter, what we learned,",
        "and the one decision we need from you.",
    ]
    struct Doc { var title: String; var lines: [String]; var points = false; var meta: String }
    static let recents: [Doc] = [
        Doc(title: "Investor call — opener", lines: ["We started Halo because every speaker we know reads off a second screen and looks away from the room.", "So we put the script where the camera is."], meta: "2:26 · Yesterday"),
        Doc(title: "All-hands talking points", lines: ["Why this quarter mattered", "Signups doubled after the redesign", "What surprised us about onboarding", "Hiring plan for platform"], points: true, meta: "6 points · Monday"),
        Doc(title: "Wedding toast", lines: ["For those who don't know me, I'm Sam — I've known Priya since we were both terrible at chemistry.", "[pause]", "She was worse."], meta: "3:05 · Nov 12"),
        Doc(title: "Podcast intro, ep. 41", lines: ["Welcome back. Today's guest built a company out of a garage in Pune and a very stubborn spreadsheet."], meta: "0:48 · Nov 9"),
        Doc(title: "Welcome to Halo", lines: ["This is Halo. It sits under your camera and follows your voice.", "Read this out loud and watch it keep up."], meta: "0:51 · Nov 2"),
        Doc(title: "Thesis defense — intro", lines: ["Thank you to the committee. My work asks a simple question about a messy system:", "how do cities decide where the buses go?"], meta: "5:40 · Oct 28"),
        Doc(title: "Sales demo", lines: ["Let me show you the part everyone asks about first.", "[share screen]"], meta: "4:12 · Oct 20"),
    ]
}
