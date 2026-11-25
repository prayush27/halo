import AppKit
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
}

/// Renders a script as wrapped paragraphs and glides continuously so the current word's line stays on a fixed
/// reading line just under the camera. Spoken words fade back, the current word sits on a soft sliding
/// highlight, upcoming text stays crisp. Stage directions render small, italic and dim.
///
/// Scroll model: the current line's top travels from the reading line up by one line as the speaker moves
/// across it (proportional to the word's x position), so the text flows like a real prompter instead of
/// jumping a line at a time. Everything is smoothed with a critically damped follower at display refresh.
final class PrompterTextView: NSView {
    var onJump: ((Int) -> Void)?
    /// Overall text opacity (paused / calibrating), applied in draw so it holds on screen and in snapshots.
    var textAlpha: CGFloat = 1 { didSet { if textAlpha != oldValue { needsDisplay = true } } }

    private let storage = NSTextStorage()
    private let lm = NSLayoutManager()
    private let container = NSTextContainer()

    private var config: ScriptSurfaceConfig?
    private var ranges: [NSRange] = []
    private var position = 0

    private var offset: CGFloat = 0
    private var targetOffset: CGFloat = 0
    private var highlight: CGRect = .zero
    private var highlightTarget: CGRect = .zero
    private var highlightAlpha: CGFloat = 0
    private var highlightAlphaTarget: CGFloat = 0
    private var spokenAt: [Int: CFTimeInterval] = [:]
    private var scrollAccum: CGFloat = 0
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    private var needsSnap = true

    private let upcomingColor = NSColor(white: 1, alpha: 0.96)
    private let spokenColor = NSColor(white: 1, alpha: 0.30)
    private let currentColor = NSColor(srgbRed: 1.0, green: 0.84, blue: 0.52, alpha: 1)
    private let directionColor = NSColor(white: 1, alpha: 0.42)
    private static let fadeDuration: CFTimeInterval = 0.5

