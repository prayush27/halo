import AppKit
import SwiftUI
import HaloCore

// Rehearsal report: "the tape". A take sheet: a slate block (script · take · date), one honest verdict line,
// the numbers in one panel, pace on a strip chart, fillers as chips. Local only.

@MainActor
enum RehearsalReportWindow {
    private static var window: NSWindow?
    static let size = CGSize(width: 500, height: 612)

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
        w.haloFit(size)
        w.center()
        return w
    }
}

struct NoTapeView: View {
    var close: () -> Void
    var body: some View {
        VStack {
            Spacer()
            StageDirection(slate: "No tape", line: "Nothing recorded yet.",
                           note: "Go live and talk it through. The report appears when you cut.") {
                Button("Done", action: close).buttonStyle(.haloSecondary).keyboardShortcut(.defaultAction)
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
            Spacer().frame(height: 40)
            slate
            Text(Verdict.line(for: report))
                .font(HaloType.display(24, italic: true)).tracking(-0.2)
                .foregroundStyle(HaloColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, HaloSpace.l).padding(.bottom, HaloSpace.l)
            stats
            paceChart.padding(.top, HaloSpace.l)
            fillersAndSkips.padding(.top, HaloSpace.m)
            Spacer(minLength: HaloSpace.m)
            footer
        }
        .padding(.horizontal, 28).padding(.bottom, 20)
        .frame(width: RehearsalReportWindow.size.width, height: RehearsalReportWindow.size.height)
        .background(HaloColor.canvas)
        .ignoresSafeArea()
    }

    // MARK: Slate

    private var slate: some View {
        HStack(spacing: 0) {
            cell("Rehearsal of", alignment: .leading) {
                Text(report.title.isEmpty ? "Untitled" : report.title)
                    .font(HaloType.display(26)).tracking(-0.2).foregroundStyle(HaloColor.ink).lineLimit(1)
            }
            HaloRule(vertical: true)
            cell("Take", width: 62) {
                Text(String(format: "%02d", report.take)).font(HaloType.mono(22, .medium)).foregroundStyle(HaloColor.cueInk)
            }
            HaloRule(vertical: true)
            cell("Date", width: 104) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(InvisibilityResultView.stamp(report.date).split(separator: " ").prefix(2).joined(separator: " ").uppercased())
                        .font(HaloType.mono(12, .medium)).foregroundStyle(HaloColor.ink)
                    Text(InvisibilityResultView.stamp(report.date).split(separator: " ").last.map(String.init) ?? "")
                        .font(HaloType.mono(12)).foregroundStyle(HaloColor.inkSecondary)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .haloSurface(.panel)
    }

    private func cell<C: View>(_ label: String, width: CGFloat? = nil, alignment: HorizontalAlignment = .leading,
                               @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: alignment, spacing: 6) {
            SlateLabel(label)
            content()
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: width ?? .infinity, alignment: .leading)
        .frame(width: width)
    }

    // MARK: Numbers

    private var fillerRate: Double { Double(report.fillerTotal) / max(1, report.duration / 60) }

    private var stats: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                stat("Run time", HaloFormat.runTime(report.duration), note: runTimeNote.text, warn: runTimeNote.warn)
                HaloRule(vertical: true)
                stat("Pace", "\(Int(report.averageWPM.rounded()))", unit: "wpm", note: Verdict.paceWord(report.averageWPM),
                     warn: report.averageWPM > 175 || report.averageWPM < 100)
                HaloRule(vertical: true)
                stat("Fillers", "\(report.fillerTotal)", note: report.fillerTotal == 0 ? "clean" : String(format: "%.1f / min", fillerRate),
                     warn: fillerRate > 4)
            }
            .fixedSize(horizontal: false, vertical: true)
            if let line = adherenceLine {
                HaloRule()
                HStack(spacing: HaloSpace.m) {
                    SlateLabel(line.label).frame(width: 70, alignment: .leading)
                    Text(line.value).font(HaloType.mono(13, .medium)).foregroundStyle(HaloColor.ink)
                    Meter(fraction: line.fraction, warn: line.warn).frame(height: 4)
                    Text(line.note).haloText(.caption).foregroundStyle(line.warn ? HaloColor.skipped : HaloColor.inkTertiary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14).frame(height: 40)
            }
        }
        .haloSurface(.panel)
    }

    private var runTimeNote: (text: String, warn: Bool) {
        guard let est = report.estimatedDuration, est > 10, (report.reached ?? 0) > 0.9 else {
            return ("\(report.wordsSpoken) words", false)
        }
        let d = report.duration - est
        if abs(d) < 5 { return ("right on estimate", false) }
        return ("\(d > 0 ? "+" : "−")\(HaloFormat.runTime(abs(d))) \(d > 0 ? "over" : "under") estimate", abs(d) / est > 0.2)
    }

    private var adherenceLine: (label: String, value: String, fraction: Double, note: String, warn: Bool)? {
        if let a = report.adherence {
            let reached = report.reached ?? 0
            return ("Script", "\(Int((a * 100).rounded()))%", a,
                    reached >= 0.98 ? "said, start to finish" : "said · stopped at \(Int((reached * 100).rounded()))%", a < 0.7)
        }
        if let c = report.pointsCovered, let t = report.pointsTotal, t > 0 {
            let skipped = report.pointsSkipped ?? 0
            return ("Points", "\(c) of \(t)", Double(c) / Double(t), skipped > 0 ? "\(skipped) skipped" : "none skipped", skipped > 0)
        }
        return nil
    }

    private func stat(_ label: String, _ value: String, unit: String? = nil, note: String, warn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SlateLabel(label)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(HaloType.mono(26, .medium)).foregroundStyle(HaloColor.ink)
                if let unit { Text(unit).font(HaloType.mono(11)).foregroundStyle(HaloColor.inkTertiary) }
            }
            Text(note).haloText(.caption).foregroundStyle(warn ? HaloColor.skipped : HaloColor.inkTertiary).lineLimit(1)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Pace

    private var paceChart: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                SlateLabel("Pace over time")
                Spacer()
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 1).fill(HaloColor.cueWash).frame(width: 12, height: 8)
                    Text("120–160 wpm, easy to follow").font(HaloType.mono(10)).foregroundStyle(HaloColor.inkTertiary)
                }
            }
            PaceSparkline(series: report.paceSeries, bucketSeconds: report.bucketSeconds, duration: report.duration,
                          average: report.averageWPM)
                .frame(height: 112)
                .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 6)
                .haloSurface(.well)
        }
    }

    // MARK: Fillers and skipped points

    @ViewBuilder private var fillersAndSkips: some View {
        VStack(alignment: .leading, spacing: HaloSpace.s) {
            if !report.fillers.isEmpty {
                HStack(spacing: 6) {
                    ForEach(report.fillers.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }, id: \.key) { k, v in
                        HStack(spacing: 6) {
                            Text("“\(k)”").font(HaloType.ui(12, .medium)).foregroundStyle(HaloColor.ink)
                            Text("\(v)").font(HaloType.mono(11.5, .medium)).foregroundStyle(HaloColor.inkSecondary)
                        }
                        .padding(.horizontal, 8).frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: HaloRadius.chip, style: .continuous).fill(HaloColor.raised)
                            .overlay(RoundedRectangle(cornerRadius: HaloRadius.chip, style: .continuous).strokeBorder(HaloColor.hairline)))
                    }
                }
            }
            ForEach(report.skippedPoints.prefix(3), id: \.self) { p in
                Text("Skipped: \(p)").haloText(.direction).font(HaloType.manuscript(15, italic: true))
                    .foregroundStyle(HaloColor.inkTertiary).lineLimit(1)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: HaloSpace.s) {
            Text("Stays on this Mac.").haloText(.caption).foregroundStyle(HaloColor.inkTertiary)
            Spacer()
            if canRetake {
                Button("From the top") { retake() }.buttonStyle(.haloSecondary)
            }
            Button(action: close) {
                HStack(spacing: 8) { Text("Done"); Text("↩").font(HaloType.mono(11, .medium)).opacity(0.55) }
            }
            .buttonStyle(.haloPrimary).keyboardShortcut(.defaultAction)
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

/// A thin fill bar in a recessed track.
private struct Meter: View {
    var fraction: Double
    var warn: Bool
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(HaloColor.well)
                Rectangle().fill(warn ? HaloColor.skipped : HaloColor.ink.opacity(0.75))
                    .frame(width: g.size.width * max(0, min(1, fraction)))
            }
            .clipShape(RoundedRectangle(cornerRadius: 1.5))
        }
    }
}

