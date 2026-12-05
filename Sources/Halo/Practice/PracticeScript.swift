import AppKit
import SwiftUI
import HaloCore

/// The script beside the movie, lit the way the prompter lights it: words already said at 28% white, words
/// ahead at 62%, the word being said full white with a soft bloom. Luminance only; no box, no underline.
/// Click any word you said to play from there. While playing, the column keeps the current line in view.
struct PracticeScript: NSViewRepresentable {
    @ObservedObject var player: PracticePlayer

    func makeNSView(context: Context) -> PracticeScriptView {
        let v = PracticeScriptView()
        v.onSelect = { [weak player] i in player?.seek(toWord: i) }
        v.load(text: player.take.text, words: player.timeline.words, reached: player.timeline.reached)
        v.setCurrent(player.currentWord, follow: true, animated: false)
        return v
    }

    func updateNSView(_ v: PracticeScriptView, context: Context) {
        v.onSelect = { [weak player] i in player?.seek(toWord: i) }
        v.setCurrent(player.currentWord, follow: true, animated: !HaloMotion.reduceMotion)
    }
}

final class PracticeScriptView: NSScrollView {
    var onSelect: ((Int) -> Void)?

    private let textView = WordTextView()
    private var words: [ScriptWord] = []
    private var reached = 0
    private var current: Int?
    private var hovered: Int?
    private var length = 0
    private var directions: [NSRange] = []
    private var followedLine: CGFloat = -1
    private var laidOutSize: NSSize = .zero

