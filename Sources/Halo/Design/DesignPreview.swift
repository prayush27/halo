import AppKit
import SwiftUI

// MARK: - Launch hook

/// One call at launch: registers the bundled fonts and, with `--design-snapshot=DIR`, renders the design
/// board (light + dark) and component close-ups to PNGs, prints a font report, and quits.
@MainActor
enum HaloDesign {
    static func launch() {
        HaloFonts.register()
        guard let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--design-snapshot=") }) else { return }
        let dir = URL(fileURLWithPath: String(arg.dropFirst("--design-snapshot=".count)), isDirectory: true)
        DispatchQueue.main.async {
            DesignSnapshots.render(to: dir)
            print(HaloFonts.report())
            print("design snapshots written to \(dir.path)")
            NSApp.terminate(nil)
        }
    }
}

@MainActor
enum DesignSnapshots {
    static func render(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for scheme in [ColorScheme.light, .dark] {
            let tag = scheme == .dark ? "dark" : "light"
            write(DesignBoard(), scheme: scheme, to: dir.appendingPathComponent("design-board-\(tag).png"))
            write(EditorMock().frame(width: 1120, height: 680), scheme: scheme,
                  to: dir.appendingPathComponent("design-editor-\(tag).png"))
            write(ComponentSheet().padding(32).background(HaloColor.canvas), scheme: scheme,
                  to: dir.appendingPathComponent("design-components-\(tag).png"))
        }
    }

    static func write<V: View>(_ view: V, scheme: ColorScheme, to url: URL) {
        let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)!
        appearance.performAsCurrentDrawingAppearance {
            let r = ImageRenderer(content: view.environment(\.colorScheme, scheme))
            r.scale = 2
            guard let cg = r.cgImage else { NSLog("[Halo] render failed: %@", url.lastPathComponent); return }
            try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: url)
        }
    }
}

// MARK: - Board

/// Everything in one sheet: the editor composition, palette, type scale, components.
struct DesignBoard: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: HaloSpace.xxl) {
            HStack(alignment: .lastTextBaseline, spacing: HaloSpace.l) {
                Text("Halo").font(HaloType.display(64)).tracking(-1.2).foregroundStyle(HaloColor.ink)
                Text("studio manuscript").font(HaloType.display(30, italic: true)).foregroundStyle(HaloColor.inkSecondary)
                Spacer()
                SlateLabel("Design system · v1 · \(scheme == .dark ? "dark" : "light")")
            }
            EditorMock().frame(width: 1120, height: 680)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(HaloColor.hairlineStrong))
            HStack(alignment: .top, spacing: HaloSpace.xxl) {
                Palette().frame(width: 520, alignment: .leading)
                TypeScale()
            }
            ComponentSheet()
        }
        .padding(48)
        .frame(width: 1216)
        .background(HaloColor.canvas)
    }
}

private struct Palette: View {
    private let swatches: [(String, Color)] = [
        ("canvas", HaloColor.canvas), ("chrome", HaloColor.chrome), ("page", HaloColor.page),
        ("raised", HaloColor.raised), ("well", HaloColor.well), ("ink", HaloColor.ink),
        ("ink 2", HaloColor.inkSecondary), ("ink 3", HaloColor.inkTertiary),
        ("cue", HaloColor.cue), ("cue ink", HaloColor.cueInk), ("tally", HaloColor.tally),
        ("covered", HaloColor.covered), ("skipped", HaloColor.skipped), ("danger", HaloColor.danger),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: HaloSpace.m) {
            SlateLabel("Palette")
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(64), spacing: 10), count: 7), alignment: .leading, spacing: 12) {
                ForEach(swatches, id: \.0) { name, c in
                    VStack(alignment: .leading, spacing: 5) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(c)
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(HaloColor.hairline))
                            .frame(width: 64, height: 40)
                        Text(name).font(HaloType.mono(9.5)).foregroundStyle(HaloColor.inkSecondary)
                    }
                }
            }
            Text("Gold means *your place*. Red means *you're live*. Nothing else gets colour.")
                .font(HaloType.manuscript(15, italic: false)).foregroundStyle(HaloColor.inkSecondary)
        }
    }
}

