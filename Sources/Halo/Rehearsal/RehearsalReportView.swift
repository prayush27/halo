import AppKit
import Charts
import SwiftUI
import HaloCore

// Rehearsal report (DESIGN-v2 §7.6). Plain and calm: how long it took against the estimate, one sentence on
// how it went, three numbers, pace over time, and the details (fillers, how much of the script you said or
// which points you covered). Worked out on this Mac and never saved.

@MainActor
enum RehearsalReportWindow {
    private static var window: NSWindow?
    static let size = CGSize(width: 580, height: 660)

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
        w.backgroundColor = HaloColor.canvasNS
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
            HaloRing(lit: false, size: 30, lineWidth: 2.4, idle: HaloColor.inkTertiary)
                .padding(.bottom, 18)
            EmptyState(slate: "", line: "Nothing recorded yet.",
                       note: "Go live once and the report shows up here.") {
                Button("Done", action: close).buttonStyle(.haloPrimary).keyboardShortcut(.defaultAction)
            }
            Spacer()
        }
        .frame(width: RehearsalReportWindow.size.width, height: RehearsalReportWindow.size.height)
        .background(HaloColor.canvas)
        .ignoresSafeArea()
    }
}

struct RehearsalReportView: View {
    var report: RehearsalReport
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: 46)
            Text(caption).font(HaloType.sf(13)).foregroundStyle(HaloColor.inkSecondary).lineLimit(1)
            Text(Verdict.headline(for: report)).haloText(.hero).foregroundStyle(HaloColor.ink)
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.top, 4)
            Text(Verdict.line(for: report))
                .font(HaloType.sf(15)).lineSpacing(3).foregroundStyle(HaloColor.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            numbers.padding(.top, 26)
            PaceChart(series: report.paceSeries, bucketSeconds: report.bucketSeconds, duration: report.duration,
                      average: report.averageWPM)
                .frame(height: 186)
                .padding(.top, 26)
            details.padding(.top, 20)
            Spacer(minLength: HaloSpace.m)
            footer
        }
        .padding(.horizontal, 32).padding(.bottom, 24)
        .frame(width: RehearsalReportWindow.size.width, height: RehearsalReportWindow.size.height)
        .background(HaloColor.canvas)
        .ignoresSafeArea()
    }

    /// "Q3 product update · Tuesday 14:02 · 3rd run"
    private var caption: String {
        var parts = [report.title.isEmpty ? "Untitled" : report.title,
                     report.date.formatted(.dateTime.weekday(.wide).hour().minute())]
        if report.take > 1 { parts.append("\(Self.ordinal(report.take)) run") }
        return parts.joined(separator: " · ")
    }

    static func ordinal(_ n: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .ordinal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    // MARK: Numbers

    private var fillerRate: Double { Double(report.fillerTotal) / max(1, report.duration / 60) }

    private var numbers: some View {
        HStack(alignment: .top, spacing: 0) {
            BigReadout(value: HaloFormat.runTime(report.duration), label: "Run time", note: runTimeNote.text, warn: runTimeNote.warn)
            BigReadout(value: "\(Int(report.averageWPM.rounded()))", unit: "wpm", label: "Pace",
                       note: Verdict.paceWord(report.averageWPM), warn: report.averageWPM > 175 || report.averageWPM < 100)
            BigReadout(value: "\(report.fillerTotal)", label: "Fillers",
                       note: report.fillerTotal == 0 ? "None at all" : String(format: "%.1f a minute", fillerRate),
                       warn: fillerRate > 4)
        }
    }

    private var runTimeNote: (text: String, warn: Bool) {
        guard let est = report.estimatedDuration, est > 10, (report.reached ?? 0) > 0.9 else {
            return ("\(report.wordsSpoken) words", false)
        }
        let d = report.duration - est
        if abs(d) < 5 { return ("Right on the estimate", false) }
        return ("Estimate \(HaloFormat.runTime(est))", abs(d) / est > 0.2)
    }

    // MARK: Details

    private var details: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: HaloSpace.m) {
                Text("Fillers").font(HaloType.sf(13)).foregroundStyle(HaloColor.ink)
                Spacer(minLength: HaloSpace.s)
                Text(fillerList).font(HaloType.sf(13)).monospacedDigit().foregroundStyle(HaloColor.inkSecondary)
                    .lineLimit(1).truncationMode(.tail)
            }
            .settingsRowPadding()
            if let line = adherenceLine {
                HaloRule().padding(.leading, HaloSpace.l)
                HStack(spacing: HaloSpace.m) {
                    Text(line.label).font(HaloType.sf(13)).foregroundStyle(HaloColor.ink)
                    Spacer(minLength: HaloSpace.s)
                    Text(line.note).font(HaloType.sf(13)).monospacedDigit()
                        .foregroundStyle(line.warn ? HaloColor.skipped : HaloColor.inkSecondary).lineLimit(1)
                    Meter(fraction: line.fraction, warn: line.warn).frame(width: 90, height: 4)
                }
                .settingsRowPadding()
            }
            ForEach(report.skippedPoints.prefix(2), id: \.self) { p in
                HaloRule().padding(.leading, HaloSpace.l)
                HStack(spacing: 8) {
                    Image(systemName: "minus").font(.system(size: 11, weight: .bold)).foregroundStyle(HaloColor.skipped)
                    Text(p).font(HaloType.serif(14)).foregroundStyle(HaloColor.ink).lineLimit(1)
                    Spacer()
                }
                .settingsRowPadding()
            }
        }
        .haloSurface(.panel)
    }

    /// "“um” 6, “like” 4, “so” 3, “you know” 2"
    private var fillerList: String {
        guard !report.fillers.isEmpty else { return "None" }
        return report.fillers.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map { "“\($0.key)” \($0.value)" }.joined(separator: ",  ")
    }

    private var adherenceLine: (label: String, note: String, fraction: Double, warn: Bool)? {
        if let a = report.adherence {
            let reached = report.reached ?? 0
            let pct = "\(Int((a * 100).rounded()))%"
            return ("Script", reached >= 0.98 ? "\(pct) said, start to finish" : "\(pct) said, stopped \(Int((reached * 100).rounded()))% in",
                    a, a < 0.7)
        }
        if let c = report.pointsCovered, let t = report.pointsTotal, t > 0 {
            let skipped = report.pointsSkipped ?? 0
            return ("Points", skipped > 0 ? "\(c) of \(t) covered, \(skipped) skipped" : "\(c) of \(t) covered",
                    Double(c) / Double(t), skipped > 0)
        }
        return nil
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: HaloSpace.s) {
            Text("Stays on this Mac.").haloText(.caption).foregroundStyle(HaloColor.inkTertiary)
            Spacer()
            if canRetake {
                Button("Rehearse again") { retake() }.buttonStyle(.haloSecondary)
            }
            Button("Done", action: close).buttonStyle(.haloPrimary).keyboardShortcut(.defaultAction)
        }
    }

    private var canRetake: Bool { AppModel.shared.documents.contains { $0.title == report.title } }

    private func retake() {
        let m = AppModel.shared
        guard let doc = m.documents.first(where: { $0.title == report.title }) else { return }
        close()
        m.start(doc)
    }
}