// MARK: - Verdict

/// One honest line, stage-manager voice: "Steady pace. Two ‘um’s. Ship it."
enum Verdict {
    static func paceWord(_ wpm: Double) -> String {
        switch wpm {
        case ..<100: "slow, give it pace"
        case ..<120: "unhurried"
        case ...160: "easy to follow"
        case ...175: "a touch quick"
        default: "fast, breathe"
        }
    }

    static func spelled(_ n: Int) -> String {
        let w = ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        return n < w.count ? w[n] : "\(n)"
    }

    static func line(for r: RehearsalReport) -> String {
        var parts: [String] = []
        let wpm = r.averageWPM
        let sprints = r.paceSeries.filter { $0 > 180 }.count
        switch wpm {
        case ..<100: parts.append("Slow going.")
        case ..<120: parts.append("Unhurried pace.")
        case ...165: parts.append(sprints >= 2 ? "Steady, with a sprint in the middle." : "Steady pace.")
        default: parts.append("A touch fast.")
        }

        let total = r.fillerTotal
        let top = r.fillers.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }
        if total == 0 {
            parts.append("No fillers.")
        } else if let top, top.value == total {
            parts.append(total == 1 ? "One ‘\(top.key)’." : "\(spelled(total).capitalized) ‘\(top.key)’s.")
        } else if let top {
            parts.append("\(spelled(total).capitalized) fillers, mostly ‘\(top.key)’.")
        }