private struct TypeScale: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SlateLabel("Type")
            Text("You're on in three.").haloText(.hero).foregroundStyle(HaloColor.ink)
            Text("Rehearsal, take two").haloText(.headline).foregroundStyle(HaloColor.ink)
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("Instrument Sans for the interface").haloText(.heading)
                Text("13 regular").haloText(.body).foregroundStyle(HaloColor.inkSecondary)
            }.foregroundStyle(HaloColor.ink)
            Text("Newsreader is for the words you'll actually say out loud.")
                .haloText(.manuscript).foregroundStyle(HaloColor.ink)
            Text("[pause — let the number land]").haloText(.direction).foregroundStyle(HaloColor.inkTertiary)
            HStack(spacing: 18) {
                SlateLabel("Run time")
                Text("04:12").haloText(.readout).foregroundStyle(HaloColor.ink)
                Text("612 words · 142 wpm").haloText(.numeric).foregroundStyle(HaloColor.inkSecondary)
            }
        }
    }
}

/// Every component in its states.
struct ComponentSheet: View {
    @State private var mode = 0
    @State private var follow = 0
    @State private var on = true
    @State private var off = false

    var body: some View {
        VStack(alignment: .leading, spacing: HaloSpace.xl) {
            SlateLabel("Components")
            HStack(alignment: .center, spacing: HaloSpace.xl) {
                GoLiveButton(isLive: false) {}
                GoLiveButton(isLive: true, elapsed: 41) {}
                HStack(spacing: 14) { TallyLight(isLive: false, size: 12); TallyLight(isLive: true, size: 12) }
                Keycap("⌘", "↩")
                Keycap("⌥", "Space")
            }
            HStack(alignment: .center, spacing: HaloSpace.xl) {
                HaloSegmented(selection: $mode, options: [.init(0, "Script", glyph: .script), .init(1, "Talking points", glyph: .points)])
                HaloSegmented(selection: $follow, options: [.init(0, "Voice"), .init(1, "Steady"), .init(2, "Manual")], compact: true)
                Button("Import…") {}.buttonStyle(.haloSecondary)
                Button("Done") {}.buttonStyle(.haloPrimary)
                Button("Read it out loud") {}.buttonStyle(.haloCue)
                Button("Skip") {}.buttonStyle(.haloQuiet)
            }
            HStack(alignment: .top, spacing: HaloSpace.xxl) {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Show timer", isOn: $on).toggleStyle(.halo)
                    Toggle("Mirror text", isOn: $off).toggleStyle(.halo)
                }
                .frame(width: 210)
                VStack(alignment: .leading, spacing: 10) {
                    HaloLevelMeter(level: 0.72)
                    HStack(spacing: 16) {
                        Readout("Words", "612"); Readout("Run time", "4:22"); Readout("Pace", "142", valueColor: HaloColor.cueInk)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        CueMark(size: 10)
                        ModeGlyph(kind: .script, size: 14).foregroundStyle(HaloColor.ink)
                        ModeGlyph(kind: .points, size: 14).foregroundStyle(HaloColor.ink)
                    }
                    RundownRow(index: 3, title: "Q3 product update", mode: .script, detail: "Script · 612 words", runTime: "4:22", selected: true)
                        .frame(width: 250)
                }
                CountdownLeader(number: 3, progress: 0.62, size: 112)
            }
            StageDirection(slate: "Empty stage", line: "Enter, stage left: your first script.",
                           note: "Write it here, paste it, or drop a Keynote file on this window.") {
                Button("New script") {}.buttonStyle(.haloPrimary)
                Button("Import…") {}.buttonStyle(.haloSecondary)
            }
            .frame(maxWidth: .infinity)
            .haloSurface(.page)
        }
    }
}

// MARK: - Editor composition (reference for the screen implementer)

/// A static mock of the main window in the new direction. Not wired to the model; it exists so the
/// direction can be judged as a whole and so the implementer has a pixel reference.
struct EditorMock: View {
    @State private var mode = 0
    @State private var follow = 0

