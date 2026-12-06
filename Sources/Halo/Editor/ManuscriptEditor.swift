import AppKit
import SwiftUI
import HaloCore

// The writing surface: an NSTextView (TextKit 1) so we can restyle [stage directions] live, colour the caret
// and selection, draw the place bar in the margin, and get find, spelling and undo for free.
// Typeset per DESIGN-v4: SF Pro Text 17 at 1.5 line height, a ~68-character column centred in the window,
// v4 ink on the void (the editor is always dark).

// MARK: - Styling

@MainActor
enum ManuscriptStyle {
    /// SF Pro Text 17 (DESIGN-v3 "Editor body").
    static let size: CGFloat = 17
    /// 17 pt SF is ≈20.3 pt tall; +5.2 gives the 1.5 line height (25.5 pt pitch).
    static let lineSpacing: CGFloat = 5.2
    /// Extra room a blank line adds between paragraphs.
    static let blankLine: CGFloat = 10
    /// Space after each talking point.
    static let pointSpacing: CGFloat = 10
    /// Room left of the column for the margin bar / point bullets.
    static let margin: CGFloat = 56
    /// The column: about 68 characters of SF Pro Text 17 (≈8.4 pt a character).
    static let measure: CGFloat = 576
    /// Top of the header (title + mode toggle) inside the scroll view: in the light, clear of the lens.
    static let headerTop: CGFloat = 96
    /// 40 pt title (48 tall) + 12 + the mode toggle (16), on the 8 pt grid.
    static let headerHeight: CGFloat = 80
    /// Gap from the header to the first line of text.
    static let headerGap: CGFloat = 24
    /// Scroll room under the last line, so it can rise clear of the glass cluster.
    static let bottomRoom: CGFloat = 160

    static var textTop: CGFloat { headerTop + headerHeight + headerGap }

    // v4 tokens as NSColors (LightColor: ink #F5F5F2, ink2 56% white, ink3 32% white).
    static let ink = NSColor(hex: 0xF5F5F2)
    static let ink2 = NSColor.white.withAlphaComponent(0.56)
    static let ink3 = NSColor.white.withAlphaComponent(0.32)
    /// Caret: plain ink. (v2's gold caret is gone.)
    static let caret = ink
    static let selection = NSColor.white.withAlphaComponent(0.16)
    /// The live paragraph mark: tally red, because it only exists while live.
    static let live = HaloColor.tallyNS
    static let bullet = ink3

    static var bodyFont: NSFont { HaloFont.nsEditor }
    /// Stage directions: same face, quieter ink. Never italic serif.
    static var directionFont: NSFont { HaloFont.nsEditor }

    static func paragraph(_ mode: PromptMode, blank: Bool = false) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        if blank && mode == .script {
            p.minimumLineHeight = blankLine; p.maximumLineHeight = blankLine
        } else {
            p.lineSpacing = lineSpacing
            p.paragraphSpacing = mode == .points ? pointSpacing : 0
        }
        return p
    }

    static func bodyAttributes(_ mode: PromptMode) -> [NSAttributedString.Key: Any] {
        [.font: bodyFont, .foregroundColor: ink, .paragraphStyle: paragraph(mode)]
    }

    static func isDirection(_ trimmed: String) -> Bool { trimmed.hasPrefix("[") && trimmed.hasSuffix("]") }

    /// Restyles every line of the storage for the given mode. Cheap enough to run on each edit for any
    /// script a person would read aloud.
    static func apply(to storage: NSTextStorage, mode: PromptMode) {
        let ns = storage.string as NSString
        var loc = 0
        let blank: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 6), .foregroundColor: ink,
                                                    .paragraphStyle: paragraph(mode, blank: true)]
        let body = bodyAttributes(mode)
        let direction: [NSAttributedString.Key: Any] = [.font: directionFont, .foregroundColor: ink3,
                                                        .paragraphStyle: paragraph(mode)]
        // In talking-points mode the typed "- " marker is replaced by a bullet drawn in the margin, so the
        // marker itself is set tiny and clear (it stays in the text, so the file round-trips unchanged).
        while loc < ns.length {
            let r = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            let line = ns.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty {
                storage.setAttributes(mode == .script ? blank : body, range: r)
            } else if isDirection(line) {
                storage.setAttributes(direction, range: r)
            } else {
                storage.setAttributes(body, range: r)
                if mode == .points, let m = markerRange(in: ns.substring(with: r)) {
                    // Clear ink, and a negative kern equal to each character's advance, so the text starts
                    // exactly at the column edge.
                    let mr = NSRange(location: r.location + m.location, length: m.length)
                    storage.addAttribute(.foregroundColor, value: NSColor.clear, range: mr)
                    for k in 0..<mr.length {
                        let c = NSRange(location: mr.location + k, length: 1)
                        let w = NSAttributedString(string: ns.substring(with: c), attributes: [.font: bodyFont]).size().width
                        storage.addAttribute(.kern, value: -w, range: c)
                    }
                }
            }
            loc = NSMaxRange(r)
        }
    }

    /// A leading "- ", "• " or "3. " on a talking point, which the points parser strips.
    nonisolated static func markerRange(in line: String) -> NSRange? {
        let ns = line as NSString
        var i = 0
        while i < ns.length, ns.character(at: i) == 0x20 || ns.character(at: i) == 0x09 { i += 1 }
        let rest = ns.substring(from: i)
        for m in ["- ", "* ", "• ", "– "] where rest.hasPrefix(m) { return NSRange(location: i, length: (m as NSString).length) }
        var j = i
        while j < ns.length, let s = UnicodeScalar(ns.character(at: j)), CharacterSet.decimalDigits.contains(s) { j += 1 }
        if j > i, j + 1 < ns.length, ns.character(at: j) == 0x2E, ns.character(at: j + 1) == 0x20 {
            return NSRange(location: i, length: j - i + 2)
        }
        return nil
    }
}

