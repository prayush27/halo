import AppKit
import SwiftUI

// Pixel references for the v2 screens (DESIGN-v2 §7). Static, not wired to AppModel. Implementers build the
// real screens from these + the components; `--design-snapshot=DIR` renders them.

// MARK: - Home

struct HomeMock: View {
    static let size = CGSize(width: 1180, height: 780)
    /// The window notch hovered: it drops open into a live preview of the prompter.
    var notchOpen = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .top) {
            HaloColor.canvas
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 44) {
                    continueSection
                    scriptsSection
                }
                .padding(.horizontal, 48)
                .padding(.top, 76)
                .padding(.bottom, 40)
            }
            .scrollDisabled(true)
            toolbar
        }
    }

    private var toolbar: some View {
        ZStack(alignment: .top) {
            if notchOpen {
                MiniPrompter(lines: ["Over the next ten minutes I'll show you", "what we built this quarter, what we learned,"],
                             reading: (0, 0), width: 452, fontSize: 17, shoulder: 9, elapsed: nil,
                             status: "Click to go live  ⌘↩", lit: false)
                    .shadow(color: .black.opacity(scheme == .dark ? 0.6 : 0.25), radius: 18, y: 8)
                    .zIndex(2)
            } else {
                WindowNotch(lit: false)
            }
            HStack(spacing: 10) {
                Spacer()
                StatusItem(symbol: "eye.slash", text: "Hidden from screen share", ok: true)
                    .padding(.horizontal, 12).frame(height: 30)
                    .haloGlass(in: Capsule())
                GlassIconButton(symbol: "magnifyingglass", size: 30)
                GlassIconButton(symbol: "gearshape", size: 30)
            }
            .padding(.trailing, 14).padding(.top, 11)
        }
    }

    private var continueSection: some View {
        HStack(alignment: .top, spacing: 40) {
            ScriptPage(lines: Sample.q3Lines, leftOff: 2, size: 18, padding: 32)
                .frame(width: 610, height: 296)
            VStack(alignment: .leading, spacing: 0) {
                Text("Continue where you left off").font(HaloType.sf(13, .medium)).foregroundStyle(HaloColor.haloInk)
                    .padding(.bottom, 8)
                Text("Q3 product update").haloText(.headline).foregroundStyle(HaloColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("For the leadership sync on Thursday").font(HaloType.sf(13)).foregroundStyle(HaloColor.inkSecondary)
                    .padding(.top, 5)
                HStack(spacing: 28) {
                    Readout("Run time", "4:22")
                    Readout("Words", "612")
                    Readout("Read so far", "41%")
                }
                .padding(.top, 24)
                HStack(spacing: 10) {
                    GoLiveButton(isLive: false) {}
                    Button("Edit") {}.buttonStyle(.haloSecondary)
                }
                .padding(.top, 28)
                Spacer(minLength: 16)
                VStack(alignment: .leading, spacing: 7) {
                    StatusItem(symbol: "play.rectangle", text: "Keynote is open. Slides will follow along.", ok: true)
                    StatusItem(symbol: "mic", text: "MacBook Pro Microphone")
                }
            }
            .frame(height: 296, alignment: .topLeading)
            Spacer(minLength: 0)
        }
    }

    private var scriptsSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Text("Scripts").haloText(.title).foregroundStyle(HaloColor.ink)
                Spacer()
                HStack(spacing: 4) {
                    Text("Recent")
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }
                .font(HaloType.sf(12.5, .medium)).foregroundStyle(HaloColor.inkSecondary)
            }
            let cols = Array(repeating: GridItem(.fixed(196), spacing: 22, alignment: .topLeading), count: 5)
            LazyVGrid(columns: cols, alignment: .leading, spacing: 26) {
                tile(BlankPage(kind: .script), "New script", "⌘N")
                tile(BlankPage(kind: .points), "New talking points", "⇧⌘N")
                tile(importDrop, "Import", "Keynote, PowerPoint, Word, text")
                ForEach(Array(Sample.recents.prefix(7).enumerated()), id: \.offset) { _, d in
                    tile(ScriptPage(lines: d.lines, points: d.points), d.title, d.meta)
                }
            }
        }
    }

    private func tile<P: View>(_ page: P, _ title: String, _ meta: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            page.frame(width: 196, height: 128)
            PageCaption(title: title, meta: meta)
        }
    }

    private var importDrop: some View {
        let s = RoundedRectangle(cornerRadius: HaloRadius.page, style: .continuous)
        return VStack(spacing: 8) {
            Image(systemName: "arrow.down.doc").font(.system(size: 20, weight: .regular))
                .foregroundStyle(HaloColor.inkSecondary)
            Text("Drop a file").font(HaloType.sf(12)).foregroundStyle(HaloColor.inkSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(s.strokeBorder(HaloColor.hairlineStrong, style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
    }
}

// MARK: - Editor

struct EditorMockV2: View {
    static let size = CGSize(width: 1180, height: 780)
    @State private var mode = 0
    @Environment(\.colorScheme) private var scheme

    private let docs: [(String, String, String)] = [
        ("Q3 product update", "4:22", "Good morning, everyone. Thanks for…"),
        ("Investor call — opener", "2:26", "We started Halo because every…"),
        ("All-hands talking points", "6 points", "Why this quarter mattered"),
        ("Wedding toast", "3:05", "For those who don't know me…"),
        ("Podcast intro, ep. 41", "0:48", "Welcome back. Today's guest…"),
        ("Welcome to Halo", "0:51", "This is Halo. It sits under…"),
        ("Thesis defense — intro", "5:40", "Thank you to the committee."),
    ]

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 268)
                .padding(8)
            page
        }
        .background(HaloColor.canvas)
        .overlay(alignment: .top) { toolbar }
    }

    private var sidebar: some View {
        let s = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 40)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11.5, weight: .medium))
                Text("Search").font(HaloType.sf(12.5))
                Spacer()
            }
            .foregroundStyle(HaloColor.inkTertiary)
            .padding(.horizontal, 10).frame(height: 28)
            .background(Capsule().fill(HaloColor.well))
            .padding(.horizontal, 10).padding(.bottom, 12)
            VStack(spacing: 1) {
                ForEach(Array(docs.enumerated()), id: \.offset) { i, d in
                    RundownRow(index: i, title: d.0, mode: .script, detail: d.2, runTime: d.1, selected: i == 0)
                }
            }
            .padding(.horizontal, 6)
            Spacer()
            HStack {
                StatusItem(symbol: "eye.slash", text: "Hidden from screen share", ok: true)
                Spacer()
            }
            .padding(14)
        }
        .background(s.fill(scheme == .dark ? Color(white: 0.13) : Color(white: 0.955)))
        .overlay(s.strokeBorder(HaloColor.hairline))
        .shadow(color: .black.opacity(scheme == .dark ? 0.3 : 0.06), radius: 8, y: 2)
    }

    private var toolbar: some View {
        ZStack(alignment: .top) {
            WindowNotch(lit: false)
            HStack(spacing: 10) {
                Spacer().frame(width: 284 + 4)
                GlassIconButton(symbol: "chevron.left", size: 30)
                Text("Scripts").font(HaloType.sf(13, .medium)).foregroundStyle(HaloColor.inkSecondary)
                Spacer()
                HaloSegmented(selection: $mode, options: [.init(0, "Script", glyph: .script), .init(1, "Talking points", glyph: .points)])
                    .padding(2)
                    .haloGlass(in: Capsule())
                HStack(spacing: 5) {
                    Image(systemName: "waveform").font(.system(size: 11.5, weight: .medium))
                    Text("Follow voice").font(HaloType.sf(12.5, .medium))
                    Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold)).foregroundStyle(HaloColor.inkTertiary)
                }
                .foregroundStyle(HaloColor.ink)
                .padding(.horizontal, 12).frame(height: 30)
                .haloGlass(in: Capsule())
                GoLiveButton(isLive: false) {}
            }
            .padding(.trailing, 14).padding(.top, 10)
        }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Q3 product update").haloText(.pageTitle).foregroundStyle(HaloColor.ink)
            Text("For the leadership sync on Thursday").font(HaloType.sf(13)).foregroundStyle(HaloColor.inkSecondary)
                .padding(.top, 6).padding(.bottom, 30)
            paragraph("Good morning, everyone. Thanks for making the time today — I know Thursdays are full.")
            direction("[smile — slide 1]")
            paragraph("Over the next ten minutes I'll show you what we built this quarter, what we learned along the way, and the one decision we need from you before Friday.", leftOff: true)
            paragraph("Signups doubled after the redesign. Not a typo: doubled. And most of that came in the two weeks after we cut onboarding from five screens to one.")
            direction("[pause — let the number land]")
            paragraph("Which brings me to what surprised us.")
            Spacer()
        }
        .frame(maxWidth: HaloSpace.measure, alignment: .leading)
        .padding(.top, 92)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(HaloColor.page)
        .overlay(alignment: .bottom) {
            Text("612 words  ·  About 4 min  ·  Edited 2 min ago")
                .font(HaloType.sf(11.5)).monospacedDigit().foregroundStyle(HaloColor.inkTertiary)
                .padding(.bottom, 16)
        }
    }

    private func paragraph(_ s: String, leftOff: Bool = false) -> some View {
        Text(s).haloText(.manuscript).foregroundStyle(HaloColor.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 18)
            .overlay(alignment: .topLeading) {
                if leftOff { CueMark(size: 10).offset(x: -22, y: 6) }
            }
    }

    private func direction(_ s: String) -> some View {
        Text(s).haloText(.direction).foregroundStyle(HaloColor.inkTertiary).padding(.bottom, 18)
    }
}

