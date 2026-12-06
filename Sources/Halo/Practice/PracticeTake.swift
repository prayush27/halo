import AppKit
import Combine
import HaloCore

// Practice on camera: one recorded run of a script, and the list of them.
//
// The movie lives in ~/Movies/Halo (the user's file, theirs to keep or move). What Halo needs to play it back
// against the script (when each word came up, what the recognizer heard and when, the report) lives beside the
// library in Application Support, keyed by take. Nothing leaves the Mac.

/// One practice run: a movie plus the session timeline needed to sync it to the script.
struct PracticeTake: Codable, Identifiable, Equatable {
    var id = UUID()
    /// The script it was practised from (nil for slide notes or a deleted script).
    var scriptID: UUID?
    var title: String
    var mode: PromptMode
    /// The text the prompter showed: the script body, or the talking points one per paragraph.
    var text: String
    var moviePath: String
    var date: Date
    /// Length of the live session.
    var duration: TimeInterval
    /// Session time at the movie's first frame (the camera starts a moment after the prompter).
    var videoOffset: TimeInterval
    /// (session time, index of the next word to say), recorded whenever the prompter moved.
    var positions: [Sample]
    /// Words the recognizer heard, each stamped with the session time it first appeared.
    var heard: [HeardWord]
    var report: StoredReport?
    /// Stretches of the movie where you looked away (movie time). Nil until the movie has been looked at.
    var lookedAway: [Span]?

    struct Sample: Codable, Equatable { var t: Double; var w: Int }
    struct HeardWord: Codable, Equatable { var t: Double; var word: String }
    struct Span: Codable, Equatable { var start: Double; var end: Double }

    var movieURL: URL { URL(fileURLWithPath: moviePath) }
    var movieExists: Bool { FileManager.default.fileExists(atPath: moviePath) }

    /// The words of `text`, numbered the way the tracker numbered them during the run.
    var words: [ScriptWord] { TextNormalizer.tokenize(text) }

    /// What the prompter showed for a talking-points list: one point per paragraph.
    static func text(for doc: ScriptDocument) -> String {
        doc.mode == .points ? doc.points.joined(separator: "\n\n") : doc.body
    }
}

// MARK: - Timeline (movie time)

/// The take's timeline in movie time: which word was current at any moment, when each word came up, where the
/// fillers and the long pauses were. Built once per take.
struct PracticeTimeline {
    let take: PracticeTake
    let words: [ScriptWord]
    /// Movie times of each filler ("um", "uh", "like", "you know"…).
    let fillers: [Double]
    /// Silences of two seconds or more (movie time).
    let pauses: [PracticeTake.Span]
    /// Prompter samples, sorted, in movie time.
    private let samples: [PracticeTake.Sample]

    init(_ take: PracticeTake) {
        self.take = take
        let words = take.words
        self.words = words
        samples = take.positions.map { .init(t: $0.t - take.videoOffset, w: $0.w) }.sorted { $0.t < $1.t }
        fillers = Self.fillerTimes(take, words: words).map { $0 - take.videoOffset }
        var counted: [(t: TimeInterval, n: Int)] = []
        for (i, h) in take.heard.enumerated() { counted.append((h.t, i + 1)) }
        pauses = Timeline.pauses(counted).map { .init(start: $0.at - take.videoOffset, end: $0.at + $0.length - take.videoOffset) }
    }

    /// The word lit at movie time `t`: the last word the prompter had passed. Nil before the first word.
    func currentWord(at t: Double) -> Int? {
        guard let s = samples.last(where: { $0.t <= t }), s.w > 0, !words.isEmpty else { return nil }
        return min(s.w, words.count) - 1
    }

    /// When word `i` came up, a beat early so you hear its start. Nil if the run never got there.
    func time(ofWord i: Int) -> Double? {
        guard let s = samples.first(where: { $0.w > i }) else { return nil }
        return max(0, s.t - 0.35)
    }

    /// Furthest word the run reached.
    var reached: Int { samples.map(\.w).max() ?? 0 }

    /// Fillers stamped with the session time they were heard. "um" and "uh" always count; "like", "so" and
    /// "you know" only when the script didn't ask for them nearby (as the rehearsal report does).
    static func fillerTimes(_ take: PracticeTake, words: [ScriptWord]) -> [Double] {
        let heard = take.heard
        let sorted = take.positions.sorted { $0.t < $1.t }
        func scriptNear(_ t: Double, has word: String) -> Bool {
            guard take.mode == .script else { return false }
            let p = sorted.last { $0.t <= t }?.w ?? 0
            let lo = max(0, p - 6), hi = min(words.count, p + 4)
            return lo < hi && words[lo..<hi].contains { $0.normalized == word }
        }
        var out: [Double] = []
        for (i, h) in heard.enumerated() {
            let w = h.word
            if ["um", "uh", "umm", "uhh", "erm", "er"].contains(w) { out.append(h.t); continue }
            if w == "like" || w == "so", !scriptNear(h.t, has: w) {
                out.append(h.t)
            }
            if w == "you", i + 1 < heard.count, heard[i + 1].word == "know", !scriptNear(h.t, has: "know") {
                out.append(h.t)
            }
        }
        return out
    }
}

