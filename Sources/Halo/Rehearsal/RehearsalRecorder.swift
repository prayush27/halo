import Foundation
import Combine
import HaloCore

/// Stats for one finished session. Local only; never written to disk.
struct RehearsalReport: Equatable {
    var title: String
    var mode: PromptMode
    var duration: TimeInterval
    var wordsSpoken: Int
    var averageWPM: Double
    /// Words-per-minute per time bucket across the session.
    var paceSeries: [Double]
    var bucketSeconds: Double
    var fillers: [String: Int]
    var fillerTotal: Int { fillers.values.reduce(0, +) }
    /// Script mode: share of script words you actually said (0...1).
    var adherence: Double?
    /// Script mode: how far through the script you got (0...1).
    var reached: Double?
    /// Points mode.
    var pointsCovered: Int?
    var pointsSkipped: Int?
    var pointsTotal: Int?
    /// Text of points that were skipped (points mode).
    var skippedPoints: [String] = []
    /// Slate take number: how many reports this script has had, this one included.
    var take: Int = 1
    var date = Date()
    /// Run time the script was estimated at (140 wpm), for "+0:19 over estimate".
    var estimatedDuration: TimeInterval?
}

/// Counts takes per script title, the way a slate does. Only the counter is kept (UserDefaults); the stats aren't.
enum TakeCounter {
    private static let key = "halo.rehearsal.takes"
    static func next(for title: String) -> Int {
        var d = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
        let n = (d[title] ?? 0) + 1
        d[title] = n
        UserDefaults.standard.set(d, forKey: key)
        return n
    }
}

/// Listens to every transcript update during a live session (via `AppModel.transcriptObservers`) and turns
/// it into pace, filler and adherence stats. Also exposes a rolling live WPM for the prompter's pace hint.
@MainActor
final class RehearsalRecorder: ObservableObject {
    static let shared = RehearsalRecorder()

    /// Rolling words-per-minute over the last ~15 s of speech (nil until there's enough signal).
    @Published private(set) var liveWPM: Double?
    @Published private(set) var lastReport: RehearsalReport?

    /// Called when a report is ready (the app shows the report window).
    var onReport: ((RehearsalReport) -> Void)?

    private var committed: [String] = []
    private var segment: [String] = []
    private var samples: [(t: TimeInterval, n: Int)] = []
    private var sessionStart: Date?
    private var title = ""
    private var mode: PromptMode = .script
    private var cancellables: Set<AnyCancellable> = []
    private var registered = false

    static let singleFillers: Set<String> = ["um", "uh", "umm", "uhh", "erm", "er", "like", "so"]

    func register() {
        let model = AppModel.shared
        guard !registered else { return }
        registered = true
        model.transcriptObservers.append { [weak self] u in
            MainActor.assumeIsolated { self?.ingest(u) }
        }
        model.$isLive.removeDuplicates().dropFirst().sink { [weak self] live in
            guard let self else { return }
            if live { self.begin(model) } else { self.finish(model) }
        }.store(in: &cancellables)
    }

    private func begin(_ model: AppModel) {
        committed = []; segment = []; samples = []; liveWPM = nil
        sessionStart = Date()
        title = model.liveDocument?.title ?? "Session"
        mode = model.liveDocument?.mode ?? .script
    }

    private var sessionTime: TimeInterval { sessionStart.map { Date().timeIntervalSince($0) } ?? 0 }

    func ingest(_ u: TranscriptUpdate) {
        if sessionStart == nil { sessionStart = Date() }
        segment = TextNormalizer.words(u.text)
        if u.isFinal { committed += segment; segment = [] }
        let t = sessionTime
        samples.append((t, committed.count + segment.count))
        updateLiveWPM(now: t)
    }