    override init(frame: NSRect) {
        super.init(frame: frame)
        storage.addLayoutManager(lm)
        lm.addTextContainer(container)
        lm.usesFontLeading = false
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        wantsLayer = true
        clipsToBounds = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Inputs

    func update(config new: ScriptSurfaceConfig, position newPos: Int) {
        if new != config {
            let firstLoad = config == nil || config?.body != new.body
            config = new
            rebuild()
            if firstLoad { needsSnap = true; spokenAt = [:] }
        }
        if newPos != position {
            let old = position
            position = newPos
            let now = CACurrentMediaTime()
            if newPos > old, newPos - old <= 6 {
                for i in old..<newPos { spokenAt[i] = now }
            } else {
                spokenAt = [:]
            }
            if abs(newPos - old) > 12 { needsSnap = true }
        }
        recolor()
        retarget()
        startLink()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize.width != frame.width
        super.setFrameSize(newSize)
        if changed { container.size = NSSize(width: newSize.width, height: .greatestFiniteMagnitude); needsSnap = true; retarget(); startLink() }
    }

    // MARK: Text

    /// Where the top of the current line rests (just under the camera), and how far it drifts upward as the
    /// speaker crosses it. Half-line drift + smoothed catch-up keeps motion continuous without ever pushing the
    /// line being read into the top fade.
    private var readingY: CGFloat {
        guard let c = config else { return 0 }
        switch c.visibleLines {
        case ...1: return c.lineAdvance * 0.2
        case 2: return c.lineAdvance * 0.55
        default: return c.lineAdvance * 1.05
        }
    }
    private var drift: CGFloat {
        switch config?.visibleLines ?? 3 { case ...1: 0.15; case 2: 0.35; default: 0.5 }
    }
    private var topFade: CGFloat {
        guard let c = config else { return 0 }
        return c.visibleLines >= 3 ? c.lineAdvance * 0.6 : c.lineAdvance * 0.18
    }

    private func rebuild() {
        guard let c = config else { return }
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
                let dfont = c.style.nsItalicFont(size: dsize)
                attr.addAttributes([.paragraphStyle: d, .font: dfont, .foregroundColor: self.directionColor,
                                    .kern: 0.2,
                                    // SF Rounded has no italic face: slant it synthetically when needed.
                                    .obliqueness: dfont.fontDescriptor.symbolicTraits.contains(.italic) ? 0 : 0.16],
                                   range: enclosing)
            }
        }
        storage.setAttributedString(attr)
        container.size = NSSize(width: max(1, bounds.width), height: .greatestFiniteMagnitude)
        lm.ensureLayout(for: container)
    }

    private func recolor() {
        guard !ranges.isEmpty else { return }
        let full = NSRange(location: 0, length: storage.length)
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
        let pos = min(position, ranges.count)
        let spokenEnd = pos < ranges.count ? ranges[pos].location : storage.length
        if spokenEnd > 0 {
            lm.addTemporaryAttribute(.foregroundColor, value: spokenColor, forCharacterRange: NSRange(location: 0, length: spokenEnd))
        }
        applyFades(now: CACurrentMediaTime())
        if pos < ranges.count {
            lm.addTemporaryAttribute(.foregroundColor, value: currentColor, forCharacterRange: ranges[pos])
        }
        needsDisplay = true
    }

    /// Words just spoken fade from bright to dim instead of snapping.
    @discardableResult
    private func applyFades(now: CFTimeInterval) -> Bool {
        var active = false
        for (i, t) in spokenAt {
            guard i < ranges.count, i < position else { spokenAt[i] = nil; continue }
            let p = min(1, (now - t) / Self.fadeDuration)
            if p >= 1 { spokenAt[i] = nil; lm.addTemporaryAttribute(.foregroundColor, value: spokenColor, forCharacterRange: ranges[i]); continue }
            let e = 1 - pow(1 - p, 3)
            let a = 0.96 + (0.30 - 0.96) * e
            lm.addTemporaryAttribute(.foregroundColor, value: NSColor(white: 1, alpha: a), forCharacterRange: ranges[i])
            active = true
        }
        return active
    }

    private func retarget() {
        guard let c = config, !ranges.isEmpty, lm.numberOfGlyphs > 0 else { return }
        let finished = position >= ranges.count
        let idx = min(position, ranges.count - 1)
        let glyphs = lm.glyphRange(forCharacterRange: ranges[idx], actualCharacterRange: nil)
        var lineRange = NSRange()
        let lineRect = lm.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: &lineRange)
        let used = lm.lineFragmentUsedRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        let wordRect = lm.boundingRect(forGlyphRange: glyphs, in: container)
        var nextTop = lineRect.maxY
        if NSMaxRange(lineRange) < lm.numberOfGlyphs {
            nextTop = lm.lineFragmentRect(forGlyphAt: NSMaxRange(lineRange), effectiveRange: nil).minY
        }
        let frac = finished ? 1 : max(0, min(1, (wordRect.minX - used.minX) / max(1, used.width)))
        targetOffset = lineRect.minY + frac * drift * (nextTop - lineRect.minY) - readingY

        // Highlight hugs the word's ink, vertically centred on the line.
        let font = c.style.nsFont(size: c.fontSize)
        let baselineY = lineRect.minY + lm.location(forGlyphAt: glyphs.location).y
        let h = (font.ascender - font.descender) + 6
        highlightTarget = CGRect(x: wordRect.minX - 5, y: baselineY - font.ascender - 3,
                                 width: wordRect.width + 10 - c.style.tracking(size: c.fontSize), height: h)
        highlightAlphaTarget = finished ? 0 : 1
        if needsSnap {
            offset = targetOffset; highlight = highlightTarget; highlightAlpha = highlightAlphaTarget
            needsSnap = false
        } else if highlight == .zero {
            highlight = highlightTarget
        }
        needsDisplay = true
    }

    // MARK: Animation

    private func startLink() {
        guard link == nil, window != nil else { return }
        let l = displayLink(target: self, selector: #selector(frame(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        lastFrame = CACurrentMediaTime()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { link?.invalidate(); link = nil } else { needsSnap = true; retarget(); startLink() }
    }

    @objc private func frame(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        let dt = min(0.05, max(0.001, now - lastFrame))
        lastFrame = now
        let s = 1 - exp(-6.5 * dt)      // scroll glide
        let hs = 1 - exp(-16 * dt)      // highlight slide
        offset += (targetOffset - offset) * s
        highlight = CGRect(x: highlight.minX + (highlightTarget.minX - highlight.minX) * hs,
                           y: highlight.minY + (highlightTarget.minY - highlight.minY) * hs,
                           width: highlight.width + (highlightTarget.width - highlight.width) * hs,
                           height: highlight.height + (highlightTarget.height - highlight.height) * hs)
        highlightAlpha += (highlightAlphaTarget - highlightAlpha) * hs
        let fading = applyFades(now: now)
        needsDisplay = true
        let settled = abs(targetOffset - offset) < 0.2 && abs(highlightTarget.minX - highlight.minX) < 0.2
            && abs(highlightTarget.minY - highlight.minY) < 0.2 && abs(highlightAlphaTarget - highlightAlpha) < 0.01
        if settled && !fading {
            offset = targetOffset; highlight = highlightTarget
            link?.invalidate(); link = nil
        }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let c = config, lm.numberOfGlyphs > 0, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.clip(to: bounds)
        ctx.setAlpha(textAlpha)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        if c.mirrored { ctx.translateBy(x: bounds.width, y: 0); ctx.scaleBy(x: -1, y: 1) }
        if highlightAlpha > 0.01, highlight.width > 0 {
            let r = highlight.offsetBy(dx: 0, dy: -offset)
            let path = NSBezierPath(roundedRect: r, xRadius: min(9, r.height * 0.3), yRadius: min(9, r.height * 0.3))
            NSColor(white: 1, alpha: 0.11 * highlightAlpha).setFill()
            path.fill()
            // A short warm underline anchors the eye on the word to say next.
            let bar = NSRect(x: r.minX + 5, y: r.maxY - 2.5, width: max(4, r.width - 10), height: 2)
            HaloPalette.accentNS.withAlphaComponent(0.9 * highlightAlpha).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).fill()
        }
        let visible = bounds.offsetBy(dx: 0, dy: offset)
        let glyphs = lm.glyphRange(forBoundingRect: visible, in: container)
        lm.drawGlyphs(forGlyphRange: glyphs, at: CGPoint(x: 0, y: -offset))
        if c.mirrored { ctx.scaleBy(x: -1, y: 1); ctx.translateBy(x: -bounds.width, y: 0) }

        // Edge fades: spoken lines dissolve upward toward the notch; the last line softens at the bottom.
        // Drawn as "erase" gradients so they look identical on screen and in snapshots.
        ctx.setBlendMode(.destinationOut)
        let top = topFade, bottom = c.lineAdvance * (c.visibleLines >= 3 ? 0.7 : 0.4)
        let cs = CGColorSpaceCreateDeviceGray()
        if let g = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0.6),
                                                         CGColor(gray: 0, alpha: 0)] as CFArray, locations: [0, 0.4, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: top), options: [])
        }
        if let g = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 0.55),
                                                         CGColor(gray: 0, alpha: 1)] as CFArray, locations: [0, 0.6, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: bounds.height - bottom), end: CGPoint(x: 0, y: bounds.height),
                                   options: [.drawsAfterEndLocation])
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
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
        p.y += offset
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

    func makeNSView(context: Context) -> PrompterTextView { PrompterTextView(frame: .zero) }
    func updateNSView(_ v: PrompterTextView, context: Context) {
        v.onJump = onJump
        v.textAlpha = textAlpha
        v.update(config: config, position: position)
    }
}