    private let rundown: [(String, ModeGlyph.Kind, String, String)] = [
        ("Welcome to Halo", .script, "Script · 118 words", "0:51"),
        ("Investor call — opener", .script, "Script · 340 words", "2:26"),
        ("Q3 product update", .script, "Script · 612 words", "4:22"),
        ("All-hands talking points", .points, "Talking points · 6", "—"),
        ("", .script, "Script · empty", "0:00"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 268)
            HaloRule(vertical: true)
            VStack(spacing: 0) {
                titleStrip
                manuscript.padding(.horizontal, 28).padding(.bottom, 16)
                HaloRule()
                transport
            }
            .background(HaloColor.canvas)
        }
        .background(HaloColor.canvas)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Circle().fill(Color(nsColor: .systemRed)).frame(width: 12, height: 12)
                Circle().fill(Color(nsColor: .systemYellow)).frame(width: 12, height: 12)
                Circle().fill(Color(nsColor: .systemGreen)).frame(width: 12, height: 12)
            }
            .opacity(0.9).padding(.leading, 16).padding(.top, 16)
            HStack(alignment: .firstTextBaseline) {
                Text("Halo").font(HaloType.display(26)).foregroundStyle(HaloColor.ink)
                Spacer()
                Keycap("⌘", "N")
            }
            .padding(.horizontal, 18).padding(.top, 18)
            HStack {
                SlateLabel("Rundown")
                Spacer()
                SlateLabel("5 scripts · 8:39")
            }
            .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 8)
            VStack(spacing: 2) {
                ForEach(Array(rundown.enumerated()), id: \.offset) { i, r in
                    RundownRow(index: i + 1, title: r.0, mode: r.1, detail: r.2, runTime: r.3, selected: i == 2)
                }
            }
            .padding(.horizontal, 10)
            Spacer()
            HStack(spacing: 8) {
                TallyLight(isLive: false, size: 7)
                Text("Hidden from screen share").font(HaloType.ui(11.5)).foregroundStyle(HaloColor.inkSecondary)
                Spacer()
                Text("Check").font(HaloType.ui(11.5, .medium)).foregroundStyle(HaloColor.cueInk)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .overlay(alignment: .top) { HaloRule() }
        }
        .haloSurface(.chrome)
    }

    private var titleStrip: some View {
        HStack(spacing: 10) {
            SlateLabel("Script 03 · edited 2 min ago")
            Spacer()
            Button("Import…") {}.buttonStyle(HaloButtonStyle(kind: .quiet, compact: true))
            Button("Follow slides") {}.buttonStyle(HaloButtonStyle(kind: .quiet, compact: true))
            Button("Am I hidden?") {}.buttonStyle(HaloButtonStyle(kind: .quiet, compact: true))
        }
        .padding(.horizontal, 28).frame(height: 52)
    }

    private var manuscript: some View {
        let paras: [(String, String, Bool, Bool)] = [
            ("0:00", "Good morning, everyone. Thanks for making the time today — I know Thursdays are full.", false, false),
            ("", "[smile — slide 1]", true, false),
            ("0:09", "Over the next ten minutes I'll show you what we built this quarter, what we learned along the way, and the one decision we need from you before Friday.", false, true),
            ("0:24", "Signups doubled after the redesign. Not a typo: doubled. And most of that came in the two weeks after we cut onboarding from five screens to one.", false, false),
            ("", "[pause — let the number land]", true, false),
            ("0:38", "Which brings me to what surprised us.", false, false),
        ]
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Q3 product update").haloText(.title).foregroundStyle(HaloColor.ink)
                    .padding(.leading, 64).padding(.bottom, 6)
                Text("For the leadership sync · Thursday").font(HaloType.ui(12.5)).foregroundStyle(HaloColor.inkTertiary)
                    .padding(.leading, 64).padding(.bottom, 22)
                ForEach(Array(paras.enumerated()), id: \.offset) { _, p in
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        ZStack(alignment: .trailing) {
                            Text(p.0).font(HaloType.mono(10.5)).foregroundStyle(p.3 ? HaloColor.cueInk : HaloColor.inkTertiary)
                        }
                        .frame(width: 40, alignment: .trailing)
                        Group { if p.3 { CueMark(size: 8) } else { Color.clear.frame(width: 6.4, height: 8) } }
                            .padding(.leading, 9).padding(.trailing, 9)
                        Text(p.1)
                            .haloText(p.2 ? .direction : .manuscript)
                            .foregroundStyle(p.2 ? HaloColor.inkTertiary : HaloColor.ink)
                            .frame(maxWidth: HaloSpace.measure, alignment: .leading)
                    }
                    .padding(.bottom, p.2 ? 12 : 16)
                }
            }
            .padding(.top, 34).padding(.trailing, 40).padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: .infinity, alignment: .top).clipped()
        .haloSurface(.page)
    }

    private var transport: some View {
        HStack(spacing: 22) {
            HaloSegmented(selection: $mode, options: [.init(0, "Script", glyph: .script), .init(1, "Talking points", glyph: .points)])
            HStack(spacing: 22) {
                Readout("Words", "612")
                Readout("Run time", "4:22")
                VStack(alignment: .leading, spacing: 3) {
                    SlateLabel("Follow")
                    HaloSegmented(selection: $follow, options: [.init(0, "Voice"), .init(1, "Steady"), .init(2, "Manual")], compact: true)
                }
            }
            Spacer()
            GoLiveButton(isLive: false) {}
        }
        .padding(.horizontal, 24).frame(height: 72)
        .haloSurface(.chrome)
    }
}