// MARK: - The report, kept

/// The rehearsal report, in a form that can be saved with the take (the live report itself is never saved).
struct StoredReport: Codable, Equatable {
    var title: String
    var mode: PromptMode
    var duration: TimeInterval
    var wordsSpoken: Int
    var averageWPM: Double
    var paceSeries: [Double]
    var bucketSeconds: Double
    var fillers: [String: Int]
    var adherence: Double?
    var reached: Double?
    var pointsCovered: Int?
    var pointsSkipped: Int?
    var pointsTotal: Int?
    var skippedPoints: [String]
    var take: Int
    var date: Date
    var estimatedDuration: TimeInterval?
    var pauses: [[Double]]
    var strip: [Double]
    var paragraphTimes: [Double]
    /// Added in v4; absent in older takes.
    var fillerTimes: [Double]?

    init(_ r: RehearsalReport) {
        title = r.title; mode = r.mode; duration = r.duration; wordsSpoken = r.wordsSpoken
        averageWPM = r.averageWPM; paceSeries = r.paceSeries; bucketSeconds = r.bucketSeconds; fillers = r.fillers
        adherence = r.adherence; reached = r.reached; pointsCovered = r.pointsCovered; pointsSkipped = r.pointsSkipped
        pointsTotal = r.pointsTotal; skippedPoints = r.skippedPoints; take = r.take; date = r.date
        estimatedDuration = r.estimatedDuration; pauses = r.pauses.map { [$0.at, $0.length] }
        strip = r.strip; paragraphTimes = r.paragraphTimes; fillerTimes = r.fillerTimes
    }

    var report: RehearsalReport {
        var r = RehearsalReport(title: title, mode: mode, duration: duration, wordsSpoken: wordsSpoken,
                                averageWPM: averageWPM, paceSeries: paceSeries, bucketSeconds: bucketSeconds,
                                fillers: fillers)
        r.adherence = adherence; r.reached = reached; r.pointsCovered = pointsCovered; r.pointsSkipped = pointsSkipped
        r.pointsTotal = pointsTotal; r.skippedPoints = skippedPoints; r.take = take; r.date = date
        r.estimatedDuration = estimatedDuration
        r.pauses = pauses.compactMap { $0.count == 2 ? .init(at: $0[0], length: $0[1]) : nil }
        r.strip = strip; r.paragraphTimes = paragraphTimes; r.fillerTimes = fillerTimes ?? []
        return r
    }
}

// MARK: - Library

/// Every practice take whose movie still exists, newest first.
@MainActor
final class PracticeLibrary: ObservableObject {
    static let shared = PracticeLibrary()

    @Published private(set) var takes: [PracticeTake] = []
    /// Snapshot runs set this so sample takes never touch the user's files.
    var ephemeral = false

    private let url: URL = AppModel.shared.store.dir.appendingPathComponent("practice.json")

    private init() {
        if let data = try? Data(contentsOf: url), let t = try? JSONDecoder.halo.decode([PracticeTake].self, from: data) {
            // A movie the user deleted or moved in Finder takes its take with it.
            takes = t.filter(\.movieExists).sorted { $0.date > $1.date }
        }
    }

    /// Where new movies go: ~/Movies/Halo.
    static var folder: URL {
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        let d = movies.appendingPathComponent("Halo", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// "Best man toast 2026-12-05 at 14.02.mov", never overwriting an existing file.
    static func newMovieURL(title: String, date: Date = Date()) -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        var name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = "Practice" }
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        if name.count > 60 { name = String(name.prefix(60)).trimmingCharacters(in: .whitespaces) }
        let base = "\(name) \(f.string(from: date))"
        var url = folder.appendingPathComponent(base + ".mov")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(n).mov"); n += 1
        }
        return url
    }

    func latest(for scriptID: UUID) -> PracticeTake? {
        takes.first { $0.scriptID == scriptID && $0.movieExists }
    }

    func add(_ take: PracticeTake) {
        takes.removeAll { $0.id == take.id }
        takes.insert(take, at: 0)
        save()
    }

    func update(_ take: PracticeTake) {
        guard let i = takes.firstIndex(where: { $0.id == take.id }) else { return }
        takes[i] = take
        save()
    }

    /// Moves the movie to the Trash (so it can be put back) and forgets the take.
    func delete(_ take: PracticeTake) {
        if !ephemeral, take.movieExists { try? FileManager.default.trashItem(at: take.movieURL, resultingItemURL: nil) }
        takes.removeAll { $0.id == take.id }
        save()
    }

    private func save() {
        guard !ephemeral, let data = try? JSONEncoder.halo.encode(takes) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
