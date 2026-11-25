import AppKit
import SwiftUI
import HaloCore

/// Opens (or reuses) the small report window shown when a session ends.
@MainActor
enum RehearsalReportWindow {
    private static var window: NSWindow?

    static func show(_ report: RehearsalReport) {
        let view = RehearsalReportView(report: report) { window?.close() }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 580),
                             styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        window?.contentView = NSHostingView(rootView: view)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// Re-open the most recent report, if there is one.
    static func showLast() {
        if let r = RehearsalRecorder.shared.lastReport { show(r) }
        else {
            let a = NSAlert()
            a.messageText = "No rehearsal yet"
            a.informativeText = "Start a script and talk through it — when you stop, Halo shows your pace, filler words and how closely you followed the script."
            a.runModal()
        }
    }
}

struct RehearsalReportView: View {
    var report: RehearsalReport
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 3) {
                Text("REHEARSAL").font(.system(size: 11, weight: .semibold)).tracking(1.2).foregroundStyle(.secondary)
                Text(report.title).font(.system(size: 22, weight: .bold, design: .rounded)).lineLimit(1)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                StatTile(label: "Duration", value: Duration.seconds(report.duration).formatted(.time(pattern: .minuteSecond)),
                         note: "\(report.wordsSpoken) words")
                let pace = Pace(wpm: report.averageWPM)
                StatTile(label: "Average pace", value: "\(Int(report.averageWPM.rounded())) wpm",
                         note: pace.isFast ? "On the fast side" : (pace.isSlow ? "On the slow side" : "Comfortable"),
                         noteIcon: pace.symbol, warn: pace.isFast || pace.isSlow)
                StatTile(label: "Filler words", value: "\(report.fillerTotal)",
                         note: fillerNote, warn: fillerRate > 4)
                if let adherence = report.adherence {
                    StatTile(label: "Script adherence", value: "\(Int((adherence * 100).rounded()))%",
                             note: report.reached.map { "Reached \(Int(($0 * 100).rounded()))% of the script" } ?? "")
                } else if let covered = report.pointsCovered, let total = report.pointsTotal {
                    StatTile(label: "Points covered", value: "\(covered) of \(total)",
                             note: (report.pointsSkipped ?? 0) > 0 ? "\(report.pointsSkipped!) skipped" : "None skipped",
                             noteIcon: (report.pointsSkipped ?? 0) > 0 ? "arrow.uturn.backward" : nil,
                             warn: (report.pointsSkipped ?? 0) > 0)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Pace over time").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("Shaded: 120–160 wpm, a comfortable range").font(.caption).foregroundStyle(.secondary)
                }
                PaceSparkline(series: report.paceSeries, bucketSeconds: report.bucketSeconds, duration: report.duration)
                    .frame(height: 92)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quaternary.opacity(0.5)))

            if !report.fillers.isEmpty {
                HStack(spacing: 6) {
                    ForEach(report.fillers.sorted { $0.value > $1.value }, id: \.key) { k, v in
                        HStack(spacing: 4) {
                            Text("“\(k)”")
                            Text("\(v)").foregroundStyle(.secondary).monospacedDigit()
                        }
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Capsule().fill(.quaternary.opacity(0.6)))
                    }
                }
            }

            Spacer(minLength: 0)
            HStack {
                Label("Stays on this Mac. Nothing is uploaded.", systemImage: "lock.fill")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction).controlSize(.large)
            }
        }
        .padding(.horizontal, 24).padding(.top, 34).padding(.bottom, 20)
        .frame(width: 480, height: 580)
    }

    private var fillerRate: Double { Double(report.fillerTotal) / max(1, report.duration / 60) }
    private var fillerNote: String {
        let r = fillerRate
        return r < 0.5 ? "Clean delivery" : String(format: "%.1f per minute", r)
    }
}

struct StatTile: View {
    var label: String
    var value: String
    var note: String
    var noteIcon: String?
    var warn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
            HStack(spacing: 4) {
                if let noteIcon { Image(systemName: noteIcon) }
                Text(note).lineLimit(1)
            }
            .font(.system(size: 11.5))
            .foregroundStyle(warn ? Color.orange : Color.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quaternary.opacity(0.5)))
    }
}

/// Single-series line of words-per-minute over time, with the comfortable band shaded and a hover readout.
struct PaceSparkline: View {
    var series: [Double]
    var bucketSeconds: Double
    var duration: Double
    @State private var hover: Int?

    var body: some View {
        GeometryReader { g in
            let maxV = max(200, (series.max() ?? 0) * 1.1)
            let w = g.size.width, h = g.size.height - 14
            let x: (Int) -> CGFloat = { series.count <= 1 ? w / 2 : CGFloat($0) / CGFloat(series.count - 1) * w }
            let y: (Double) -> CGFloat = { h - CGFloat($0 / maxV) * h }
            ZStack(alignment: .topLeading) {
                // Comfortable band.
                Rectangle().fill(Color.accentColor.opacity(0.08))
                    .frame(width: w, height: y(120) - y(160)).offset(y: y(160))
                Path { p in p.move(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: w, y: h)) }
                    .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                Path { p in
                    for (i, v) in series.enumerated() {
                        let pt = CGPoint(x: x(i), y: y(v))
                        i == 0 ? p.move(to: pt) : p.addLine(to: pt)
                    }
                }
                .stroke(Color.orange, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if let i = hover, series.indices.contains(i) {
                    Path { p in p.move(to: CGPoint(x: x(i), y: 0)); p.addLine(to: CGPoint(x: x(i), y: h)) }
                        .stroke(Color.secondary.opacity(0.4), lineWidth: 1)
                    Circle().fill(Color.orange).frame(width: 8, height: 8)
                        .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                        .offset(x: x(i) - 4, y: y(series[i]) - 4)
                    Text("\(Duration.seconds(Double(i) * bucketSeconds).formatted(.time(pattern: .minuteSecond))) · \(Int(series[i].rounded())) wpm")
                        .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(.regularMaterial))
                        .fixedSize()
                        .offset(x: min(max(0, x(i) - 50), w - 110), y: -2)
                }
                HStack {
                    Text("0:00")
                    Spacer()
                    Text(Duration.seconds(duration).formatted(.time(pattern: .minuteSecond)))
                }
                .font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit()
                .offset(y: h + 2)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p):
                    hover = series.count <= 1 ? 0 : Int((p.x / w * CGFloat(series.count - 1)).rounded())
                case .ended: hover = nil
                }
            }
        }
    }
}

extension RehearsalReport {
    /// Sample data for previews and the `--report-demo` flag.
    static let sample = RehearsalReport(
        title: "Q3 product update", mode: .script, duration: 312, wordsSpoken: 742, averageWPM: 143,
        paceSeries: [118, 132, 141, 150, 158, 171, 184, 176, 162, 149, 140, 137, 145, 152, 139, 128, 134, 146, 151, 143],
        bucketSeconds: 15.6, fillers: ["um": 6, "like": 4, "you know": 2, "so": 3], adherence: 0.91, reached: 1.0)
}
