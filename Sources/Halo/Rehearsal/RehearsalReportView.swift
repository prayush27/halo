import AppKit
import SwiftUI
import HaloCore

// Rehearsal report (DESIGN-v3 "Rehearsal report"). One number, one pace strip, three plain sentences.
// Worked out on this Mac and never saved.

@MainActor
enum RehearsalReportWindow {
    private static var window: NSWindow?
    static let size = CGSize(width: 560, height: 420)

    static func show(_ report: RehearsalReport) {
        present(AnyView(RehearsalReportView(report: report) { window?.close() }))
    }

    /// Re-open the most recent report, or say there isn't one yet.
    static func showLast() {
        if let r = RehearsalRecorder.shared.lastReport { show(r) }
        else { present(AnyView(NoTapeView { window?.close() })) }
    }

    private static func present(_ view: AnyView) {
        if window == nil { window = makeWindow() }
        window?.haloSetContent(view, size: size)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    static func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.title = "Rehearsal"
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.backgroundColor = HaloColor.windowNS
        w.haloFit(size)
        w.center()
        return w
    }
}

/// Nothing recorded yet. (Kept under its v1 name.)
struct NoTapeView: View {
    var close: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Text("Nothing recorded yet.").font(HaloFont.rowTitle).foregroundStyle(HaloColor.ink)
            Text("Go live once and the report shows up here.")
                .font(HaloFont.body).foregroundStyle(HaloColor.ink2).padding(.top, 4)
            Spacer()
            HStack {
                Spacer()
                Button("Done", action: close).buttonStyle(.haloQuiet).keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 40).padding(.bottom, 20)
        .frame(width: RehearsalReportWindow.size.width, height: RehearsalReportWindow.size.height)
        .background(HaloColor.window)
        .ignoresSafeArea()
    }
}

struct RehearsalReportView: View {
    var report: RehearsalReport
    var close: () -> Void
    @State private var shown = false

    private var hero: ReportNotes.Hero { ReportNotes.hero(for: report) }
    private var sentences: [String] { ReportNotes.sentences(for: report) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: 52)
            Text(report.title.isEmpty ? "Untitled" : report.title)
                .font(HaloFont.rowTitle).foregroundStyle(HaloColor.ink).lineLimit(1)
            Text(caption).font(HaloFont.body).monospacedDigit().foregroundStyle(HaloColor.ink2)
                .lineLimit(1).padding(.top, 2)

            heroNumber.padding(.top, 6)