        if let c = r.pointsCovered, let t = r.pointsTotal, c < t {
            parts.append("Missed \(spelled(t - c)) point\(t - c == 1 ? "" : "s").")
        } else if let a = r.adherence, a < 0.7 {
            parts.append("Wandered off the page.")
        }

        let rate = Double(total) / max(1, r.duration / 60)
        let good = (100...170).contains(wpm) && rate <= 2.5 && (r.adherence ?? 1) >= 0.8
            && (r.pointsSkipped ?? 0) == 0 && (r.reached ?? 1) >= 0.9
        parts.append(good ? "Ship it." : "One more take.")
        return parts.joined(separator: " ")
    }
}

// MARK: - Strip chart

/// Words-per-minute over time as a pen-recorder strip: fine grid, the easy-to-follow band in cue wash,
/// a stepped ink trace, the average as a dashed line, sprints over 175 wpm in amber. Hover reads a bucket.
struct PaceSparkline: View {
    var series: [Double]
    var bucketSeconds: Double
    var duration: Double
    var average: Double? = nil
    @State private var hover: Int?

    var body: some View {
        GeometryReader { g in
            let maxV: Double = max(220, (series.max() ?? 0) * 1.08)
            let gutter: CGFloat = 26
            let w = g.size.width - gutter, h = g.size.height - 16
            let n = max(1, series.count)
            let bw = w / CGFloat(n)
            let y: (Double) -> CGFloat = { h - CGFloat(min($0, maxV) / maxV) * h }
            ZStack(alignment: .topLeading) {
                // Fine recorder grid.
                Path { p in
                    for v in stride(from: 50.0, through: maxV, by: 50) { p.move(to: CGPoint(x: 0, y: y(v))); p.addLine(to: CGPoint(x: w, y: y(v))) }
                    let ticks = max(1, Int(duration / 30))
                    for i in 0...ticks { let x = w * CGFloat(i) / CGFloat(ticks); p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: h)) }
                }
                .stroke(HaloColor.hairline, lineWidth: 0.5)
                // Band.
                Rectangle().fill(HaloColor.cueWash).frame(width: w, height: y(120) - y(160)).offset(y: y(160))
                // Average.
                if let average {
                    Path { p in p.move(to: CGPoint(x: 0, y: y(average))); p.addLine(to: CGPoint(x: w, y: y(average))) }
                        .stroke(HaloColor.inkTertiary, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    Text("AVG \(Int(average.rounded()))").font(HaloType.mono(9, .medium)).foregroundStyle(HaloColor.inkSecondary)
                        .fixedSize().offset(x: w + 4, y: y(average) - 6)
                }
                // Stepped trace with a faint fill.
                stepPath(bw: bw, y: y, close: h).fill(HaloColor.ink.opacity(0.06))
                stepPath(bw: bw, y: y, close: nil)
                    .stroke(HaloColor.ink, style: StrokeStyle(lineWidth: 1.5, lineCap: .square, lineJoin: .miter))
                // Sprints.
                ForEach(Array(series.enumerated()).filter { $0.element > 175 }, id: \.offset) { i, v in
                    Rectangle().fill(HaloColor.skipped).frame(width: bw, height: 2).offset(x: CGFloat(i) * bw, y: y(v) - 1)
                }
                // Right-hand scale.
                ForEach([100.0, 150.0, 200.0], id: \.self) { v in
                    if average.map({ abs($0 - v) > 14 }) ?? true {
                        Text("\(Int(v))").font(HaloType.mono(9)).foregroundStyle(HaloColor.inkTertiary)
                            .fixedSize().offset(x: w + 4, y: y(v) - 6)
                    }
                }
                if let i = hover, series.indices.contains(i) {
                    Rectangle().fill(HaloColor.cue).frame(width: 1, height: h).offset(x: CGFloat(i) * bw + bw / 2)
                    Text("\(HaloFormat.runTime(Double(i) * bucketSeconds))  \(Int(series[i].rounded())) wpm")
                        .font(HaloType.mono(10.5, .medium)).foregroundStyle(HaloColor.ink)
                        .padding(.horizontal, 6).frame(height: 18)
                        .background(RoundedRectangle(cornerRadius: HaloRadius.chip).fill(HaloColor.raised)
                            .overlay(RoundedRectangle(cornerRadius: HaloRadius.chip).strokeBorder(HaloColor.hairline)))
                        .fixedSize()
                        .offset(x: min(max(0, CGFloat(i) * bw - 50), w - 116), y: 2)
                }
                HStack {
                    Text("0:00")
                    Spacer()
                    Text(HaloFormat.runTime(duration / 2))
                    Spacer()
                    Text(HaloFormat.runTime(duration))
                }
                .font(HaloType.mono(9.5)).foregroundStyle(HaloColor.inkTertiary)
                .frame(width: w).offset(y: h + 4)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): hover = min(n - 1, max(0, Int(p.x / bw)))
                case .ended: hover = nil
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Pace over time")
        .accessibilityValue(series.map { "\(Int($0.rounded()))" }.joined(separator: ", ") + " words per minute")
    }

