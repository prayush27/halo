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
    /// How many reports this script has had, this one included ("3rd run").
    var take: Int = 1
    var date = Date()
    /// Run time the script was estimated at (140 wpm), for "+0:19 over estimate".
    var estimatedDuration: TimeInterval?
    /// Silences of `Timeline.pauseThreshold` or longer between words (not counting the end of the run).
    var pauses: [Pause] = []
    /// Fine pace for the report's strip: `Timeline.stripBars` values, smoothed wpm, 0 inside pauses.
    var strip: [Double] = []
    /// Script mode: roughly when each new paragraph began (seconds into the run).
    var paragraphTimes: [Double] = []
    /// Roughly when each counted filler was said (seconds into the run), for the ticks under the pace strip.
    var fillerTimes: [Double] = []

    struct Pause: Equatable {
        var at: TimeInterval
        var length: TimeInterval
    }
}

/// Derived timing from the recorder's (time, words heard so far) samples: pauses and the fine pace strip.
enum Timeline {
    static let pauseThreshold: TimeInterval = 2
    static let stripBars = 84

    /// Running maximum of the word count, so recognizer revisions never read as negative speech.
    static func monotone(_ samples: [(t: TimeInterval, n: Int)]) -> [(t: TimeInterval, n: Int)] {
        var top = 0
        return samples.sorted { $0.t < $1.t }.map { s in top = max(top, s.n); return (s.t, top) }
    }

    static func pauses(_ samples: [(t: TimeInterval, n: Int)]) -> [RehearsalReport.Pause] {
        var out: [RehearsalReport.Pause] = []
        var last: (t: TimeInterval, n: Int)?
        for s in monotone(samples) where s.n > (last?.n ?? 0) {
            if let l = last, s.t - l.t >= pauseThreshold { out.append(.init(at: l.t, length: s.t - l.t)) }
            last = s
        }
        return out
    }

    /// Smoothed words per minute at evenly spaced points, zeroed inside pauses.
    static func strip(_ samples: [(t: TimeInterval, n: Int)], duration: TimeInterval,
                      pauses: [RehearsalReport.Pause]) -> [Double] {
        let s = monotone(samples)
        guard duration > 0, !s.isEmpty else { return [] }
        func words(at t: TimeInterval) -> Double {
            guard let i = s.lastIndex(where: { $0.t <= t }) else { return 0 }
            return Double(s[i].n)
        }
        let half = max(1.5, min(4, duration / 8))
        let step = duration / Double(stripBars)
        return (0..<stripBars).map { b in
            let t = (Double(b) + 0.5) * step
            if pauses.contains(where: { t >= $0.at && t <= $0.at + $0.length }) { return 0 }
            let a = max(0, t - half), z = min(duration, t + half)
            return max(0, words(at: z) - words(at: a)) / max(1, z - a) * 60
        }
    }
}