            if !ReportNotes.isShort(report) {
                PaceStrip(report: report, shown: shown)
                    .frame(height: 56)
                    .padding(.top, 12)
            }

            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(sentences.enumerated()), id: \.offset) { i, s in
                    Text(s).font(Font(NSFont.systemFont(ofSize: 15))).foregroundStyle(HaloColor.ink)
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .opacity(shown ? 1 : 0)
                        .offset(y: shown ? 0 : HaloMotion.contentRise)
                        .animation(HaloMotion.ui.delay(HaloMotion.reduceMotion ? 0 : 0.18 + Double(i) * 0.06), value: shown)
                }
            }
            .padding(.top, 26)

            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Done", action: close).buttonStyle(.haloQuiet).keyboardShortcut(.defaultAction)
                    .padding(.trailing, -8)
            }
        }
        .padding(.horizontal, 40).padding(.bottom, 18)
        .frame(width: RehearsalReportWindow.size.width, height: RehearsalReportWindow.size.height)
        .background(HaloColor.window)
        .ignoresSafeArea()
        .onAppear { shown = true }
    }

    /// "Saturday 14:02 · 3:42 · 3rd run"
    private var caption: String {
        var parts = [day, HaloFormat.runTime(report.duration)]
        if report.take > 1 { parts.append("\(Self.ordinal(report.take)) run") }
        return parts.joined(separator: " · ")
    }

    /// "Today 14:02", "Yesterday 09:10", "Saturday 14:02"
    private var day: String {
        let time = report.date.formatted(date: .omitted, time: .shortened)
        let cal = Calendar.current
        if cal.isDateInToday(report.date) { return "Today \(time)" }
        if cal.isDateInYesterday(report.date) { return "Yesterday \(time)" }
        return report.date.formatted(.dateTime.weekday(.wide).hour().minute())
    }

    static func ordinal(_ n: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .ordinal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    private var heroNumber: some View {
        let h = hero
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(h.value).font(HaloFont.hero(96)).tracking(-2).foregroundStyle(HaloColor.ink)
                .contentTransition(.numericText())
            .padding(.leading, -3)
            Text(h.unit).font(HaloFont.rowTitle).foregroundStyle(HaloColor.ink2)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Pace strip

/// Pace over the run, drawn like a Voice Memos waveform: one thin bar per moment, height is pace, pauses are
/// gaps. A faint rule at the run's average; faint ticks under the strip where paragraphs began. No axes.
struct PaceStrip: View {
    var report: RehearsalReport
    var shown = true

    private var values: [Double] {
        report.strip.isEmpty ? report.paceSeries : report.strip
    }

    var body: some View {
        let v = values
        // No axis, so the scale can be relative: the floor sits well under the slowest speech, which gives
        // the strip Voice Memos' range instead of a row of near-equal bars.
        let spoken = v.filter { $0 > 0 }
        let top = max(1, spoken.max() ?? 1)
        // 10th percentile, so the half-silent bars at the edge of a pause don't flatten everything else.
        let floor = spoken.isEmpty ? 0 : spoken.sorted()[spoken.count / 10] * 0.7
        let level = { (wpm: Double) -> CGFloat in CGFloat(max(0.12, min(1, (wpm - floor) / max(1, top - floor)))) }
        GeometryReader { g in
            let w = g.size.width, h = g.size.height - 7
            let slot = w / CGFloat(max(1, v.count))
            let barW = max(1.5, min(2.5, slot * 0.42))
            ZStack(alignment: .topLeading) {
                if report.averageWPM > 0 {
                    Rectangle().fill(HaloColor.hairlineStrong)
                        .frame(width: w, height: 1)
                        .offset(y: h - h * level(report.averageWPM))
                }
                ForEach(Array(v.enumerated()), id: \.offset) { i, wpm in
                    let x = slot * (CGFloat(i) + 0.5) - barW / 2
                    let bh = wpm <= 0 ? barW : max(barW, h * level(wpm))
                    Capsule()
                        .fill(wpm <= 0 ? HaloColor.ink3.opacity(0.6) : HaloColor.ink2)
                        .frame(width: barW, height: shown ? bh : barW)
                        .offset(x: x, y: h - (shown ? bh : barW))
                        .animation(HaloMotion.ui.delay(HaloMotion.reduceMotion ? 0 : Double(i) / Double(max(1, v.count)) * 0.25),
                                   value: shown)
                }
                ForEach(Array(ticks.enumerated()), id: \.offset) { _, t in
                    Rectangle().fill(HaloColor.ink3)
                        .frame(width: 1, height: 4)
                        .offset(x: w * CGFloat(t / max(1, report.duration)), y: h + 3)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Pace over time")
        .accessibilityValue("Average \(Int(report.averageWPM.rounded())) words per minute, \(report.pauses.count) long pauses")
    }

    private var ticks: [Double] { report.paragraphTimes.filter { $0 > 1 && $0 < report.duration - 1 } }
}

// MARK: - The number and the sentences

/// The hero number and three plain, factual sentences picked from the run.
enum ReportNotes {
    /// Under this, pace is noise: the hero shows the run time instead.
    static let shortRun: TimeInterval = 20

    static func isShort(_ r: RehearsalReport) -> Bool { r.duration < shortRun || r.wordsSpoken < 15 }

    struct Hero { var value: String; var unit: String }

    static func hero(for r: RehearsalReport) -> Hero {
        if r.mode == .points, let c = r.pointsCovered, let t = r.pointsTotal, t > 0 {
            return Hero(value: "\(c)", unit: "of \(t) points")
        }
        if isShort(r) {
            let s = Int(r.duration.rounded())
            return Hero(value: "\(s)", unit: s == 1 ? "second" : "seconds")
        }
        return Hero(value: "\(Int(r.averageWPM.rounded()))", unit: "wpm")
    }

    private struct Note { var order: Int; var weight: Double; var text: String }

    static func sentences(for r: RehearsalReport) -> [String] {
        var notes: [Note] = []
        func add(_ order: Int, _ weight: Double, _ text: String) { notes.append(Note(order: order, weight: weight, text: text)) }
        let short = isShort(r)

        // Talking points: what was missed matters most.
        if r.mode == .points, let c = r.pointsCovered, let t = r.pointsTotal, t > 0 {
            let skipped = r.skippedPoints
            switch skipped.count {
            case 0: break
            case 1: add(0, 100, "Skipped \(quote(skipped[0])).")
            case 2: add(0, 100, "Skipped \(quote(skipped[0])) and \(quote(skipped[1])).")
            default: add(0, 100, "Skipped \(skipped.count) points.")
            }
            let untouched = t - c - (r.pointsSkipped ?? skipped.count)
            if untouched == 1 { add(1, 90, "Didn't reach the last point.") }
            else if untouched > 1 { add(1, 90, "Didn't reach the last \(spelled(untouched)) points.") }
            add(2, short ? 60 : 24, "Spoke for \(spokenTime(r.duration)).")
        }

        if short {
            if r.mode == .script, let reached = r.reached, reached > 0, reached < 0.9 {
                add(0, 55, "Stopped \(Int((reached * 100).rounded()))% of the way through.")
            }
            add(3, 50, r.wordsSpoken == 1 ? "Said one word." : "Said \(r.wordsSpoken) words.")
            add(9, 45, "Go for a minute or more to see your pace.")
            if r.fillerTotal > 0 { add(6, 40, fillerSentence(r)) }
            return pick(notes, max: 3)
        }

        // Script: how far, and against the estimate.
        if r.mode == .script, let reached = r.reached {
            if reached < 0.9, reached > 0 {
                add(0, 95, "Stopped \(Int((reached * 100).rounded()))% of the way through.")
            } else if let est = r.estimatedDuration, est > 10 {
                let d = r.duration - est
                if abs(d) < 5 { add(0, 26, "Within five seconds of the estimate.") }
                else {
                    let amount = spokenTime(abs(d))
                    add(0, 30 + min(55, abs(d) / est * 220),
                        d > 0 ? "Ran \(amount) longer than the estimate." : "Came in \(amount) under the estimate.")
                }
            }
            if let a = r.adherence, reached >= 0.9, a < 0.85 {
                add(1, 40 + (0.85 - a) * 200, "Said \(Int((a * 100).rounded()))% of the script word for word.")
            }
        }

        // Pace: its shape over the run, and how it sits against a typical talk.
        if let shape = paceShape(r) { add(2, shape.weight, shape.text) }
        if r.averageWPM > 170 { add(3, 40 + (r.averageWPM - 170) * 1.5, "Quick. Most talks sit near 140.") }
        else if r.averageWPM < 105 { add(3, 40 + (105 - r.averageWPM) * 1.5, "Slow. Most talks sit near 140.") }

        // Pauses.
        let p = r.pauses
        switch p.count {
        case 0: add(5, r.duration > 60 ? 14 : 8, "No pauses over two seconds.")
        case 1: add(5, 30, "One pause over two seconds, at \(HaloFormat.runTime(p[0].at)).")
        default:
            let longest = p.map(\.length).max() ?? 0
            let tail = longest >= 5 ? ", the longest \(spokenTime(longest))" : ""
            add(5, min(70, 26 + Double(p.count) * 4), "\(spelled(p.count).capitalizedFirst) pauses over two seconds\(tail).")
        }

        // Fillers.
        let rate = Double(r.fillerTotal) / max(1, r.duration / 60)
        if r.fillerTotal == 0 { add(6, r.duration > 60 ? 22 : 12, "No ums or uhs.") }
        else { add(6, min(85, 28 + rate * 12), fillerSentence(r)) }

        return pick(notes, max: 3)
    }

    /// The heaviest notes, read back in a natural order.
    private static func pick(_ notes: [Note], max n: Int) -> [String] {
        notes.sorted { $0.weight > $1.weight }.prefix(n).sorted { $0.order < $1.order }.map(\.text)
    }

    /// Compares the thirds of the run. Needs at least 45 s to say anything.
    private static func paceShape(_ r: RehearsalReport) -> (text: String, weight: Double)? {
        let v = (r.strip.isEmpty ? r.paceSeries : r.strip)
        guard r.duration >= 45, v.count >= 6 else { return nil }
        let n = v.count / 3
        func mean(_ s: ArraySlice<Double>) -> Double {
            let spoken = s.filter { $0 > 0 }
            return spoken.isEmpty ? 0 : spoken.reduce(0, +) / Double(spoken.count)
        }
        let a = mean(v[0..<n]), b = mean(v[n..<(2 * n)]), c = mean(v[(2 * n)...])
        let m = max(1, r.averageWPM)
        let spread = ([a, b, c].max()! - [a, b, c].min()!) / m
        guard spread >= 0.12 else { return ("Your pace held steady.", 18) }
        let weight = min(80, 20 + spread * 200)
        if b > a, b > c, b - max(a, c) > m * 0.08 { return ("You sped up in the middle.", weight) }
        if b < a, b < c, min(a, c) - b > m * 0.08 { return ("You slowed down in the middle.", weight) }
        return c > a ? ("You sped up toward the end.", weight) : ("You started fast and slowed down.", weight)
    }

    private static func fillerSentence(_ r: RehearsalReport) -> String {
        let sorted = r.fillers.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
        guard let first = sorted.first else { return "No ums or uhs." }
        var s = "Said \u{201C}\(first.key)\u{201D} \(times(first.value))"
        if sorted.count > 1 { s += " and \u{201C}\(sorted[1].key)\u{201D} \(sorted[1].value)" }
        return s + "."
    }

    private static func times(_ n: Int) -> String { n == 1 ? "once" : n == 2 ? "twice" : "\(n) times" }

    /// "18 seconds", "1 minute", "1:24"
    static func spokenTime(_ s: TimeInterval) -> String {
        let n = Int(s.rounded())
        if n < 60 { return n == 1 ? "1 second" : "\(n) seconds" }
        if n % 60 == 0 { return n == 60 ? "a minute" : "\(n / 60) minutes" }
        return HaloFormat.runTime(s)
    }

    static func spelled(_ n: Int) -> String {
        let w = ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        return n < w.count ? w[n] : "\(n)"
    }

    private static func quote(_ point: String) -> String {
        let t = point.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > 48 else { return "\u{201C}\(t)\u{201D}" }
        var cut = String(t.prefix(46))
        if let space = cut.lastIndex(of: " ") { cut = String(cut[..<space]) }
        let short = cut.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "…"
        return "\u{201C}\(short)\u{201D}"
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - Samples

extension RehearsalReport {
    /// Builds a report the way the recorder does, from a made-up word timeline: `pace(t)` in wpm, with silences.
    private static func demo(title: String, mode: PromptMode, duration: TimeInterval, pace: (Double) -> Double,
                             silences: [(at: Double, length: Double)], fillers: [String: Int], take: Int,
                             date: TimeInterval) -> RehearsalReport {
        var samples: [(t: TimeInterval, n: Int)] = []
        var words = 0.0, t = 0.0
        while t < duration {
            if !silences.contains(where: { t >= $0.at && t < $0.at + $0.length }) { words += pace(t) / 60 * 0.4 }
            samples.append((t, Int(words)))
            t += 0.4
        }
        let bucket = max(5, (duration / 24).rounded())
        let count = max(1, Int((duration / bucket).rounded(.up)))
        let series = (0..<count).map { b -> Double in
            let a = samples.last { $0.t <= Double(b) * bucket }?.n ?? 0
            let z = samples.last { $0.t <= Double(b + 1) * bucket }?.n ?? a
            return Double(z - a) / bucket * 60
        }
        var r = RehearsalReport(title: title, mode: mode, duration: duration, wordsSpoken: Int(words),
                                averageWPM: words / duration * 60, paceSeries: series, bucketSeconds: bucket,
                                fillers: fillers, take: take, date: Date(timeIntervalSince1970: date))
        r.pauses = Timeline.pauses(samples)
        r.strip = Timeline.strip(samples, duration: duration, pauses: r.pauses)
        return r
    }

    /// Sample data for previews and the `--report-demo` flag: a script run that sped up in the middle.
    static let sample: RehearsalReport = {
        var r = demo(title: "Lecture 4 intro", mode: .script, duration: 301,
                     pace: { t in 132 + 34 * exp(-pow((t - 150) / 55, 2)) + 9 * sin(t / 7) },
                     silences: [(41, 2.6), (96, 3.1), (188, 2.2), (243, 4.4)],
                     fillers: ["um": 6, "like": 2], take: 3, date: 1_795_615_320)
        r.adherence = 0.93; r.reached = 1
        r.estimatedDuration = 283
        r.paragraphTimes = [58, 121, 176, 239]
        return r
    }()

    /// A talking-points run with one skipped point.
    static let sampleClean: RehearsalReport = {
        var r = demo(title: "Open mic set", mode: .points, duration: 184,
                     pace: { t in 146 + 10 * sin(t / 11) + 5 * sin(t / 3.1) },
                     silences: [(62, 2.4), (131, 3.0)], fillers: ["um": 1], take: 1, date: 1_795_618_920)
        r.pointsCovered = 4; r.pointsSkipped = 1; r.pointsTotal = 5
        r.skippedPoints = ["The landlord who only texts in capital letters"]
        return r
    }()

    /// A run stopped after a few seconds.
    static let sampleShort: RehearsalReport = {
        var r = demo(title: "Best man toast", mode: .script, duration: 12, pace: { _ in 150 }, silences: [],
                     fillers: [:], take: 1, date: 1_795_620_120)
        r.adherence = 1; r.reached = 0.12
        r.estimatedDuration = 61
        return r
    }()
}