// MARK: - Text view

final class ManuscriptTextView: NSTextView {
    var mode: PromptMode = .script
    /// Paragraph (tracker numbering) the prompter is on, while live on this script.
    var liveParagraph: Int? {
        didSet {
            guard liveParagraph != oldValue else { return }
            needsDisplay = true
            if let p = liveParagraph { reveal(paragraph: p) }
        }
    }
    /// Where you stopped last time (tracker numbering). Shown when not live.
    var leftOffParagraph: Int? { didSet { if leftOffParagraph != oldValue { needsDisplay = true } } }
    /// Per-point state while live in talking-points mode.
    var pointStatuses: [PointStatus]? {
        didSet { if pointStatuses != oldValue { applyPointTint(); needsDisplay = true } }
    }
    var headerView: NSView?
    private lazy var marginView: MarginView = {
        let g = MarginView(); g.owner = self; addSubview(g); return g
    }()

    override var needsDisplay: Bool {
        didSet { if needsDisplay { marginView.needsDisplay = true } }
    }

    private var columnLeft: CGFloat = ManuscriptStyle.margin
    private var paragraphStarts: [Int: Int] = [:]   // tracker paragraph → character location
    private var cacheKey = 0

    override var textContainerOrigin: NSPoint { NSPoint(x: columnLeft, y: ManuscriptStyle.textTop) }

