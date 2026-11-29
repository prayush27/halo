import AppKit
import CoreImage
import SwiftUI
import HaloCore

/// What the script surface renders. Value type so SwiftUI can diff it cheaply.
struct ScriptSurfaceConfig: Equatable {
    /// Source text (as written, including `[stage directions]` and blank lines).
    var body: String
    /// Spoken words, with UTF-16 ranges into `body`.
    var words: [ScriptWord]
    var style: PrompterFontStyle
    var fontSize: CGFloat
    var lineAdvance: CGFloat
    var visibleLines: Int
    var mirrored = false

    /// Everything except mirroring changes the text layout.
    func sameLayout(as o: ScriptSurfaceConfig) -> Bool {
        body == o.body && words == o.words && style == o.style && fontSize == o.fontSize && lineAdvance == o.lineAdvance
    }
}

/// Renders a script as wrapped paragraphs that glide continuously so the line being read stays on a fixed
/// reading line just under the camera.
///
/// How it stays smooth (see `PrompterTuning` for the knobs):
/// - **One clock.** A display link (≤120 Hz) steps a continuous reading head (`ReadingHead`: dead reckoning +
///   critically damped spring) and a scroll spring. Position updates only retarget; nothing restarts.
/// - **Layout once.** The script is laid out with TextKit when it (or the width/font) changes. Each line is
///   rasterized once per variant (ahead 62% / read 28% / read and blurred) into a cached bitmap, and the word
///   being said once, full white with its bloom. A frame only composites a handful of cached images at a
///   sub-pixel offset — no text layout, no attribute churn, no glyph re-rasterization (so text doesn't shimmer).
/// - **Luminance only.** No box, no underline, no colour (DESIGN-v3). The read/ahead boundary is a ~1.5-word
///   gradient that sweeps with the head, the current word crossfades to full white with a soft bloom as the
///   head reaches it, and lines leaving the top blur (0→4 pt) as they fade.
/// - **Everything is a function of the head**, including the scroll offset (a per-word piecewise-linear path).
final class PrompterTextView: NSView {
    typealias T = PrompterTuning

    var onJump: ((Int) -> Void)?
    /// Overall text opacity (paused / calibrating), applied in draw so it holds on screen and in snapshots.
    var textAlpha: CGFloat = 1 { didSet { if textAlpha != oldValue { needsDisplay = true } } }
    /// Live session: read voice activity / tracker hints from `LiveFollowSignal`.
    var live = false
    /// Voice-follow is active (live, not paused): dead reckoning may glide ahead between confirmations.
    var following = false { didSet { if following != oldValue { startLink() } } }
    /// Text is on screen. Turning it on brings the lines in 80 ms later, rising 5 pt as they fade in.
    var revealed = true {
        didSet {
            guard revealed != oldValue else { return }
            revealStart = revealed ? CACurrentMediaTime() + NotchMotion.contentLag : .infinity
            if !revealed { reveal = 0 }
            needsDisplay = true
            startLink()
        }
    }
    private var revealStart: CFTimeInterval = -.infinity
    private var reveal: CGFloat = 1

    private let storage = NSTextStorage()
    private let lm = NSLayoutManager()
    private let container = NSTextContainer()

    private var config: ScriptSurfaceConfig?
    private var ranges: [NSRange] = []
    private var position = 0

    // Geometry, rebuilt whenever layout changes.
    private struct Line {
        var rect: CGRect          // line fragment rect (content coords)
        var used: CGRect          // used rect
        var glyphs: NSRange
        var chars: NSRange
        var sweepStart: CGFloat   // sweep coordinate at used.minX
    }
    private var lines: [Line] = []
    private var layoutWidth: CGFloat = -1
    private var wordLine: [Int] = []
    private var wordPill: [CGRect] = []
    /// Sweep coordinate (cumulative ink-x across lines) at each word's start; `count + 1` entries.
    private var wordSweep: [CGFloat] = []
    /// Scroll knot (line-top position the reading line should show) at each word; `count + 1` entries.
    private var wordY: [CGFloat] = []

    // Motion.
    private var head = ReadingHead()
    private var scroll = Spring1D()
    private var contentAlpha: CGFloat = 1
    private enum Fade { case none, out(to: Int), fadingIn }
    private var fade = Fade.none
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    private var needsSnap = true
    private var drawn: (head: Double, scroll: Double, alpha: CGFloat, reveal: CGFloat) = (-1, -1, -1, -1)
    private var scrollAccum: CGFloat = 0