/// Counts runs per script title. Only the counter is kept (UserDefaults); the stats aren't.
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
    /// Paused time is excluded from the session clock, so duration and WPM reflect speaking time.
    private var pausedAt: Date?
    private var pausedTotal: TimeInterval = 0
    private var title = ""
    private var mode: PromptMode = .script
    /// The live document this session began with. Slide sync swaps in each slide's notes (`loadLive`), and the
    /// model then only knows the last slide, so script/points comparisons would be wrong: they're left out.
    private var startDocumentID: UUID?
    private var contentSwapped = false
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
        model.$liveDocument.sink { [weak self] doc in
            guard let self, self.sessionStart != nil, model.isLive, let id = self.startDocumentID else { return }
            if doc?.id != id { self.contentSwapped = true }
        }.store(in: &cancellables)
        model.$isPaused.removeDuplicates().sink { [weak self] paused in
            guard let self, self.sessionStart != nil else { return }
            if paused { self.pausedAt = self.pausedAt ?? Date() }
            else if let p = self.pausedAt { self.pausedTotal += Date().timeIntervalSince(p); self.pausedAt = nil }
        }.store(in: &cancellables)
    }

    private func begin(_ model: AppModel) {
        committed = []; segment = []; samples = []; liveWPM = nil
        sessionStart = Date(); pausedAt = nil; pausedTotal = 0
        title = model.liveDocument?.title ?? "Session"
        mode = model.liveDocument?.mode ?? .script
        startDocumentID = model.liveDocument?.id; contentSwapped = false
    }

    private var sessionTime: TimeInterval {
        sessionStart.map { max(0, (pausedAt ?? Date()).timeIntervalSince($0) - pausedTotal) } ?? 0
    }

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
        defer { sessionStart = nil; pausedAt = nil; pausedTotal = 0; liveWPM = nil }
        let heard = committed + segment
        let duration = max(model.elapsed, sessionTime)
        guard duration >= 5, heard.count >= 5 else { return }
        // After a slide-sync swap only pace and fillers are meaningful (see `startDocumentID`).
        let swapped = contentSwapped
        var report = Self.makeReport(title: title, mode: mode, duration: duration, heard: heard, samples: samples,
                                     scriptWords: swapped ? [] : model.words, position: swapped ? 0 : model.position,
                                     points: swapped ? [] : model.pointStates)
        report.take = TakeCounter.next(for: title)
        report.date = Date()
        lastReport = report
        if model.settings.showRehearsalReport { onReport?(report) }
    }

    static func makeReport(title: String, mode: PromptMode, duration: TimeInterval, heard: [String],
                           samples: [(t: TimeInterval, n: Int)], scriptWords: [ScriptWord], position: Int,
                           points: [PointState]) -> RehearsalReport {
        // Fillers, and roughly when each was said: when the heard word count first reached it.
        var fillers: [String: Int] = [:]
        var fillerAt: [String: [Double]] = [:]
        let timeline = Timeline.monotone(samples)
        func time(ofWord i: Int) -> Double { timeline.first { $0.n > i }?.t ?? duration }
        for (i, w) in heard.enumerated() {
            if singleFillers.contains(w) {
                let key = ["umm": "um", "uhh": "uh", "erm": "um", "er": "uh"][w] ?? w
                fillers[key, default: 0] += 1
                fillerAt[key, default: []].append(time(ofWord: i))
            }
            if w == "you", i + 1 < heard.count, heard[i + 1] == "know" {
                fillers["you know", default: 0] += 1
                fillerAt["you know", default: []].append(time(ofWord: i))
            }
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
        report.pauses = Timeline.pauses(samples)
        report.strip = Timeline.strip(samples, duration: duration, pauses: report.pauses)
        // Script words that were discounted above drop out of the ticks too (the latest ones are kept).
        report.fillerTimes = fillers.flatMap { k, n in (fillerAt[k] ?? []).suffix(n) }.sorted()
        switch mode {
        case .script where !scriptWords.isEmpty:
            var bag: [String: Int] = [:]
            for w in heard { bag[w, default: 0] += 1 }
            var matched = 0
            for w in scriptWords where (bag[w.normalized] ?? 0) > 0 { matched += 1; bag[w.normalized]! -= 1 }
            report.adherence = Double(matched) / Double(scriptWords.count)
            report.reached = Double(min(position, scriptWords.count)) / Double(scriptWords.count)
            report.estimatedDuration = Double(scriptWords.count) / 140 * 60
            // Paragraph starts, placed where the heard word count reached them (scaled for skipped words).
            let end = min(position, scriptWords.count)
            let ratio = end > 0 ? Double(heard.count) / Double(end) : 1
            let mono = Timeline.monotone(samples)
            for i in 1..<max(1, end) where scriptWords[i].paragraph != scriptWords[i - 1].paragraph {
                let target = Int((Double(i) * ratio).rounded())
                if let s = mono.first(where: { $0.n >= target }) { report.paragraphTimes.append(s.t) }
            }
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