    static let size: CGFloat = 15
    static let read = NSColor.white.withAlphaComponent(0.28)
    static let ahead = NSColor.white.withAlphaComponent(0.62)
    static let now = NSColor.white
    static let hover = NSColor.white.withAlphaComponent(0.9)
    static let direction = NSColor.white.withAlphaComponent(0.22)

    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false
        hasVerticalScroller = true
        scrollerStyle = .overlay
        autohidesScrollers = true
        verticalScrollElasticity = .allowed
        // Room under the last line, so it can rise clear of the column's bottom fade.
        automaticallyAdjustsContentInsets = false
        contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 96, right: 0)
        textView.isEditable = false
        textView.isSelectable = false
        textView.drawsBackground = false
        textView.isRichText = true
        textView.textContainerInset = NSSize(width: 0, height: 4)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.owner = self
        documentView = textView
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The first real size (and any resize) re-places the current line.
    override func tile() {
        super.tile()
        guard bounds.size != laidOutSize, bounds.height > 0 else { return }
        laidOutSize = bounds.size
        if let c = current { followedLine = -1; scroll(toWord: c, animated: false) }
    }

    func load(text: String, words: [ScriptWord], reached: Int) {
        self.words = words
        self.reached = reached
        length = (text as NSString).length
        let para = NSMutableParagraphStyle()
        para.minimumLineHeight = Self.size * 1.5
        para.maximumLineHeight = Self.size * 1.5
        para.paragraphSpacing = 0
        let attr = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: Self.size), .foregroundColor: Self.ahead, .paragraphStyle: para,
            .baselineOffset: 0,
        ])
        // Blank lines between paragraphs are a short gap, not a whole empty line.
        let gap = NSMutableParagraphStyle()
        gap.minimumLineHeight = 9
        gap.maximumLineHeight = 9
        let ns = text as NSString
        var i = 0
        while i < length {
            let r = ns.paragraphRange(for: NSRange(location: i, length: 0))
            if ns.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                attr.addAttribute(.paragraphStyle, value: gap, range: r)
            }
            i = NSMaxRange(r)
        }
        if let re = try? NSRegularExpression(pattern: "\\[[^\\]]*\\]") {
            directions = re.matches(in: text, range: NSRange(location: 0, length: length)).map(\.range)
        }
        textView.textStorage?.setAttributedString(attr)
        current = nil
        paint()
    }

    /// Lights word `i` (nil: nothing said yet) and, if `follow`, keeps its line about a third of the way down.
    func setCurrent(_ i: Int?, follow: Bool, animated: Bool) {
        guard i != current else { return }
        current = i
        paint()
        if follow, let i { scroll(toWord: i, animated: animated) }
    }

    private func paint() {
        guard let s = textView.textStorage, length > 0 else { return }
        s.beginEditing()
        let all = NSRange(location: 0, length: length)
        s.removeAttribute(.shadow, range: all)
        if let c = current, c < words.count {
            let r = words[c].range
            s.addAttribute(.foregroundColor, value: Self.read, range: NSRange(location: 0, length: r.location))
            s.addAttribute(.foregroundColor, value: Self.ahead, range: NSRange(location: r.location, length: length - r.location))
            s.addAttribute(.foregroundColor, value: Self.now, range: r)
            let bloom = NSShadow()
            bloom.shadowColor = NSColor.white.withAlphaComponent(0.55)
            bloom.shadowBlurRadius = 6
            bloom.shadowOffset = .zero
            s.addAttribute(.shadow, value: bloom, range: r)
        } else {
            s.addAttribute(.foregroundColor, value: Self.ahead, range: all)
        }
        for d in directions where NSMaxRange(d) <= length { s.addAttribute(.foregroundColor, value: Self.direction, range: d) }
        if let h = hovered, h != current, h < words.count, h < reached {
            s.addAttribute(.foregroundColor, value: Self.hover, range: words[h].range)
        }
        s.endEditing()
    }

    private func scroll(toWord i: Int, animated: Bool) {
        guard i < words.count, let lm = textView.layoutManager, let tc = textView.textContainer else { return }
        lm.ensureLayout(for: tc)
        textView.sizeToFit()
        let glyphs = lm.glyphRange(forCharacterRange: words[i].range, actualCharacterRange: nil)
        let rect = lm.boundingRect(forGlyphRange: glyphs, in: tc).offsetBy(dx: 0, dy: textView.textContainerInset.height)
        guard rect.minY != followedLine else { return }
        followedLine = rect.minY
        let visible = contentView.bounds.height
        let maxY = max(0, textView.frame.height + contentInsets.bottom - visible)
        let y = max(0, min(maxY, rect.midY - visible * 0.34))
        guard abs(y - contentView.bounds.origin.y) > 1 else { return }
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.45
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.25, 1)
                ctx.allowsImplicitAnimation = true
                contentView.animator().setBoundsOrigin(NSPoint(x: 0, y: y))
            }
        } else {
            contentView.setBoundsOrigin(NSPoint(x: 0, y: y))
        }
        reflectScrolledClipView(contentView)
    }

    // MARK: Pointer

    /// The word under a point in the text view, if the run reached it.
    fileprivate func word(at p: NSPoint) -> Int? {
        guard let lm = textView.layoutManager, let tc = textView.textContainer, !words.isEmpty else { return nil }
        let q = NSPoint(x: p.x - textView.textContainerInset.width, y: p.y - textView.textContainerInset.height)
        var fraction: CGFloat = 0
        let g = lm.glyphIndex(for: q, in: tc, fractionOfDistanceThroughGlyph: &fraction)
        // Only a hit on the glyph's own box counts (not the margin to the right of a short line).
        let box = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc).insetBy(dx: -3, dy: -4)
        guard box.contains(q) else { return nil }
        let c = lm.characterIndexForGlyph(at: g)
        var lo = 0, hi = words.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2, r = words[mid].range
            if c < r.location { hi = mid - 1 } else if c >= NSMaxRange(r) { lo = mid + 1 } else { return mid < reached ? mid : nil }
        }
        return nil
    }

    fileprivate func hover(_ i: Int?) {
        guard i != hovered else { return }
        hovered = i
        paint()
    }

    fileprivate func click(_ i: Int) {
        followedLine = -1
        onSelect?(i)
    }
}

/// Clicks and hover for the script; no selection, no editing.
private final class WordTextView: NSTextView {
    weak var owner: PracticeScriptView?
    private var area: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(a)
        area = a
    }

    override func mouseMoved(with event: NSEvent) {
        let i = owner?.word(at: convert(event.locationInWindow, from: nil))
        owner?.hover(i)
        (i == nil ? NSCursor.arrow : NSCursor.pointingHand).set()
    }

    override func mouseExited(with event: NSEvent) {
        owner?.hover(nil)
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        if let i = owner?.word(at: convert(event.locationInWindow, from: nil)) { owner?.click(i) }
    }

    override func resetCursorRects() {}
    override func cursorUpdate(with event: NSEvent) {}
}
