import AppKit
import QuartzCore

/// `--frame-stats=PATH`: a debug frame-time / hitch / motion logger for the prompter.
///
/// - Runs its own display link on the overlay window, so it measures how regularly the main thread services
///   vsync (a blocked main thread shows up as a long interval = a hitch).
/// - The prompter text view reports, once per rendered frame, where the scroll and the reading head are and
///   how long its own per-frame work took.
/// - Main-thread work outside the frame (tracker ingest, SwiftUI updates) is timed with `measure`.
///
/// Writes one CSV row per vsync to PATH and a summary to PATH.summary.txt (and stderr) when the session stops.
@MainActor
final class FrameProbe {
    static let shared = FrameProbe()
    nonisolated static let path: String? = CommandLine.arguments.first { $0.hasPrefix("--frame-stats=") }
        .map { String($0.dropFirst("--frame-stats=".count)) }
    nonisolated static var enabled: Bool { path != nil }

    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var rows: [String] = []
    private var intervals: [Double] = []
    private var nominal: Double = 1.0 / 60
    // Latest sample from the renderer (reset every vsync).
    private var scrollY: Double = .nan
    private var headX: Double = .nan
    private var headY: Double = .nan
    private var head: Double = .nan
    private var frameWork: Double = 0
    private var outsideWork: [String: (count: Int, total: Double, max: Double)] = [:]
    private var outsideThisFrame: Double = 0
    var speaking = false
    private var t0: CFTimeInterval = 0

    func attach(to view: NSView) {
        guard Self.enabled, link == nil else { return }
        let l = view.displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        t0 = CACurrentMediaTime()
        rows = ["t,interval_ms,scroll_y,head_x,head_y,head,speaking,frame_work_ms,outside_work_ms"]
    }

    /// Called by the renderer once per frame it renders.
    func sample(scrollY: CGFloat, headX: CGFloat, headY: CGFloat, head: Double, work: Double) {
        guard Self.enabled else { return }
        self.scrollY = Double(scrollY); self.headX = Double(headX); self.headY = Double(headY)
        self.head = head; frameWork += work
    }

    /// Time a block of main-thread work (e.g. tracker ingest).
    @discardableResult
    func measure<T>(_ name: String, _ body: () -> T) -> T {
        guard Self.enabled else { return body() }
        let a = CACurrentMediaTime()
        let r = body()
        let d = CACurrentMediaTime() - a
        var e = outsideWork[name] ?? (0, 0, 0)
        e.count += 1; e.total += d; e.max = max(e.max, d)
        outsideWork[name] = e
        outsideThisFrame += d
        return r
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.timestamp
        if l.duration > 0 { nominal = l.duration }
        if last > 0 {
            let dt = now - last
            intervals.append(dt)
            let f = { (v: Double) in v.isNaN ? "" : String(format: "%.3f", v) }
            rows.append(String(format: "%.4f,%.2f,", now - t0, dt * 1000) + "\(f(scrollY)),\(f(headX)),\(f(headY)),\(f(head)),\(speaking ? 1 : 0),"
                        + String(format: "%.3f,%.3f", frameWork * 1000, outsideThisFrame * 1000))
        }
        last = now
        scrollY = .nan; headX = .nan; headY = .nan; head = .nan; frameWork = 0; outsideThisFrame = 0
    }

    // MARK: Frame dump

    /// `--frame-dump=DIR [--frame-dump-at=START,END]`: save the script surface at ~30 fps between START and END
    /// seconds after the session starts (default 8–11 s), PNG encoding off the main thread.
    nonisolated static let dumpDir: String? = CommandLine.arguments.first { $0.hasPrefix("--frame-dump=") }
        .map { String($0.dropFirst("--frame-dump=".count)) }
    private static let dumpWindow: (Double, Double) = {
        let v = CommandLine.arguments.first { $0.hasPrefix("--frame-dump-at=") }
            .map { $0.dropFirst("--frame-dump-at=".count).split(separator: ",").compactMap { Double($0) } } ?? []
        return v.count == 2 ? (v[0], v[1]) : (8, 11)
    }()
    private var dumpStart: CFTimeInterval = 0
    private var lastDump: CFTimeInterval = 0
    private var dumpIndex = 0
    private let encoder = DispatchQueue(label: "halo.frame-dump", qos: .utility)

    func dumpFrame(_ view: NSView) {
        guard let dir = Self.dumpDir, view.bounds.width > 1 else { return }
        let now = CACurrentMediaTime()
        if dumpStart == 0 { dumpStart = now; try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }
        let t = now - dumpStart
        guard t >= Self.dumpWindow.0, t <= Self.dumpWindow.1, now - lastDump >= 1.0 / 30 - 0.002,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        lastDump = now
        view.cacheDisplay(in: view.bounds, to: rep)
        let i = dumpIndex; dumpIndex += 1
        let path = (dir as NSString).appendingPathComponent(String(format: "f%04d_%.3f.png", i, t))
        let box = DumpBox(rep)
        encoder.async { try? box.rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
    }

    /// Write the CSV + summary (called when the live session stops, and on quit).
    func flush() {
        guard let path = Self.path else { return }
        guard !intervals.isEmpty else { FileHandle.standardError.write("[frame-stats] no frames (link \(link != nil))\n".data(using: .utf8)!); return }
        try? rows.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        let sorted = intervals.sorted()
        let p = { (q: Double) in sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * q))] * 1000 }
        let hitches = intervals.filter { $0 > nominal * 1.5 }.count
        var s = String(format: "frames %d  nominal %.2f ms  mean %.2f ms  p50 %.2f  p95 %.2f  p99 %.2f  max %.2f  hitches(>1.5x) %d (%.2f%%)\n",
                       intervals.count, nominal * 1000, intervals.reduce(0, +) / Double(intervals.count) * 1000,
                       p(0.5), p(0.95), p(0.99), p(1), hitches, 100 * Double(hitches) / Double(intervals.count))
        for (k, v) in outsideWork.sorted(by: { $0.key < $1.key }) {
            s += String(format: "  %@: n=%d mean %.3f ms max %.3f ms\n", k, v.count, v.total / Double(max(1, v.count)) * 1000, v.max * 1000)
        }
        try? s.write(toFile: path + ".summary.txt", atomically: true, encoding: .utf8)
        FileHandle.standardError.write(("[frame-stats] " + s).data(using: .utf8)!)
    }
}

private final class DumpBox: @unchecked Sendable {
    let rep: NSBitmapImageRep
    init(_ r: NSBitmapImageRep) { rep = r }
}