    // Raster cache: one bitmap per (line, variant), plus one per current word (white + bloom).
    private enum Variant: Int { case upcoming = 0, spoken = 1, blurred = 2 }
    private var cache: [Int: CGImage] = [:]
    private var nowCache: [Int: CGImage] = [:]
    private var cacheScale: CGFloat = 0
    /// Vertical room around each line for the bloom and the blur.
    private static let pad: CGFloat = 12
    private static let rampDown = makeRamp(descending: true)
    private static let rampUp = makeRamp(descending: false)
    private static let blurRadius: CGFloat = 4

    private let upcomingColor = NotchInk.wordAheadNS
    private let spokenColor = NotchInk.wordReadNS
    private let currentColor = NotchInk.wordNowNS
    private let directionColor = NotchInk.directionNS
    private let reduceMotion = NotchMotion.reduceMotion

    override init(frame: NSRect) {
        super.init(frame: frame)
        storage.addLayoutManager(lm)
        lm.addTextContainer(container)
        lm.usesFontLeading = false
        lm.allowsNonContiguousLayout = false
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        wantsLayer = true
        clipsToBounds = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Inputs

    func update(config new: ScriptSurfaceConfig, position newPos: Int) {
        if new != config {
            let old = config
            config = new
            if old == nil || !old!.sameLayout(as: new) {
                if old?.body != new.body { needsSnap = true }
                rebuild()
            } else if old?.visibleLines != new.visibleLines || old?.mirrored != new.mirrored {
                needsDisplay = true
            }
        }
        if needsSnap {
            position = newPos
            snap()
        } else if newPos != position {
            position = newPos
            retarget(to: newPos)
        }
        startLink()
    }

    private func retarget(to p: Int) {
        let now = CACurrentMediaTime()
        let sig = LiveFollowSignal.shared
        let lookahead = live ? sig.lookahead : p
        let sentenceEnd = live ? sig.sentenceEnd : ranges.count
        let resync = (live && sig.isResync) || abs(Double(p - head.confirmed)) > T.resyncWords
        if resync, let c = config {
            let dy = abs(scrollKnot(Double(p)) - scrollKnot(head.display))
            if dy > T.crossfadeLines * c.lineAdvance {
                fade = .out(to: p)          // fade out, snap at the bottom, fade in
                return
            }
        }
        if case .out = fade { fade = .out(to: p); return }
        head.confirm(p, resync: resync, lookahead: lookahead, sentenceEnd: sentenceEnd, now: now)
    }

    private func snap() {
        head.snap(to: position, count: ranges.count)
        scroll = Spring1D(value: Double(targetOffset()), velocity: 0)
        needsSnap = false
        needsDisplay = true
    }

    private func snapScroll() {
        scroll = Spring1D(value: Double(targetOffset()), velocity: 0)
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        // Ignore sub-pixel wobble from SwiftUI's layout passes: re-wrapping a long script costs tens of ms.
        let widthChanged = abs(newSize.width.rounded() - layoutWidth) >= 1
        super.setFrameSize(newSize)
        if widthChanged, config != nil {
            // New wrap: the head (word space) is unaffected; only the pixel scroll jumps to the new layout.
            rebuild()
            if needsSnap { snap() } else { snapScroll() }
            startLink()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        cache.removeAll(); nowCache.removeAll()
        needsDisplay = true
    }

    // MARK: Layout (once per script / width / font)

    private func rebuild() { FrameProbe.shared.measure("surface.rebuild") { rebuildLayout() } }

    private func rebuildLayout() {
        guard let c = config else { return }
        // Not sized yet: lay out once the real width arrives (setFrameSize triggers it).
        guard bounds.width >= 1 else { lines = []; return }
        layoutWidth = bounds.width.rounded()
        var body = c.body
        var wordRanges = c.words.map(\.range)
        // The words must index into the body; if not (e.g. a different tokenizer), rebuild text from the words.
        if let last = wordRanges.last, NSMaxRange(last) > (body as NSString).length {
            var text = "", rs: [NSRange] = []
            for w in c.words {
                if !text.isEmpty { text += " " }
                rs.append(NSRange(location: (text as NSString).length, length: (w.display as NSString).length))
                text += w.display
            }
            body = text; wordRanges = rs
        }
        ranges = wordRanges

        let font = c.style.nsFont(size: c.fontSize)
        let para = NSMutableParagraphStyle()
        para.minimumLineHeight = c.lineAdvance
        para.maximumLineHeight = c.lineAdvance
        para.lineBreakMode = .byWordWrapping
        para.hyphenationFactor = 0
        let attr = NSMutableAttributedString(string: body, attributes: [
            .font: font, .foregroundColor: upcomingColor, .paragraphStyle: para,
            .kern: c.style.tracking(size: c.fontSize),
        ])
        // Paragraph gaps and stage directions.
        let ns = body as NSString
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines, .substringNotRequired]) { _, range, enclosing, _ in
            let line = ns.substring(with: range).trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                let gap = NSMutableParagraphStyle()
                gap.minimumLineHeight = c.lineAdvance * 0.42; gap.maximumLineHeight = c.lineAdvance * 0.42
                attr.addAttributes([.paragraphStyle: gap, .font: NSFont.systemFont(ofSize: 4)], range: enclosing)
            } else if line.hasPrefix("["), line.hasSuffix("]") {
                let dsize = max(11, c.fontSize * 0.66)
                let d = NSMutableParagraphStyle()
                d.minimumLineHeight = c.lineAdvance * 0.78; d.maximumLineHeight = c.lineAdvance * 0.78
                d.lineBreakMode = .byWordWrapping
                let dfont = c.style.nsFont(size: dsize)
                attr.addAttributes([.paragraphStyle: d, .font: dfont, .foregroundColor: self.directionColor, .kern: 0.1],
                                   range: enclosing)
            }
        }
        storage.setAttributedString(attr)
        container.size = NSSize(width: max(1, bounds.width), height: .greatestFiniteMagnitude)
        lm.ensureLayout(for: container)
        buildGeometry(font: font)
        cache.removeAll(); nowCache.removeAll()
        if head.count != ranges.count { needsSnap = true }
        needsDisplay = true
    }

    private func buildGeometry(font: NSFont) {
        guard let c = config else { return }
        lines.removeAll(keepingCapacity: true)
        var sweep: CGFloat = 0
        if lm.numberOfGlyphs > 0 {
            lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: lm.numberOfGlyphs)) { rect, used, _, glyphs, _ in
                let chars = self.lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
                self.lines.append(Line(rect: rect, used: used, glyphs: glyphs, chars: chars, sweepStart: sweep))
                sweep += used.width
            }
        }
        let n = ranges.count
        wordLine = []; wordPill = []; wordSweep = []; wordY = []
        wordLine.reserveCapacity(n); wordPill.reserveCapacity(n); wordSweep.reserveCapacity(n + 1)
        let tracking = c.style.tracking(size: c.fontSize)
        var li = 0
        for r in ranges {
            let g = lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
            while li + 1 < lines.count, lines[li + 1].glyphs.location <= g.location { li += 1 }
            let line = lines.isEmpty ? Line(rect: .zero, used: .zero, glyphs: g, chars: r, sweepStart: 0) : lines[li]
            let ink = lm.boundingRect(forGlyphRange: g, in: container)
            let baseline = line.rect.minY + lm.location(forGlyphAt: g.location).y
            wordLine.append(li)
            wordPill.append(CGRect(x: ink.minX - T.pillPadX, y: baseline - font.ascender - T.pillPadY,
                                   width: ink.width + 2 * T.pillPadX - tracking,
                                   height: font.ascender - font.descender + 2 * T.pillPadY))
            wordSweep.append(line.sweepStart + ink.minX - line.used.minX)
        }
        wordSweep.append(sweep)

        // Scroll knots: each line's words spread the drift toward the next line that has words evenly.
        let (_, drift) = T.reading(visibleLines: c.visibleLines)
        var i = 0
        while i < n {
            let l = wordLine[i]
            var j = i
            while j < n, wordLine[j] == l { j += 1 }
            let top = lines.isEmpty ? 0 : lines[l].rect.minY
            let nextTop = j < n ? lines[wordLine[j]].rect.minY : (lines.isEmpty ? c.lineAdvance : lines[l].rect.maxY)
            let count = CGFloat(j - i)
            for k in i..<j { wordY.append(top + drift * (nextTop - top) * CGFloat(k - i) / count) }
            if j == n { wordY.append(top + drift * (nextTop - top)) }
            i = j
        }
        if n == 0 { wordY = [lines.first?.rect.minY ?? 0] }
    }

    // MARK: Head → geometry

    private var readingY: CGFloat {
        guard let c = config else { return 0 }
        return c.lineAdvance * T.reading(visibleLines: c.visibleLines).rest
    }

    private func scrollKnot(_ h: Double) -> CGFloat {
        guard !wordY.isEmpty else { return 0 }
        let x = max(0, min(Double(wordY.count - 1), h))
        let i = min(Int(x), wordY.count - 1)
        let f = CGFloat(x - Double(i))
        return i + 1 < wordY.count ? wordY[i] + (wordY[i + 1] - wordY[i]) * f : wordY[i]
    }

    private func targetOffset() -> CGFloat { scrollKnot(head.display) - readingY }

    private func sweepX(_ h: Double) -> CGFloat {
        guard !wordSweep.isEmpty else { return 0 }
        let x = max(0, min(Double(wordSweep.count - 1), h))
        let i = min(Int(x), wordSweep.count - 1)
        let f = CGFloat(x - Double(i))
        return i + 1 < wordSweep.count ? wordSweep[i] + (wordSweep[i + 1] - wordSweep[i]) * f : wordSweep[i]
    }

    /// Where the eye is: the current word's box (frame probe only).
    private func wordBox(_ h: Double) -> CGRect? {
        guard !wordPill.isEmpty, h < Double(wordPill.count) else { return nil }
        return wordPill[max(0, Int(h))]
    }

    /// The light dwells on the word being said and moves to the next one over the last part of the interval
    /// (smootherstep), so it reads as a word lighting up rather than a sliding lens.
    static func hop(_ f: CGFloat) -> CGFloat {
        let t = max(0, min(1, (f - (1 - T.pillHop)) / T.pillHop))
        return t * t * t * (t * (t * 6 - 15) + 10)
    }

    /// Whole words that are lit, with weights (crossfade from the current word to the next during the hop).
    private func litWords(_ h: Double) -> [(word: Int, alpha: CGFloat)] {
        let n = wordPill.count
        guard n > 0, h < Double(n) else { return [] }
        let i = max(0, Int(h)), g = Self.hop(CGFloat(h - Double(i)))
        return i + 1 < n ? [(i, 1 - g), (i + 1, g)] : [(i, 1 - g)]
    }

    // MARK: Clock

    private func startLink() {
        guard window != nil else { return }
        if link == nil {
            let l = displayLink(target: self, selector: #selector(frame(_:)))
            l.preferredFrameRateRange = T.frameRate
            l.add(to: .main, forMode: .common)
            link = l
            lastFrame = CACurrentMediaTime()
        }
        link?.isPaused = false
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { link?.invalidate(); link = nil } else { if config != nil { snapScroll() }; startLink() }
    }

    @objc private func frame(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        let dt = min(0.05, max(0.0005, now - lastFrame))
        lastFrame = now
        let voiced = live && following && LiveFollowSignal.shared.voiced
        head.step(dt: dt, now: now, voiced: voiced, following: following)

        switch fade {
        case .none: break
        case .out(let p):
            contentAlpha -= CGFloat(dt / T.crossfadeOut)
            if contentAlpha <= 0 {
                contentAlpha = 0
                let sig = LiveFollowSignal.shared
                head.snap(to: p, count: ranges.count)
                head.confirm(p, resync: false, lookahead: live ? sig.lookahead : p,
                             sentenceEnd: live ? sig.sentenceEnd : ranges.count, now: now)
                scroll = Spring1D(value: Double(targetOffset()), velocity: 0)
                fade = .fadingIn
            }
        case .fadingIn:
            contentAlpha = min(1, contentAlpha + CGFloat(dt / T.crossfadeIn))
            if contentAlpha >= 1 { fade = .none }
        }
        if reveal < 1, now >= revealStart {
            reveal = min(1, CGFloat((now - revealStart) / 0.34))
        }
        let target = Double(targetOffset())
        scroll.step(toward: target, omega: T.scrollOmega, dt: dt)
        if scroll.settled(at: target, tolerance: 0.02) { scroll = Spring1D(value: target, velocity: 0) }

        if abs(drawn.head - head.display) > 1e-5 || abs(drawn.scroll - scroll.value) > 1e-4 || drawn.alpha != contentAlpha
            || drawn.reveal != reveal {
            needsDisplay = true
        }
        let idle = head.isSettled && scroll.value == target && (reveal >= 1 || !revealed)
            && { if case .none = fade { return true }; return false }()
        if live, FrameProbe.dumpDir != nil { FrameProbe.shared.dumpFrame(self) }
        // While following, keep ticking (cheap when nothing moves) so a glide can start the instant voice returns.
        if idle && !following { l.isPaused = true }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let t0 = CACurrentMediaTime()
        guard let c = config, !lines.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let scale = window?.backingScaleFactor ?? 2
        if scale != cacheScale { cache.removeAll(); nowCache.removeAll(); cacheScale = scale }
        let off = CGFloat(scroll.value)
        let h = head.display
        drawn = (h, scroll.value, contentAlpha, reveal)
        // Arrival: ease out, rising into place.
        let r = 1 - pow(1 - reveal, 3)
        guard r > 0.001 else { return }
        let rise = reduceMotion ? 0 : NotchMotion.rise * (1 - r)

        ctx.saveGState()
        ctx.clip(to: bounds)
        ctx.setAlpha(textAlpha * contentAlpha * r)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.saveGState()
        if c.mirrored { ctx.translateBy(x: bounds.width, y: 0); ctx.scaleBy(x: -1, y: 1) }
        ctx.translateBy(x: 0, y: rise - off)

        // Lines: read left of the sweep, ahead right of it, a soft gradient in between.
        let top = off - Self.pad, bottom = off + bounds.height + Self.pad
        let first = firstLine(atOrBelow: top)
        let sweep = sweepX(h)
        let fadeW = max(8, c.fontSize * T.sweepFadeEm)
        // Lines leaving the top blur as they go: none at about one line down, the full 4 pt at the edge.
        let blurFrom = c.lineAdvance * 0.95
        var li = first
        while li < lines.count, lines[li].rect.minY < bottom {
            let line = lines[li]
            let e = sweep - line.sweepStart + line.used.minX
            let rect = imageRect(line)
            if e - fadeW >= line.used.maxX {
                let mid = line.rect.midY - off
                let w = reduceMotion ? 0 : Self.smooth(1 - mid / blurFrom)
                if w > 0.02, let blurred = image(li, .blurred) {
                    ctx.saveGState(); ctx.setAlpha(1 - w); drawImage(ctx, image(li, .spoken), in: rect); ctx.restoreGState()
                    ctx.saveGState(); ctx.setAlpha(w); drawImage(ctx, blurred, in: rect.insetBy(dx: -Self.blurPad, dy: -Self.blurPad))
                    ctx.restoreGState()
                } else {
                    drawImage(ctx, image(li, .spoken), in: rect)
                }
            } else if e <= line.used.minX {
                drawImage(ctx, image(li, .upcoming), in: rect)
            } else {
                let spoken = image(li, .spoken), upcoming = image(li, .upcoming)
                let band = CGRect(x: e - fadeW, y: rect.minY, width: fadeW, height: rect.height)
                ctx.saveGState(); ctx.clip(to: CGRect(x: rect.minX - 1, y: rect.minY, width: band.minX - rect.minX + 1, height: rect.height))
                drawImage(ctx, spoken, in: rect); ctx.restoreGState()
                ctx.saveGState(); ctx.clip(to: CGRect(x: band.maxX, y: rect.minY, width: max(0, rect.maxX - band.maxX) + 1, height: rect.height))
                drawImage(ctx, upcoming, in: rect); ctx.restoreGState()
                if let down = Self.rampDown, let up = Self.rampUp {
                    ctx.saveGState(); ctx.clip(to: band, mask: down); drawImage(ctx, spoken, in: rect); ctx.restoreGState()
                    ctx.saveGState(); ctx.clip(to: band, mask: up); drawImage(ctx, upcoming, in: rect); ctx.restoreGState()
                }
            }
            li += 1
        }

        // The word being said: full white with a soft bloom, crossfading to the next during the hop.
        for g in litWords(h) where g.alpha > 0.01 {
            ctx.saveGState()
            ctx.setAlpha(g.alpha)
            drawImage(ctx, nowImage(g.word), in: imageRect(lines[wordLine[g.word]]))
            ctx.restoreGState()
        }
        ctx.restoreGState()

        // Edge fades: read lines dissolve upward toward the notch; the last line softens at the bottom.
        // Drawn as "erase" gradients so they look identical on screen and in snapshots.
        ctx.setBlendMode(.destinationOut)
        let topFade = c.visibleLines >= 3 ? c.lineAdvance * 0.75 : c.lineAdvance * 0.25
        let bottomFade = c.lineAdvance * (c.visibleLines >= 3 ? 0.7 : 0.4)
        let cs = CGColorSpaceCreateDeviceGray()
        if let g = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0.6),
                                                         CGColor(gray: 0, alpha: 0)] as CFArray, locations: [0, 0.4, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: topFade), options: [])
        }
        if let g = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 0.55),
                                                         CGColor(gray: 0, alpha: 1)] as CFArray, locations: [0, 0.6, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: bounds.height - bottomFade), end: CGPoint(x: 0, y: bounds.height),
                                   options: [.drawsAfterEndLocation])
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
        evictCache(keeping: first, through: li)

        if FrameProbe.enabled {
            let box = wordBox(h)
            FrameProbe.shared.sample(scrollY: off, headX: box?.midX ?? .nan, headY: box.map { $0.midY - off } ?? .nan,
                                     head: h, work: CACurrentMediaTime() - t0)
        }
    }

    private static func smooth(_ x: CGFloat) -> CGFloat {
        let t = max(0, min(1, x))
        return t * t * (3 - 2 * t)
    }

    /// Extra margin around a blurred line image so the blur isn't clipped.
    private static let blurPad: CGFloat = 8

    private func firstLine(atOrBelow y: CGFloat) -> Int {
        var lo = 0, hi = lines.count
        while lo < hi { let m = (lo + hi) / 2; if lines[m].rect.maxY < y { lo = m + 1 } else { hi = m } }
        return lo
    }

    private func imageRect(_ line: Line) -> CGRect {
        CGRect(x: 0, y: line.rect.minY - Self.pad, width: max(1, bounds.width), height: line.rect.height + 2 * Self.pad)
    }

    /// Images are stored top-row-first; this view is flipped, so draw them through a local flip.
    private func drawImage(_ ctx: CGContext, _ img: CGImage?, in r: CGRect) {
        guard let img else { return }
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
    }

    private func image(_ li: Int, _ v: Variant) -> CGImage? {
        let key = li * 3 + v.rawValue
        if let img = cache[key] { return img }
        if v == .blurred {
            guard let sharp = image(li, .spoken) else { return nil }
            let img = Self.blurred(sharp, radius: Self.blurRadius * (cacheScale > 0 ? cacheScale : 2),
                                   pad: Self.blurPad * (cacheScale > 0 ? cacheScale : 2))
            cache[key] = img
            return img
        }
        let line = lines[li]
        let r = imageRect(line)
        let scale = cacheScale > 0 ? cacheScale : 2
        let w = Int((r.width * scale).rounded(.up)), h = Int((r.height * scale).rounded(.up))
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: r.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.setShouldSmoothFonts(false)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsFontSubpixelPositioning(true)
        switch v {
        case .upcoming, .blurred: break
        case .spoken: lm.addTemporaryAttribute(.foregroundColor, value: spokenColor, forCharacterRange: line.chars)
        }
        let prev = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        lm.drawGlyphs(forGlyphRange: line.glyphs, at: CGPoint(x: 0, y: -r.minY))
        NSGraphicsContext.current = prev
        if v != .upcoming { lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: line.chars) }
        let img = ctx.makeImage()
        cache[key] = img
        return img
    }

    /// Word `w` alone, full white with its bloom, in its line's image rect.
    private func nowImage(_ w: Int) -> CGImage? {
        if let img = nowCache[w] { return img }
        let line = lines[wordLine[w]]
        let r = imageRect(line)
        let scale = cacheScale > 0 ? cacheScale : 2
        let pw = Int((r.width * scale).rounded(.up)), ph = Int((r.height * scale).rounded(.up))
        guard pw > 0, ph > 0, let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: r.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.setShouldSmoothFonts(false)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsFontSubpixelPositioning(true)
        // Shadow blur is in device space, so scale it with the backing.
        ctx.setShadow(offset: .zero, blur: NotchInk.bloomRadius * scale,
                      color: NSColor(white: 1, alpha: NotchInk.bloomAlpha).cgColor)
        let chars = ranges[w]
        lm.addTemporaryAttribute(.foregroundColor, value: currentColor, forCharacterRange: chars)
        let prev = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        lm.drawGlyphs(forGlyphRange: lm.glyphRange(forCharacterRange: chars, actualCharacterRange: nil),
                      at: CGPoint(x: 0, y: -r.minY))
        NSGraphicsContext.current = prev
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: chars)
        let img = ctx.makeImage()
        nowCache[w] = img
        return img
    }

    /// A Gaussian-blurred copy of `img`, grown by `pad` pixels on every side (pixel units).
    private static func blurred(_ img: CGImage, radius: CGFloat, pad: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: img)
        let out = input.applyingGaussianBlur(sigma: Double(radius) / 2)
            .cropped(to: input.extent.insetBy(dx: -pad, dy: -pad))
        return blurContext.createCGImage(out, from: out.extent)
    }
    private static let blurContext = CIContext(options: [.cacheIntermediates: false])

    private func evictCache(keeping first: Int, through last: Int) {
        if nowCache.count > 24, let anyWord = litWords(head.display).first?.word {
            nowCache = nowCache.filter { abs($0.key - anyWord) < 12 }
        }
        guard cache.count > 60 else { return }
        let lo = (first - 4) * 3, hi = (last + 8) * 3
        cache = cache.filter { $0.key >= lo && $0.key < hi }
    }

    private static func makeRamp(descending: Bool) -> CGImage? {
        let n = 256
        var px = [UInt8](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / Double(n - 1)
            let s = t * t * (3 - 2 * t)                      // smoothstep
            px[i] = UInt8(((descending ? 1 - s : s) * 255).rounded())
        }
        guard let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: n, height: 1, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: Manual navigation (works with the mic muted)

    override func scrollWheel(with e: NSEvent) {
        guard let c = config, !ranges.isEmpty else { return }
        scrollAccum += e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 12)
        let step = c.lineAdvance * 0.9
        while scrollAccum <= -step { moveLines(1); scrollAccum += step }
        while scrollAccum >= step { moveLines(-1); scrollAccum -= step }
        if e.phase == .ended || e.momentumPhase == .ended { scrollAccum = 0 }
    }

    override func mouseDown(with e: NSEvent) {
        guard !ranges.isEmpty else { return }
        var p = convert(e.locationInWindow, from: nil)
        if config?.mirrored == true { p.x = bounds.width - p.x }
        p.y += CGFloat(scroll.value)
        let ch = lm.characterIndex(for: p, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        if let w = ranges.lastIndex(where: { $0.location <= ch }) { onJump?(w) }
    }

    private func firstWord(atOrAfter ch: Int) -> Int {
        var lo = 0, hi = ranges.count
        while lo < hi { let m = (lo + hi) / 2; if ranges[m].location < ch { lo = m + 1 } else { hi = m } }
        return lo
    }

    private func lineRange(ofWord i: Int) -> NSRange {
        let g = lm.glyphRange(forCharacterRange: ranges[i], actualCharacterRange: nil)
        var lr = NSRange()
        lm.lineFragmentRect(forGlyphAt: g.location, effectiveRange: &lr)
        return lm.characterRange(forGlyphRange: lr, actualGlyphRange: nil)
    }

    private func moveLines(_ delta: Int) {
        let cur = min(position, ranges.count - 1)
        let line = lineRange(ofWord: cur)
        if delta > 0 {
            let next = firstWord(atOrAfter: NSMaxRange(line))
            onJump?(min(next, ranges.count))
        } else {
            let firstInLine = firstWord(atOrAfter: line.location)
            if position > firstInLine + 1 { onJump?(firstInLine); return }
            guard firstInLine > 0 else { onJump?(0); return }
            let prevLine = lineRange(ofWord: firstInLine - 1)
            onJump?(firstWord(atOrAfter: prevLine.location))
        }
    }
}

/// SwiftUI wrapper.
struct ScriptSurface: NSViewRepresentable {
    var config: ScriptSurfaceConfig
    var position: Int
    var onJump: ((Int) -> Void)?
    var textAlpha: CGFloat = 1
    /// Live session (reads voice activity / tracker hints from `LiveFollowSignal`).
    var live = false
    /// Voice-follow active and not paused.
    var following = false
    /// Text on screen (off during the go-live count-in).
    var revealed = true

    func makeNSView(context: Context) -> PrompterTextView { PrompterTextView(frame: .zero) }
    func updateNSView(_ v: PrompterTextView, context: Context) {
        v.onJump = onJump
        v.revealed = revealed
        v.textAlpha = textAlpha
        v.live = live
        v.following = following
        FrameProbe.shared.measure("surface.update") { v.update(config: config, position: position) }
    }
}