    /// File drops belong to the window (they import a new script), not to the text.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes.filter { $0 != .fileURL && $0.rawValue != "NSFilenamesPboardType" && $0 != .URL }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutColumn()
    }

    func layoutColumn() {
        let w = bounds.width
        let column = min(ManuscriptStyle.measure, max(260, w - ManuscriptStyle.margin * 2))
        let left = max(ManuscriptStyle.margin, floor((w - column) / 2))
        if let tc = textContainer, tc.size.width != column {
            tc.size = NSSize(width: column, height: .greatestFiniteMagnitude)
        }
        if left != columnLeft { columnLeft = left; needsDisplay = true }
        headerView?.frame = NSRect(x: left, y: ManuscriptStyle.headerTop, width: column, height: ManuscriptStyle.headerHeight)
        marginView.frame = NSRect(x: 0, y: 0, width: left, height: bounds.height)
        marginView.needsDisplay = true
    }

    override func didChangeText() {
        super.didChangeText()
        marginView.needsDisplay = true
    }

    // MARK: Caret

    /// An ink caret, 2 pt wide, never shorter than a line of body text (blank lines are short on purpose).
    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        var r = rect
        r.size.width = 2
        let minH = ManuscriptStyle.bodyFont.ascender - ManuscriptStyle.bodyFont.descender
        if r.height < minH { r.origin.y -= (minH - r.height) / 2; r.size.height = minH }
        super.drawInsertionPoint(in: r, color: ManuscriptStyle.caret, turnedOn: flag)
    }

    override func setNeedsDisplay(_ invalidRect: NSRect, avoidAdditionalLayout flag: Bool) {
        var r = invalidRect
        r.size.width += 2
        super.setNeedsDisplay(r, avoidAdditionalLayout: flag)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty { drawPlaceholder() }
    }

    private func drawPlaceholder() {
        let o = textContainerOrigin
        let width = textContainer?.size.width ?? 500
        let p = NSMutableParagraphStyle(); p.lineSpacing = ManuscriptStyle.lineSpacing
        let line = mode == .script
            ? "Start typing, or paste a script. Lines in [brackets] are notes to yourself."
            : "One idea per line. Each one is checked off as you cover it."
        let s = NSAttributedString(string: line, attributes: [.font: ManuscriptStyle.bodyFont,
                                                              .foregroundColor: ManuscriptStyle.ink3, .paragraphStyle: p])
        let r = s.boundingRect(with: NSSize(width: width, height: 400), options: [.usesLineFragmentOrigin])
        s.draw(with: NSRect(x: o.x, y: o.y, width: width, height: r.height + 4), options: [.usesLineFragmentOrigin])
    }

    /// First-line baseline (view coordinates) of the character at `location`.
    private func baseline(at location: Int) -> CGFloat? {
        guard let lm = layoutManager, location < (string as NSString).length else { return nil }
        let g = lm.glyphIndexForCharacter(at: location)
        guard g < lm.numberOfGlyphs else { return nil }
        let line = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        return textContainerOrigin.y + line.minY + lm.location(forGlyphAt: g).y
    }

    private func refreshParagraphs() {
        let key = string.hashValue
        guard key != cacheKey else { return }
        cacheKey = key
        paragraphStarts = [:]
        for w in TextNormalizer.tokenize(string) where paragraphStarts[w.paragraph] == nil {
            paragraphStarts[w.paragraph] = w.range.location
        }
    }

    /// Scrolls the live paragraph into view (keeps a third of the page above it), unless you're typing.
    private func reveal(paragraph p: Int) {
        refreshParagraphs()
        guard window?.firstResponder !== self || !isEditable,
              let loc = paragraphStarts[p], let base = baseline(at: loc),
              let clip = enclosingScrollView?.contentView else { return }
        let visible = clip.documentVisibleRect
        guard base < visible.minY + 60 || base > visible.maxY - 140 else { return }
        let target = NSPoint(x: 0, y: max(0, base - visible.height / 3))
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            clip.scroll(to: target)
        } else {
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0.35
                clip.animator().setBoundsOrigin(target)
            }
        }
        enclosingScrollView?.reflectScrolledClipView(clip)
    }

    /// The first visible line of a paragraph (falls back to the first paragraph) and its rect in view
    /// coordinates. Used by the Go live lift.
    func liftLine(paragraph p: Int) -> (text: String, rect: NSRect)? {
        refreshParagraphs()
        guard let lm = layoutManager, let tc = textContainer,
              let loc = paragraphStarts[p] ?? paragraphStarts[0] else { return nil }
        let g = lm.glyphIndexForCharacter(at: loc)
        guard g < lm.numberOfGlyphs else { return nil }
        var glyphs = NSRange()
        var r = lm.lineFragmentUsedRect(forGlyphAt: g, effectiveRange: &glyphs)
        _ = tc
        r.origin.x += textContainerOrigin.x
        r.origin.y += textContainerOrigin.y
        guard visibleRect.intersects(r) else { return nil }
        let chars = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let text = (string as NSString).substring(with: chars).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : (text, r)
    }

    /// Margin drawing (the place bar, point bullets). Called by the margin subview, because NSTextView clips
    /// its own drawing to the text area.
    fileprivate func drawMargin() {
        if mode == .script { drawPlace() } else { drawPoints() }
    }

    private func drawPlace() {
        guard let p = liveParagraph ?? leftOffParagraph else { return }
        refreshParagraphs()
        guard let loc = paragraphStarts[p], let base = baseline(at: loc) else { return }
        drawBar(midY: base - ManuscriptStyle.bodyFont.xHeight / 2 - 1,
                color: liveParagraph != nil ? ManuscriptStyle.live : ManuscriptStyle.ink3)
    }

    /// The place bar: a short vertical caret in the margin. Red while live, ink3 for "you left off here".
    private func drawBar(midY: CGFloat, color: NSColor) {
        let r = NSRect(x: columnLeft - 20, y: midY - 8, width: 2.5, height: 16)
        color.setFill()
        NSBezierPath(roundedRect: r, xRadius: 1.5, yRadius: 1.5).fill()
    }

    private func drawPoints() {
        let ns = string as NSString
        var loc = 0, index = 0
        let cx = columnLeft - 16
        while loc < ns.length {
            let r = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            defer { loc = NSMaxRange(r) }
            let trimmed = ns.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !ManuscriptStyle.isDirection(trimmed), let base = baseline(at: r.location) else { continue }
            let status = pointStatuses.flatMap { index < $0.count ? $0[index] : nil }
            index += 1
            let midY = base - ManuscriptStyle.bodyFont.xHeight / 2
            switch status {
            case .covered?:
                drawSymbol("checkmark", color: ManuscriptStyle.ink, center: NSPoint(x: cx, y: midY))
            case .skipped?:
                ManuscriptStyle.ink3.setFill()
                NSBezierPath(roundedRect: NSRect(x: cx - 4.5, y: midY - 1, width: 9, height: 2), xRadius: 1, yRadius: 1).fill()
            case .current?:
                ManuscriptStyle.ink.setFill()
                NSBezierPath(ovalIn: NSRect(x: cx - 4, y: midY - 4, width: 8, height: 8)).fill()
            default:
                ManuscriptStyle.bullet.setFill()
                NSBezierPath(ovalIn: NSRect(x: cx - 2.75, y: midY - 2.75, width: 5.5, height: 5.5)).fill()
            }
        }
    }

    private func drawSymbol(_ name: String, color: NSColor, center: NSPoint) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .bold).applying(.init(paletteColors: [color]))
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else { return }
        let s = img.size
        img.draw(in: NSRect(x: center.x - s.width / 2, y: center.y - s.height / 2, width: s.width, height: s.height),
                 from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    /// Covered points read as done: their text drops to secondary ink (a temporary attribute, so the text
    /// itself and the undo stack don't change).
    func applyPointTint() {
        guard let lm = layoutManager else { return }
        let ns = string as NSString
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: ns.length))
        guard mode == .points, let statuses = pointStatuses else { return }
        var loc = 0, index = 0
        while loc < ns.length {
            let r = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            defer { loc = NSMaxRange(r) }
            let trimmed = ns.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !ManuscriptStyle.isDirection(trimmed) else { continue }
            if index < statuses.count, statuses[index] == .covered {
                var body = r
                if let m = ManuscriptStyle.markerRange(in: ns.substring(with: r)) {
                    body = NSRange(location: r.location + NSMaxRange(m), length: r.length - NSMaxRange(m))
                }
                lm.addTemporaryAttribute(.foregroundColor, value: ManuscriptStyle.ink2, forCharacterRange: body)
            }
            index += 1
        }
    }
}

