import Foundation
import QuartzCore
import HaloCore

/// Side channel from the live session to the prompter renderer. Read every display frame, so it deliberately
/// isn't `@Published`: voice activity changes many times a second and must not re-render SwiftUI.
@MainActor
final class LiveFollowSignal {
    static let shared = LiveFollowSignal()
    /// Last time voice was heard (loud input frame or transcript), on the `CACurrentMediaTime` clock.
    var voiceAt: CFTimeInterval = 0
    /// What produced the latest position.
    private(set) var event: TrackerEvent = .none
    /// True if the latest position came from a manual move (click, arrows, sentence step, restart).
    private(set) var manual = false
    /// Tracker hints for the latest position (see `ScriptTracker.lookahead` / `currentSentenceRange`).
    private(set) var lookahead = 0
    private(set) var sentenceEnd = 0

    func heardVoice() { voiceAt = CACurrentMediaTime() }

    func commit(event: TrackerEvent, manual: Bool, lookahead: Int, sentenceEnd: Int) {
        self.event = event; self.manual = manual; self.lookahead = lookahead; self.sentenceEnd = sentenceEnd
    }

    var voiced: Bool { CACurrentMediaTime() - voiceAt < PrompterTuning.voiceHold }

    var isResync: Bool {
        if manual { return true }
        switch event {
        case .skippedForward, .resyncedBack: return true
        default: return false
        }
    }
}

/// The continuous reading head: a fractional word index that moves smoothly between the tracker's discrete,
/// bursty confirmations. Pure value logic (no UI), stepped once per display frame.
///
/// `display == 7.4` means word 7 is the word to say now and the reader is ~40% of the way to word 8.
struct ReadingHead {
    typealias T = PrompterTuning

    private(set) var display: Double = 0
    private(set) var velocity: Double = 0
    private(set) var target: Double = 0
    private(set) var confirmed = 0
    /// Smoothed speaking rate, words per voiced second.
    private(set) var rate = T.defaultRate
    private(set) var count = 0

    private var cap: Double = 0
    private var targetVelocity: Double = 0
    private var omega = T.headOmega
    private var voicedClock: Double = 0
    private var samples: [(clock: Double, pos: Int)] = []
    private var lastConfirmAt: Double = -.infinity
    private var lastAdvanceAt: Double = -.infinity

    /// Jump straight to `p` (new script, crossfade midpoint).
    mutating func snap(to p: Int, count n: Int) {
        count = n
        confirmed = min(max(0, p), n)
        display = Double(confirmed); target = display; cap = display
        velocity = 0; targetVelocity = 0; omega = T.headOmega
        samples.removeAll()
    }

    /// A new confirmed position from the tracker (or a manual move when `resync`).
    mutating func confirm(_ p: Int, resync: Bool, lookahead: Int, sentenceEnd: Int, now: Double) {
        let prev = confirmed
        confirmed = min(max(0, p), count)
        let c = Double(confirmed)
        cap = Self.cap(confirmed, lookahead: lookahead, sentenceEnd: sentenceEnd, count: count)
        lastConfirmAt = now
        if resync {
            target = c; targetVelocity = 0; omega = T.jumpOmega
            samples.removeAll()
            lastAdvanceAt = -.infinity
            return
        }
        omega = T.headOmega
        if confirmed > prev {
            lastAdvanceAt = now
            samples.append((voicedClock, confirmed))
            measureRate()
        }
        // Never pull the target back for small revisions; only clamp it into the allowed lead.
        target = min(max(target, c), max(c, cap))
    }

    /// Advance one frame. `voiced`: the speaker is making sound now. `following`: live voice-follow is on and
    /// not paused (otherwise the head just settles on the confirmed word).
    mutating func step(dt: Double, now: Double, voiced: Bool, following: Bool) {
        guard dt > 0 else { return }
        if voiced { voicedClock += dt }
        var vt = 0.0
        let c = Double(confirmed)
        let fresh = now - lastAdvanceAt < T.silenceSettle * 2
        if following, voiced, fresh, target < cap {
            // Dead reckoning: glide at the measured rate, easing off as the lead over confirmed grows.
            let lead = target - c
            let gain = max(0, min(1, 1 - (lead - T.softLead) / (T.maxLead - T.softLead)))
            vt = rate * gain
            target = min(target + vt * dt, cap)
        } else if target > c, !voiced || !fresh, now - lastConfirmAt > T.silenceSettle {
            // Silence (or an ad-lib the tracker can't place): ease an unconfirmed lead back onto the confirmed word.
            let old = target
            target += (c - target) * (1 - exp(-dt / T.settleTau))
            if target - c < 0.002 { target = c }
            vt = (target - old) / dt
        }
        targetVelocity = vt

        // Critically damped spring toward the (moving) target, with the target's velocity fed forward so a
        // steady glide has zero lag. Exact solution, so any dt is stable.
        let w = omega
        var e = display - target
        var ev = velocity - vt
        let ex = exp(-w * dt)
        let k = (ev + w * e) * dt
        e = (e + k) * ex
        ev = (ev - w * k) * ex
        display = max(0, min(Double(count), target + e))
        velocity = vt + ev
        if abs(e) < 0.0005, abs(ev) < 0.002 { display = target; velocity = vt; if vt == 0 { omega = T.headOmega } }
    }

    var isSettled: Bool { display == target && targetVelocity == 0 }

    // MARK: Internals

    private mutating func measureRate() {
        samples.removeAll { voicedClock - $0.clock > T.rateWindow }
        guard let first = samples.first, let last = samples.last, last.clock - first.clock >= 1.0 else { return }
        let measured = Double(last.pos - first.pos) / (last.clock - first.clock)
        let clamped = min(max(measured, T.rateRange.lowerBound), T.rateRange.upperBound)
        rate += (clamped - rate) * 0.3
    }

    static func cap(_ p: Int, lookahead: Int, sentenceEnd: Int, count: Int) -> Double {
        let base = Double(p)
        var c = base + T.maxLead
        if lookahead > p {
            c = min(c, Double(lookahead))
        } else if sentenceEnd > p {
            c = min(c, Double(sentenceEnd - 1) + T.sentenceEndAllowance)
        }
        return min(max(c, base), Double(count))
    }
}

/// Critically damped spring in one dimension (used for the scroll offset).
struct Spring1D {
    var value: Double = 0
    var velocity: Double = 0

    mutating func step(toward target: Double, omega w: Double, dt: Double) {
        var e = value - target
        let ex = exp(-w * dt)
        let k = (velocity + w * e) * dt
        e = (e + k) * ex
        velocity = (velocity - w * k) * ex
        value = target + e
    }

    func settled(at target: Double, tolerance: Double = 0.05) -> Bool {
        abs(value - target) < tolerance && abs(velocity) < tolerance * 4
    }
}