/// A number that matters: value first in SF Expanded with tabular digits, a caption under it, and one short note.
private struct BigReadout: View {
    var value: String
    var unit: String? = nil
    var label: String
    var note: String
    var warn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value).haloText(.bigNumber).foregroundStyle(HaloColor.ink)
                if let unit { Text(unit).font(HaloType.sf(15, .semibold)).foregroundStyle(HaloColor.inkSecondary) }
            }
            Text(label).font(HaloType.sf(13, .medium)).foregroundStyle(HaloColor.ink).padding(.top, 2)
            Text(note).haloText(.caption).foregroundStyle(warn ? HaloColor.skipped : HaloColor.inkSecondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A thin fill bar in a recessed track.
private struct Meter: View {
    var fraction: Double
    var warn: Bool
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(HaloColor.well)
                Capsule().fill(warn ? HaloColor.skipped : HaloColor.ink.opacity(0.7))
                    .frame(width: g.size.width * max(0, min(1, fraction)))
            }
        }
    }
}

// MARK: - Verdict

/// One plain sentence on how it went, the way a friend would say it.
enum Verdict {
    static func paceWord(_ wpm: Double) -> String {
        switch wpm {
        case ..<100: "Slow. Pick it up a little"
        case ..<120: "Unhurried"
        case ...160: "Easy to follow"
        case ...175: "A little quick"
        default: "Fast. Take a breath"
        }
    }