// MARK: - Settings

struct SettingsMock: View {
    static let size = CGSize(width: 820, height: 600)
    @State private var face = 0
    @State private var size: Double = 0.55
    @State private var width: Double = 0.4
    @State private var mirror = false
    @State private var timer = true
    @Environment(\.colorScheme) private var scheme

    private let panes: [(String, String)] = [
        ("text.alignleft", "Prompter"), ("waveform", "Voice"), ("play.rectangle", "Slides"),
        ("keyboard", "Shortcuts"), ("eye.slash", "Privacy"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Color.clear.frame(height: 44)
                ForEach(Array(panes.enumerated()), id: \.offset) { i, p in
                    HStack(spacing: 9) {
                        Image(systemName: p.0).font(.system(size: 12.5, weight: .medium)).frame(width: 18)
                            .foregroundStyle(i == 0 ? HaloColor.ink : HaloColor.inkSecondary)
                        Text(p.1).font(HaloType.sf(13, i == 0 ? .semibold : .regular)).foregroundStyle(HaloColor.ink)
                        Spacer()
                    }
                    .padding(.horizontal, 10).frame(height: 30)
                    .background { if i == 0 { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HaloColor.ink.opacity(0.07)) } }
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(width: 200)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(scheme == .dark ? Color(white: 0.13) : Color(white: 0.955)).padding(8))

            VStack(alignment: .leading, spacing: 18) {
                Text("Prompter").haloText(.title).foregroundStyle(HaloColor.ink).padding(.top, 46)
                preview
                VStack(spacing: 0) {
                    row("Text size") { Slider(value: $size).controlSize(.small).frame(width: 220).tint(HaloColor.ink) }
                    HaloRule().padding(.leading, 16)
                    row("Typeface") {
                        HaloSegmented(selection: $face, options: [.init(0, "Rounded"), .init(1, "Serif"), .init(2, "Legible")], compact: true)
                    }
                    HaloRule().padding(.leading, 16)
                    row("Width") { Slider(value: $width).controlSize(.small).frame(width: 220).tint(HaloColor.ink) }
                }
                .haloSurface(.panel)
                VStack(spacing: 0) {
                    row(nil) { Toggle("Show elapsed time", isOn: $timer).toggleStyle(.halo) }
                    HaloRule().padding(.leading, 16)
                    row(nil) { Toggle("Mirror text for a beam-splitter glass", isOn: $mirror).toggleStyle(.halo) }
                }
                .haloSurface(.panel)
                Spacer()
            }
            .padding(.horizontal, 28)
        }
        .background(HaloColor.canvas)
    }

    private var preview: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.15, green: 0.2, blue: 0.33), Color(red: 0.32, green: 0.25, blue: 0.38)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Rectangle().fill(Color.black.opacity(0.25)).frame(height: 20)
            MiniPrompter(lines: Array(Sample.prompterLines.prefix(2)), reading: (0, 4), width: 400, fontSize: 16, shoulder: 9)
        }
        .frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: HaloRadius.panel, style: .continuous))
    }

    private func row<C: View>(_ label: String?, @ViewBuilder _ control: () -> C) -> some View {
        HStack {
            if let label { Text(label).font(HaloType.sf(13)).foregroundStyle(HaloColor.ink); Spacer() }
            control()
        }
        .padding(.horizontal, 16).frame(height: 44)
    }
}