    private func stepPath(bw: CGFloat, y: (Double) -> CGFloat, close: CGFloat?) -> Path {
        Path { p in
            guard !series.isEmpty else { return }
            if let close { p.move(to: CGPoint(x: 0, y: close)); p.addLine(to: CGPoint(x: 0, y: y(series[0]))) }
            else { p.move(to: CGPoint(x: 0, y: y(series[0]))) }
            for (i, v) in series.enumerated() {
                let x0 = CGFloat(i) * bw
                p.addLine(to: CGPoint(x: x0, y: y(v)))
                p.addLine(to: CGPoint(x: x0 + bw, y: y(v)))
            }
            if let close { p.addLine(to: CGPoint(x: CGFloat(series.count) * bw, y: close)); p.closeSubpath() }
        }
    }
}

extension RehearsalReport {
    /// Sample data for previews and the `--report-demo` flag.
    static let sample = RehearsalReport(
        title: "Q3 product update", mode: .script, duration: 312, wordsSpoken: 742, averageWPM: 143,
        paceSeries: [118, 132, 141, 150, 158, 171, 184, 176, 162, 149, 140, 137, 145, 152, 139, 128, 134, 146, 151, 143],
        bucketSeconds: 15.6, fillers: ["um": 6, "like": 4, "you know": 2, "so": 3], adherence: 0.91, reached: 1.0,
        take: 3, date: Date(timeIntervalSince1970: 1_795_615_320), estimatedDuration: 293)

    /// A clean take (talking points) for snapshots.
    static let sampleClean = RehearsalReport(
        title: "All-hands talking points", mode: .points, duration: 184, wordsSpoken: 441, averageWPM: 144,
        paceSeries: [128, 139, 146, 150, 148, 141, 144, 152, 147, 139, 143, 149], bucketSeconds: 15.3,
        fillers: ["um": 2], pointsCovered: 6, pointsSkipped: 0, pointsTotal: 6, take: 1,
        date: Date(timeIntervalSince1970: 1_795_618_920))
}
