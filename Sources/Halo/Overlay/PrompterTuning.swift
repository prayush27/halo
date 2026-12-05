import CoreGraphics
import QuartzCore

/// Every knob that shapes how the prompter moves, in one place.
///
/// Mental model: the tracker gives a *confirmed* word index in bursts (the recognizer delivers 1–4 words every
/// ~0.5–1 s, ~0.55 s late). The prompter keeps a continuous *target* reading head (fractional word index) that
/// dead-reckons forward at the speaker's measured rate while they're talking, and a *displayed* head that
/// chases the target with a critically damped spring (no overshoot; velocity carries across retargets, so a
/// new burst bends the motion instead of restarting it). Scroll, highlight and the spoken/unspoken sweep are
/// all pure functions of the displayed head, evaluated every display frame.
enum PrompterTuning {
    // MARK: Clock
    /// Display-link frame rate range. 120 Hz is indistinguishable from 240 Hz for text this size and halves the work.
    /// `--frame-rate=N` overrides the preferred rate (debug/measurement).
    static let frameRate: CAFrameRateRange = {
        if let v = CommandLine.arguments.first(where: { $0.hasPrefix("--frame-rate=") }).flatMap({ Float($0.dropFirst(13)) }) {
            return CAFrameRateRange(minimum: min(60, v), maximum: v, preferred: v)
        }
        return CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
    }()

    // MARK: Reading head (word space)
    /// Spring angular frequency (rad/s) for the displayed head chasing the target. Critically damped; the
    /// target's own velocity is fed forward, so steady gliding has no lag. ~0.25 s to absorb a burst step.
    static let headOmega: Double = 11
    /// Stiffer spring for re-syncs / manual jumps that glide (rather than crossfade).
    static let jumpOmega: Double = 15

    // MARK: Dead reckoning
    /// Prior speaking rate before we've measured one (≈ 145 wpm).
    static let defaultRate: Double = 2.4
    /// Measured rate is clamped to this band (words / voiced second).
    static let rateRange: ClosedRange<Double> = 1.2...4.5
    /// Window of voiced time the rate is measured over.
    static let rateWindow: Double = 4.0
    /// Time constant of the rate's exponential smoothing.
    static let rateSmoothing: Double = 1.5
    /// Lead over the confirmed position at which dead reckoning starts to ease off (words). The recognizer is
    /// ~0.55 s late, so the speaker really is about a word ahead of what's confirmed.
    static let softLead: Double = 1.0
    /// Hard cap on the lead over the confirmed position (words); the glide reaches zero speed here.
    static let maxLead: Double = 2.4
    /// How far into the last word of a sentence the glide may go before the tracker confirms the sentence end
    /// (unless `lookahead` already points at the next sentence).
    static let sentenceEndAllowance: Double = 0.5
    /// Voice counts as "talking" for this long after the last loud input frame or transcript.
    static let voiceHold: Double = 0.35
    /// Input level that counts as voice.
    static let voiceLevel: Float = 0.06
    /// After this much silence with no new confirmation, an unconfirmed lead eases back to the confirmed word.
    static let silenceSettle: Double = 0.9
    /// Time constant of that ease-back.
    static let settleTau: Double = 0.45

    // MARK: Re-syncs
    /// A confirmed move larger than this (words) that the glide doesn't explain is treated as a re-sync.
    static let resyncWords: Double = 6
    /// Re-syncs farther than this many lines crossfade instead of gliding.
    static let crossfadeLines: CGFloat = 1.6
    static let crossfadeOut: Double = 0.11
    static let crossfadeIn: Double = 0.2

    // MARK: Scroll (pixel space)
    /// Spring on the scroll offset itself; smooths the knee where the head crosses onto a new line.
    static let scrollOmega: Double = 7.5
    /// Where the top of the line being read rests (in line heights), and how far it drifts up while it's read
    /// (fraction of the distance to the next line), by visible-line count.
    static func reading(visibleLines: Int) -> (rest: CGFloat, drift: CGFloat) {
        switch visibleLines {
        case ...1: return (0.25, 0.3)
        // Two lines: the line you're on sits at the top (eyes stay right under the lens) and the next one is
        // whole below it; the line just read is only a blurred sliver.
        case 2: return (0.3, 0.6)
        default: return (1.3, 1.0)
        }
    }

    // MARK: Look
    /// Width of the spoken/unspoken gradient (in ems of the font size, ≈ 1.5 words).
    static let sweepFadeEm: CGFloat = 3.0
    /// Fraction of each word interval the light spends moving to the next word (the rest it dwells). Short:
    /// with luminance alone, a long crossfade reads as two words lit at once.
    static let pillHop: CGFloat = 0.22
    /// Padding around a word's ink (its box, used by the frame probe).
    static let pillPadX: CGFloat = 5
    static let pillPadY: CGFloat = 3
}