// MARK: - Onboarding (scene 1)

struct OnboardingMock: View {
    static let size = CGSize(width: 780, height: 480)

    var body: some View {
        ZStack(alignment: .top) {
            HaloColor.canvas
            MiniPrompter(lines: ["Read your script while", "looking at the camera."], reading: (1, 2), width: 540, fontSize: 25,
                         shoulder: 12, elapsed: "0:04")
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                Text("Your script, right under the camera.").haloText(.hero).foregroundStyle(HaloColor.ink)
                Text("Halo follows your voice word by word, so your eyes stay on the lens. Nobody watching your screen share can see it.")
                    .font(HaloType.sf(15)).foregroundStyle(HaloColor.inkSecondary).lineSpacing(3)
                    .frame(maxWidth: 520, alignment: .leading)
                    .padding(.top, 10)
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        ForEach(0..<4, id: \.self) { i in
                            Capsule().fill(i == 0 ? HaloColor.ink : HaloColor.hairlineStrong).frame(width: i == 0 ? 16 : 6, height: 6)
                        }
                    }
                    Spacer()
                    Button("Skip") {}.buttonStyle(.haloQuiet)
                    Button("Set up the microphone") {}.buttonStyle(.haloPrimary)
                }
                .padding(.top, 34)
            }
            .padding(.horizontal, 48).padding(.bottom, 36)
        }
    }
}

