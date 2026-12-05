import AVFoundation
import AppKit
import Combine
import HaloCore

/// Plays a practice take and keeps the script in step with it.
@MainActor
final class PracticePlayer: ObservableObject {
    @Published private(set) var take: PracticeTake
    @Published private(set) var timeline: PracticeTimeline
    @Published private(set) var time: Double = 0
    @Published private(set) var duration: Double
    @Published private(set) var playing = false
    /// The word lit at `time` (nil before the first word).
    @Published private(set) var currentWord: Int?
    /// Snapshot renders draw this frame instead of the live video layer (which `cacheDisplay` can't capture).
    @Published var still: CGImage?

    let player: AVPlayer
    private var observer: Any?
    private var endObserver: NSObjectProtocol?

    init(take: PracticeTake) {
        self.take = take
        timeline = PracticeTimeline(take)
        duration = max(1, take.duration - take.videoOffset)
        player = AVPlayer(url: take.movieURL)
        player.actionAtItemEnd = .pause
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                             object: player.currentItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.playing = false }
        }
        let asset = player.currentItem?.asset
        Task { [weak self] in
            guard let d = try? await asset?.load(.duration), d.seconds.isFinite, d.seconds > 0 else { return }
            self?.duration = d.seconds
        }
    }

    func close() {
        player.pause()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
    }

    private func tick(_ t: Double) {
        guard t.isFinite else { return }
        // A frame-rate clock would re-render every observer; only publish what changed visibly.
        if abs(t - time) >= 1.0 / 60 { time = t }
        let w = timeline.currentWord(at: t)
        if w != currentWord { currentWord = w }
        if still == nil, (player.rate > 0) != playing { playing = player.rate > 0 }
    }

    // MARK: Transport

    func toggle() {
        if playing { player.pause(); playing = false; return }
        if time >= duration - 0.2 { seek(0) }
        player.play()
        playing = true
    }

    /// Snapshots: show the playing state without running the clock.
    func pretendPlaying() { playing = true }

    func skip(_ seconds: Double) { seek(time + seconds) }

    func seek(_ t: Double) {
        let target = max(0, min(duration, t))
        time = target
        currentWord = timeline.currentWord(at: target)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Click a word: play from when you said it.
    func seek(toWord i: Int) {
        guard let t = timeline.time(ofWord: i) else { return }
        seek(t)
        if !playing { player.play(); playing = true }
    }

    /// Updates the take (the looked-away analysis landing, for instance).
    func replace(_ t: PracticeTake) {
        take = t
        timeline = PracticeTimeline(t)
    }

    // MARK: Words for the summary

    /// The report's three sentences, with "You looked away…" taking the last place when there is one.
    var sentences: [String] {
        let gaze = take.lookedAway.flatMap { GazeAnalysis.sentence($0, timeline: timeline) }
        let report = take.report.map { ReportNotes.sentences(for: $0.report) } ?? []
        return Array(report.prefix(gaze == nil ? 3 : 2)) + (gaze.map { [$0] } ?? [])
    }

    var hero: ReportNotes.Hero {
        if let r = take.report { return ReportNotes.hero(for: r.report) }
        let s = Int(take.duration.rounded())
        return .init(value: "\(s)", unit: s == 1 ? "second" : "seconds")
    }
}