    static func spelled(_ n: Int) -> String {
        let w = ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        return n < w.count ? w[n] : "\(n)"
    }

    /// The big line: run time against the estimate. "5:12, 19 seconds over."
    static func headline(for r: RehearsalReport) -> String {
        let time = HaloFormat.runTime(r.duration)
        guard let est = r.estimatedDuration, est > 10, (r.reached ?? 0) > 0.9 else { return "You spoke for \(time)." }
        let d = (r.duration - est).rounded()
        if abs(d) < 5 { return "\(time), right on time." }
        let amount = abs(d) < 60 ? "\(Int(abs(d))) seconds" : HaloFormat.runTime(abs(d))
        return "\(time), \(amount) \(d > 0 ? "over" : "under")."
    }

    static func line(for r: RehearsalReport) -> String {
        let wpm = r.averageWPM
        let sprints = r.paceSeries.filter { $0 > 180 }.count
        let pace: String = switch wpm {
        case ..<100: "A slow pace"
        case ..<120: "An unhurried pace"
        case ...165: sprints >= 2 ? "A steady pace with one quick stretch" : "A steady pace"
        default: "A little fast"
        }

        let total = r.fillerTotal
        let top = r.fillers.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }
        let fillers: String
        if total == 0 {
            fillers = "no fillers"
        } else if let top, top.value == total {
            fillers = total == 1 ? "one ‘\(top.key)’" : "\(spelled(total)) ‘\(top.key)’s"
        } else if let top {
            fillers = "\(spelled(total)) fillers, mostly ‘\(top.key)’"
        } else {
            fillers = "\(spelled(total)) fillers"
        }

        var sentence = "\(pace) and \(fillers)"
        if let c = r.pointsCovered, let t = r.pointsTotal, c < t {
            sentence += ", but you missed \(spelled(t - c)) point\(t - c == 1 ? "" : "s")"
        } else if let a = r.adherence, a < 0.7 {
            sentence += ", but you drifted from the script"
        }

        let rate = Double(total) / max(1, r.duration / 60)
        let good = (100...170).contains(wpm) && rate <= 2.5 && (r.adherence ?? 1) >= 0.8
            && (r.pointsSkipped ?? 0) == 0 && (r.reached ?? 1) >= 0.9
        return sentence + ". " + (good ? "You're ready." : "Worth one more run.")
    }
}

// MARK: - Pace chart

/// Words per minute over time: a smooth line with a soft area under it, the comfortable 120–160 band as a
/// quiet stripe, the average as a dashed rule. Hover reads one moment.
struct PaceChart: View {
    var series: [Double]
    var bucketSeconds: Double
    var duration: Double
    var average: Double? = nil
    @State private var hover: Int?