/// Keeps the text view at least as tall as the visible area, so a short script hangs from the top (an
/// unflipped clip view would otherwise pin a short document to the bottom).
final class ManuscriptScrollView: NSScrollView {
    override func tile() {
        super.tile()
        guard let tv = documentView as? NSTextView else { return }
        let h = contentSize.height
        if tv.minSize.height != h {
            tv.minSize = NSSize(width: tv.minSize.width, height: h)
            tv.sizeToFit()
        }
    }
}

/// Transparent strip left of the text column.
final class MarginView: NSView {
    weak var owner: ManuscriptTextView?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { owner?.drawMargin() }
}

// MARK: - SwiftUI bridge

struct ManuscriptEditor<Header: View>: NSViewRepresentable {
    var text: String
    var mode: PromptMode
    var liveParagraph: Int?
    var leftOffParagraph: Int?
    var pointStatuses: [PointStatus]?
    var onChange: (String) -> Void
    @ViewBuilder var header: () -> Header

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = ManuscriptScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.findBarPosition = .aboveContent
        scroll.automaticallyAdjustsContentInsets = false
        scroll.appearance = NSAppearance(named: .darkAqua)

        let tv = ManuscriptTextView(usingTextLayoutManager: false)
        tv.autoresizingMask = [.width]
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.lineFragmentPadding = 0
        // The origin is overridden (header on top); the inset only sizes the document: top + bottom room.
        tv.textContainerInset = NSSize(width: 0, height: (ManuscriptStyle.textTop + ManuscriptStyle.bottomRoom) / 2)
        tv.drawsBackground = false
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isContinuousSpellCheckingEnabled = true
        tv.isAutomaticQuoteSubstitutionEnabled = true
        tv.isAutomaticDashSubstitutionEnabled = true
        tv.isAutomaticTextReplacementEnabled = true
        tv.smartInsertDeleteEnabled = true
        tv.insertionPointColor = ManuscriptStyle.caret
        tv.selectedTextAttributes = [.backgroundColor: ManuscriptStyle.selection]
        tv.mode = mode
        tv.typingAttributes = ManuscriptStyle.bodyAttributes(mode)
        tv.delegate = context.coordinator
        tv.textStorage?.delegate = context.coordinator
        tv.setAccessibilityLabel(mode == .points ? "Talking points" : "Script")