    private func updateLiveWPM(now: TimeInterval) {
        let window: TimeInterval = 15
        guard let latest = samples.last, now > 4 else { liveWPM = nil; return }
        let from = samples.last { $0.t <= now - window } ?? samples.first!
        let span = max(4, now - from.t)
        let wpm = Double(latest.n - from.n) / span * 60
        liveWPM = liveWPM.map { $0 * 0.6 + wpm * 0.4 } ?? wpm
    }

    private func finish(_ model: AppModel) {
        defer { sessionStart = nil; liveWPM = nil }
        let heard = committed + segment
        let duration = max(model.elapsed, sessionTime)
        guard duration >= 5, heard.count >= 5 else { return }
        var report = Self.makeReport(title: title, mode: mode, duration: duration, heard: heard, samples: samples,
                                     scriptWords: model.words, position: model.position, points: model.pointStates)
        report.take = TakeCounter.next(for: title)
        report.date = Date()
        lastReport = report
        if model.settings.showRehearsalReport { onReport?(report) }
    }

    static func makeReport(title: String, mode: PromptMode, duration: TimeInterval, heard: [String],
                           samples: [(t: TimeInterval, n: Int)], scriptWords: [ScriptWord], position: Int,
                           points: [PointState]) -> RehearsalReport {
        // Fillers.
        var fillers: [String: Int] = [:]
        for (i, w) in heard.enumerated() {
            if singleFillers.contains(w) {
                let key = ["umm": "um", "uhh": "uh", "erm": "um", "er": "uh"][w] ?? w
                fillers[key, default: 0] += 1
            }
            if w == "you", i + 1 < heard.count, heard[i + 1] == "know" { fillers["you know", default: 0] += 1 }
        }
        // "like", "so" and "you know" are often real words: in script mode, don't count the ones the script
        // itself asked you to say.
        if mode == .script {
            let said = scriptWords.prefix(min(position, scriptWords.count)).map(\.normalized)
            var inScript: [String: Int] = [:]
            for (i, w) in said.enumerated() {
                if w == "like" || w == "so" { inScript[w, default: 0] += 1 }
                if w == "you", i + 1 < said.count, said[i + 1] == "know" { inScript["you know", default: 0] += 1 }
            }
            for (k, n) in inScript { fillers[k] = max(0, (fillers[k] ?? 0) - n) }
            fillers = fillers.filter { $0.value > 0 }
        }
        // Pace series: ~24 buckets, at least 5 s each.
        let bucket = max(5, (duration / 24).rounded())
        let count = max(1, Int((duration / bucket).rounded(.up)))
        var series = [Double](repeating: 0, count: count)
        var prevN = 0
        for b in 0..<count {
            let end = Double(b + 1) * bucket
            let n = samples.last { $0.t <= end }?.n ?? prevN
            series[b] = Double(max(0, n - prevN)) / min(bucket, max(1, duration - Double(b) * bucket)) * 60
            prevN = n
        }

        var report = RehearsalReport(title: title, mode: mode, duration: duration, wordsSpoken: heard.count,
                                     averageWPM: Double(heard.count) / max(duration, 1) * 60,
                                     paceSeries: series, bucketSeconds: bucket, fillers: fillers)
        switch mode {
        case .script where !scriptWords.isEmpty:
            var bag: [String: Int] = [:]
            for w in heard { bag[w, default: 0] += 1 }
            var matched = 0
            for w in scriptWords where (bag[w.normalized] ?? 0) > 0 { matched += 1; bag[w.normalized]! -= 1 }
            report.adherence = Double(matched) / Double(scriptWords.count)
            report.reached = Double(min(position, scriptWords.count)) / Double(scriptWords.count)
            report.estimatedDuration = Double(scriptWords.count) / 140 * 60
        case .points where !points.isEmpty:
            report.pointsCovered = points.filter { $0.status == .covered }.count
            report.pointsSkipped = points.filter { $0.status == .skipped }.count
            report.pointsTotal = points.count
            report.skippedPoints = points.filter { $0.status == .skipped }.map(\.text)
        default: break
        }
        return report
    }
}