    private struct Point: Identifiable { var id: Int; var t: Double; var wpm: Double }
    private var points: [Point] {
        series.enumerated().map { Point(id: $0.offset, t: (Double($0.offset) + 0.5) * bucketSeconds, wpm: $0.element) }
    }
    /// The line runs edge to edge: the first and last buckets are held out to 0 and the end.
    private var linePoints: [Point] {
        guard let first = series.first, let last = series.last else { return [] }
        return [Point(id: -1, t: 0, wpm: first)] + points + [Point(id: series.count, t: max(duration, 1), wpm: last)]
    }
    private var top: Double { max(220, ((series.max() ?? 0) * 1.1 / 20).rounded(.up) * 20) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Pace").font(HaloType.sf(13, .semibold)).foregroundStyle(HaloColor.ink)
                Spacer()
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(HaloColor.ink.opacity(0.07)).frame(width: 14, height: 8)
                    Text("Comfortable, 120–160 wpm").haloText(.caption).foregroundStyle(HaloColor.inkSecondary)
                }
            }
            chart
        }
        .accessibilityElement()
        .accessibilityLabel("Pace over time")
        .accessibilityValue(series.map { "\(Int($0.rounded()))" }.joined(separator: ", ") + " words per minute")
    }

    private var chart: some View {
        Chart {
            RectangleMark(xStart: .value("Start", 0), xEnd: .value("End", max(duration, 1)),
                          yStart: .value("Low", 120), yEnd: .value("High", 160))
                .foregroundStyle(HaloColor.ink.opacity(0.06))
            ForEach(linePoints) { p in
                AreaMark(x: .value("Time", p.t), y: .value("Pace", p.wpm))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(colors: [HaloColor.ink.opacity(0.08), HaloColor.ink.opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Time", p.t), y: .value("Pace", p.wpm))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(HaloColor.ink)
                    .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }
            if let average {
                RuleMark(y: .value("Average", average))
                    .foregroundStyle(HaloColor.inkTertiary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            ForEach(points.filter { $0.wpm > 175 }) { p in
                PointMark(x: .value("Time", p.t), y: .value("Pace", p.wpm))
                    .symbolSize(22)
                    .foregroundStyle(HaloColor.skipped)
            }
            if let i = hover, points.indices.contains(i) {
                let p = points[i]
                RuleMark(x: .value("Time", p.t))
                    .foregroundStyle(HaloColor.hairlineStrong)
                    .annotation(position: .top, spacing: 2, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        Text("\(HaloFormat.runTime(p.t))  \(Int(p.wpm.rounded())) wpm")
                            .font(HaloType.numeric(11, .medium)).foregroundStyle(HaloColor.ink)
                            .padding(.horizontal, 7).frame(height: 20)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HaloColor.raised)
                                .shadow(color: .black.opacity(0.12), radius: 3, y: 1))
                    }
                PointMark(x: .value("Time", p.t), y: .value("Pace", p.wpm))
                    .symbolSize(30).foregroundStyle(HaloColor.ink)
            }
        }
        .chartXScale(domain: 0...max(duration, 1))
        .chartYScale(domain: 0...top)
        .chartXAxis {
            AxisMarks(values: xTicks) { v in
                AxisValueLabel {
                    if let t = v.as(Double.self) {
                        Text(HaloFormat.runTime(t)).font(HaloType.numeric(10.5)).foregroundStyle(HaloColor.inkTertiary)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: [100, 150, 200]) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(HaloColor.hairline)
                AxisValueLabel {
                    if let w = v.as(Double.self) {
                        Text("\(Int(w))").font(HaloType.numeric(10.5)).foregroundStyle(HaloColor.inkTertiary)
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { g in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let loc):
                            guard let plot = proxy.plotFrame else { return }
                            let x = loc.x - g[plot].origin.x
                            if let t: Double = proxy.value(atX: x), bucketSeconds > 0 {
                                hover = min(series.count - 1, max(0, Int(t / bucketSeconds)))
                            }
                        case .ended: hover = nil
                        }
                    }
            }
        }
    }

    /// Whole minutes (or 30 s / 2 min steps), never the very end, so the last label isn't clipped.
    private var xTicks: [Double] {
        guard duration > 0 else { return [0] }
        let step: Double = duration <= 150 ? 30 : (duration <= 480 ? 60 : (duration <= 960 ? 120 : 300))
        return Array(stride(from: 0, to: duration - step * 0.4, by: step))
    }
}

extension RehearsalReport {
    /// Sample data for previews and the `--report-demo` flag.
    static let sample = RehearsalReport(
        title: "Q3 product update", mode: .script, duration: 312, wordsSpoken: 742, averageWPM: 143,
        paceSeries: [118, 132, 141, 150, 158, 171, 184, 176, 162, 149, 140, 137, 145, 152, 139, 128, 134, 146, 151, 143],
        bucketSeconds: 15.6, fillers: ["um": 6, "like": 4, "you know": 2, "so": 3], adherence: 0.91, reached: 1.0,
        take: 3, date: Date(timeIntervalSince1970: 1_795_615_320), estimatedDuration: 293)

    /// A clean run (talking points) for snapshots.
    static let sampleClean = RehearsalReport(
        title: "All-hands talking points", mode: .points, duration: 184, wordsSpoken: 441, averageWPM: 144,
        paceSeries: [128, 139, 146, 150, 148, 141, 144, 152, 147, 139, 143, 149], bucketSeconds: 15.3,
        fillers: ["um": 2], pointsCovered: 6, pointsSkipped: 0, pointsTotal: 6, take: 1,
        date: Date(timeIntervalSince1970: 1_795_618_920))
}