        let host = NSHostingView(rootView: header())
        host.sizingOptions = []
        tv.addSubview(host)
        tv.headerView = host

        context.coordinator.textView = tv
        context.coordinator.load(text)
        scroll.documentView = tv
        tv.layoutColumn()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.parent = self
        guard let tv = c.textView else { return }
        if tv.mode != mode {
            tv.mode = mode
            tv.typingAttributes = ManuscriptStyle.bodyAttributes(mode)
            if let s = tv.textStorage { s.beginEditing(); ManuscriptStyle.apply(to: s, mode: mode); s.endEditing() }
            tv.setAccessibilityLabel(mode == .points ? "Talking points" : "Script")
            tv.applyPointTint()
            tv.needsDisplay = true
        }
        if !c.isEditing, tv.string != text { c.load(text) }
        tv.liveParagraph = liveParagraph
        tv.leftOffParagraph = leftOffParagraph
        tv.pointStatuses = pointStatuses
        // While live, the page is something you glance at, not proofread: no spelling or grammar marks.
        // The user's own choice (Edit ▸ Spelling) comes back when the session ends.
        let live = liveParagraph != nil || pointStatuses != nil
        if live, c.spellingBeforeLive == nil {
            c.spellingBeforeLive = (tv.isContinuousSpellCheckingEnabled, tv.isGrammarCheckingEnabled)
            tv.isContinuousSpellCheckingEnabled = false
            tv.isGrammarCheckingEnabled = false
        } else if !live, let saved = c.spellingBeforeLive {
            c.spellingBeforeLive = nil
            tv.isContinuousSpellCheckingEnabled = saved.spelling
            tv.isGrammarCheckingEnabled = saved.grammar
        }
        (tv.headerView as? NSHostingView<Header>)?.rootView = header()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
        var parent: ManuscriptEditor
        weak var textView: ManuscriptTextView?
        var isEditing = false
        /// Spelling / grammar settings to restore when the live session ends.
        var spellingBeforeLive: (spelling: Bool, grammar: Bool)?
        private let undo = UndoManager()

        init(_ parent: ManuscriptEditor) { self.parent = parent }

        func load(_ text: String) {
            guard let tv = textView, let s = tv.textStorage else { return }
            s.beginEditing()
            s.setAttributedString(NSAttributedString(string: text, attributes: ManuscriptStyle.bodyAttributes(parent.mode)))
            ManuscriptStyle.apply(to: s, mode: parent.mode)
            s.endEditing()
            undo.removeAllActions()
            tv.applyPointTint()
            tv.needsDisplay = true
        }

        // One undo stack per script, so ⌘Z never reaches into a different document.
        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        nonisolated func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                                     range editedRange: NSRange, changeInLength delta: Int) {
            guard editedMask.contains(.editedCharacters) else { return }
            MainActor.assumeIsolated {
                ManuscriptStyle.apply(to: textStorage, mode: parent.mode)
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = textView else { return }
            isEditing = true
            parent.onChange(tv.string)
            isEditing = false
            tv.needsDisplay = true
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            textView.typingAttributes = ManuscriptStyle.bodyAttributes(parent.mode)
            return true
        }
    }
}

extension NSView {
    /// Finds the manuscript text view inside this view tree (used to hand focus from the title to the page).
    var firstManuscript: ManuscriptTextView? {
        if let t = self as? ManuscriptTextView { return t }
        for s in subviews { if let t = s.firstManuscript { return t } }
        return nil
    }
}