// MARK: - Launch

/// Key times (seconds) and curves for the opening animation (DESIGN-v2 §7.1). Pure functions of `t`, so the
/// real thing is a `TimelineView(.animation)` driving `LaunchFrame(t:)` and the renders are exact frames.
enum LaunchTimeline {
    static let total: Double = 1.75
    static let keyFrames: [Double] = [0.26, 0.46, 0.72, 0.94, 1.12, 1.75]

    static func clamp(_ x: Double) -> Double { max(0, min(1, x)) }
    static func phase(_ t: Double, _ start: Double, _ dur: Double) -> Double { clamp((t - start) / dur) }
    static func easeOut(_ x: Double) -> Double { 1 - pow(1 - x, 3) }
    static func easeInOut(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
    /// Under-damped spring step response normalised to settle at 1 (bounce ≈ 0.12).
    static func spring(_ x: Double) -> Double {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        let z = 0.66, w = 7.0
        let wd = w * sqrt(1 - z * z)
        return 1 - exp(-z * w * x) * (cos(wd * x) + (z * w / wd) * sin(wd * x))
    }

    // Phases.
    static func ring(_ t: Double) -> Double { easeInOut(phase(t, 0.06, 0.40)) }        // ring draws around the camera
    static func notch(_ t: Double) -> Double { spring(phase(t, 0.44, 0.42)) }          // notch grows into the prompter
    static func bloom(_ t: Double) -> Double { spring(phase(t, 0.80, 0.62)) }          // prompter blooms into the window
    static func paper(_ t: Double) -> Double { easeInOut(phase(t, 0.94, 0.34)) }       // light spreads from the ring
    static func content(_ t: Double) -> Double { easeOut(phase(t, 1.16, 0.45)) }       // home content settles in
}

/// One frame of the launch on a stand-in desktop (screen-size canvas with menu bar + hardware notch).
struct LaunchFrame: View {
    var t: Double
    static let screen = CGSize(width: 1512, height: 945)
    static let hwNotch = CGSize(width: 196, height: 32)
    static let window = CGRect(x: (1512 - 1080) / 2, y: 128, width: 1080, height: 714)

    var body: some View {
        let L = LaunchTimeline.self
        let ring = L.ring(t), grow = L.notch(t), bloom = L.bloom(t), content = L.content(t)
        let S = Self.screen, N = Self.hwNotch, W = Self.window
        // The prompter rect (grown notch).
        let pW = N.width + (480 - N.width) * grow, pH = N.height + (108 - N.height) * grow
        let pill = CGRect(x: (S.width - pW) / 2, y: 0, width: pW, height: pH)
        // Bloom: prompter rect → window rect.
        let r = CGRect(x: pill.minX + (W.minX - pill.minX) * bloom, y: pill.minY + (W.minY - pill.minY) * bloom,
                       width: pill.width + (W.width - pill.width) * bloom, height: pill.height + (W.height - pill.height) * bloom)
        let paper = L.paper(t)
        // The ring: at the camera, then rides down to the window's own notch.
        let ringY = 16 + (W.minY + 13 - 16) * bloom
        let ringSize = 20 - 9 * bloom

        return ZStack(alignment: .topLeading) {
            Wallpaper()
            // Menu bar.
            HStack(spacing: 20) {
                Image(systemName: "apple.logo").font(.system(size: 14, weight: .medium))
                Text("Finder").font(.system(size: 13, weight: .bold))
                ForEach(["File", "Edit", "View", "Go", "Window", "Help"], id: \.self) { Text($0).font(.system(size: 13)) }
                Spacer()
                Image(systemName: "wifi").font(.system(size: 13))
                Text("Tue 9:41 AM").font(.system(size: 13))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20).frame(width: S.width, height: N.height)
            .background(Color.black.opacity(0.12))

            // Glow spilling from the camera while the ring draws.
            RadialGradient(colors: [HaloColor.haloGlow.opacity(0.35 * ring * (1 - bloom)), .clear], center: .center, startRadius: 0, endRadius: 160)
                .frame(width: 640, height: 400)
                .position(x: S.width / 2, y: 20)

            // The black shape: hardware notch → prompter → window.
            Group {
                if bloom < 0.02 {
                    NotchShape(shoulder: 10, bottomRadius: 10 + 14 * grow).fill(Color.black)
                        .frame(width: pill.width + 20, height: pill.height)
                        .position(x: S.width / 2, y: pill.height / 2)
                } else {
                    RoundedRectangle(cornerRadius: 24 - 8 * bloom, style: .continuous)
                        .fill(Color.black)
                        // Light spreads from the ring: the window's paper is revealed as a circle growing from
                        // the top-centre (where the window notch will be), not a grey crossfade.
                        .overlay {
                            // Soft-edged, like light rather than a wipe.
                            let reach: CGFloat = 1.25 * hypot(r.width / 2, r.height) * CGFloat(paper)
                            let c = UnitPoint(x: 0.5, y: 13 / max(1, r.height))
                            ZStack {
                                // The leading edge of the light is halo gold…
                                HaloColor.haloGlow.mask {
                                    RadialGradient(stops: [.init(color: .white, location: 0), .init(color: .white, location: 0.80),
                                                           .init(color: .clear, location: 1)],
                                                   center: c, startRadius: 0, endRadius: max(1, reach))
                                }
                                // …and the paper follows just behind it.
                                HaloColor.canvas.mask {
                                    RadialGradient(stops: [.init(color: .white, location: 0), .init(color: .white, location: 0.86),
                                                           .init(color: .clear, location: 1)],
                                                   center: c, startRadius: 0, endRadius: max(1, reach * 0.86))
                                }
                            }
                        }
                        // A rim of halo light rides the edge while the shape is still black.
                        .overlay(RoundedRectangle(cornerRadius: 24 - 8 * bloom, style: .continuous)
                            .strokeBorder(HaloColor.haloGlow.opacity(0.55 * (1 - paper)), lineWidth: 1.5))
                        .overlay {
                            HomeMock().frame(width: HomeMock.size.width, height: HomeMock.size.height)
                                .scaleEffect(W.width / HomeMock.size.width, anchor: .topLeading)
                                .frame(width: W.width, height: W.height, alignment: .topLeading)
                                .opacity(content)
                                .offset(y: 10 * (1 - content))
                                .frame(width: r.width, height: r.height, alignment: .top)
                                .clipped()
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 24 - 8 * bloom, style: .continuous))
                        .shadow(color: HaloColor.haloGlow.opacity(0.35 * (1 - paper)), radius: 30)
                        .shadow(color: .black.opacity(0.35 * paper), radius: 40, y: 18)
                        .frame(width: r.width, height: r.height)
                        .position(x: r.midX, y: r.midY)
                }
            }

            // Prompter words appear inside the grown notch, then fade as it blooms.
            let words = L.clamp((grow - 0.55) / 0.45) * (1 - L.clamp(bloom * 2.2))
            Text(promptLine).font(HaloType.sf(19, .semibold))
                .frame(width: 440)
                .position(x: r.midX, y: r.minY + N.height + 34 + (r.height - pill.height) * 0.42)
                .opacity(words)

            // Traffic lights appear with the window.
            HStack(spacing: 8) {
                ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.79, blue: 0.25)], id: \.self) {
                    Circle().fill($0).frame(width: 12, height: 12)
                }
            }
            .position(x: W.minX + 20 + 26 * W.width / HomeMock.size.width, y: W.minY + 22)
            .opacity(content)

            // The ring.
            HaloRing(lit: bloom < 0.98, size: ringSize, lineWidth: 2.2 - 0.4 * bloom, progress: ring, idle: .white.opacity(0.75),
                     lens: bloom < 0.3, glow: 1 - 0.5 * bloom)
                .position(x: S.width / 2, y: ringY)
                .opacity(1 - content)
        }
        .frame(width: S.width, height: S.height)
        .clipped()
        .environment(\.colorScheme, .light)
    }

    private var promptLine: AttributedString {
        var a = AttributedString("Good morning, everyone.")
        a.foregroundColor = .white.opacity(0.92)
        if let r = a.range(of: "Good") { a[r].foregroundColor = Color(red: 1, green: 0.80, blue: 0.42) }
        return a
    }
}

/// A stand-in desktop wallpaper (deep blue dusk), for launch renders only.
struct Wallpaper: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.10, green: 0.16, blue: 0.32), Color(red: 0.20, green: 0.30, blue: 0.52),
                                    Color(red: 0.55, green: 0.48, blue: 0.62)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 0.36, green: 0.60, blue: 0.86).opacity(0.65), .clear], center: UnitPoint(x: 0.18, y: 0.85), startRadius: 0, endRadius: 620)
            RadialGradient(colors: [Color(red: 0.92, green: 0.62, blue: 0.64).opacity(0.55), .clear], center: UnitPoint(x: 0.86, y: 0.92), startRadius: 0, endRadius: 560)
        }
    }
}
