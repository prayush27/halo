import AppKit
import SwiftUI
import HaloCore

// The manuscript page: an NSTextView (TextKit 1) so we can draw the running-time gutter, restyle
// [stage directions] live, colour the caret and selection, and get find, spelling and undo for free.

// MARK: - Styling

@MainActor
enum ManuscriptStyle {
    static let size: CGFloat = 17
    static let lineSpacing: CGFloat = 8.5           // ≈ 1.5 line height
    static let gutter: CGFloat = 88                 // time column + cue mark, left of the text column
    static let rightPad: CGFloat = 48
    static let headerTop: CGFloat = 34
    static let headerHeight: CGFloat = 96

    static let ink = HaloColor.dynamicNS(light: 0x1A1814, dark: 0xEFEBE3)
    static let ink2 = HaloColor.dynamicNS(light: 0x5E5950, dark: 0xA29C91)
    static let ink3 = HaloColor.dynamicNS(light: 0x8E887D, dark: 0x6D685F)
    static let cue = HaloColor.dynamicNS(light: 0xF5B83D, dark: 0xFFCC6B)
    static let cueInk = HaloColor.dynamicNS(light: 0x8F5C00, dark: 0xFFCC6B)
    static let selection = HaloColor.dynamicNS(light: 0xF5B83D, lightAlpha: 0.30, dark: 0xFFCC6B, darkAlpha: 0.22)
    static let covered = HaloColor.dynamicNS(light: 0x1E8650, dark: 0x73E09E)
    static let skipped = HaloColor.dynamicNS(light: 0xB0630A, dark: 0xFF9E33)
    static let hairline = HaloColor.dynamicNS(light: 0x1A1814, lightAlpha: 0.22, dark: 0xFFFFFF, darkAlpha: 0.22)

    static var bodyFont: NSFont { HaloType.nsManuscript(size) }
    static var directionFont: NSFont { HaloType.nsManuscript(size, italic: true) }
    static var gutterFont: NSFont { HaloType.nsMono(10.5) }
    static var gutterFontStrong: NSFont { HaloType.nsMono(10.5, .medium) }

    static func paragraph(spacingAfter: CGFloat = 0, blank: Bool = false) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        if blank {
            p.minimumLineHeight = 12; p.maximumLineHeight = 12
        } else {
            p.lineSpacing = lineSpacing
            p.paragraphSpacing = spacingAfter
        }
        return p
    }

    static func bodyAttributes(_ mode: PromptMode) -> [NSAttributedString.Key: Any] {
        [.font: bodyFont, .foregroundColor: ink,
         .paragraphStyle: paragraph(spacingAfter: mode == .points ? 12 : 0)]
    }

    static func isDirection(_ trimmed: String) -> Bool { trimmed.hasPrefix("[") && trimmed.hasSuffix("]") }

    /// Restyles every line of the storage for the given mode. Cheap enough to run on each edit for any
    /// script a person would read aloud.
    static func apply(to storage: NSTextStorage, mode: PromptMode) {
        let ns = storage.string as NSString
        var loc = 0
        let blankAttrs: [NSAttributedString.Key: Any] = [.font: HaloType.nsManuscript(9), .foregroundColor: ink,
                                                         .paragraphStyle: paragraph(blank: true)]
        let body = bodyAttributes(mode)
        let direction: [NSAttributedString.Key: Any] = [.font: directionFont, .foregroundColor: ink3,
                                                        .paragraphStyle: paragraph(spacingAfter: mode == .points ? 12 : 0)]
        while loc < ns.length {
            let r = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            let line = ns.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty {
                storage.setAttributes(mode == .script ? blankAttrs : body, range: r)
            } else if isDirection(line) {
                storage.setAttributes(direction, range: r)
            } else {
                storage.setAttributes(body, range: r)
                if mode == .points, let m = markerRange(in: ns.substring(with: r)) {
                    storage.addAttribute(.foregroundColor, value: ink3,
                                         range: NSRange(location: r.location + m.location, length: m.length))
                }
            }
            loc = NSMaxRange(r)
        }
    }

    /// A leading "- ", "• " or "3. " on a talking point, which the points parser strips.
    static func markerRange(in line: String) -> NSRange? {
        let ns = line as NSString
        var i = 0
        while i < ns.length, ns.character(at: i) == 0x20 || ns.character(at: i) == 0x09 { i += 1 }
        let rest = ns.substring(from: i)
        for m in ["- ", "* ", "• ", "– "] where rest.hasPrefix(m) { return NSRange(location: i, length: (m as NSString).length) }
        var j = i
        while j < ns.length, let s = UnicodeScalar(ns.character(at: j)), CharacterSet.decimalDigits.contains(s) { j += 1 }
        if j > i, j < ns.length, ns.character(at: j) == 0x2E { return NSRange(location: i, length: j - i + 1) }
        return nil
    }
}

// MARK: - Text view

final class ManuscriptTextView: NSTextView {
    var mode: PromptMode = .script
    var wpm: Double = 140 { didSet { if wpm != oldValue { needsDisplay = true } } }
    /// Paragraph index (tracker numbering) the prompter is on, while live on this script.
    var liveParagraph: Int? { didSet { if liveParagraph != oldValue { needsDisplay = true } } }
    /// Per-point state while live in talking-points mode.
    var pointStatuses: [PointStatus]? { didSet { if pointStatuses != oldValue { needsDisplay = true } } }
    var headerView: NSView?
    private lazy var gutterView: GutterView = {
        let g = GutterView(); g.owner = self; addSubview(g); return g
    }()

    override var needsDisplay: Bool {
        didSet { if needsDisplay { gutterView.needsDisplay = true } }
    }

    private var columnLeft: CGFloat = ManuscriptStyle.gutter
    private var cachedTimes: [(location: Int, seconds: TimeInterval, paragraph: Int)] = []
    private var cacheKey = ""

    override var textContainerOrigin: NSPoint {
        NSPoint(x: columnLeft, y: ManuscriptStyle.headerTop + ManuscriptStyle.headerHeight)
    }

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
        let column = min(HaloSpace.measure, max(240, w - ManuscriptStyle.gutter - ManuscriptStyle.rightPad))
        let left = max(ManuscriptStyle.gutter, floor((w - column) / 2 + 20))
        if let tc = textContainer, tc.size.width != column {
            tc.size = NSSize(width: column, height: .greatestFiniteMagnitude)
        }
        if left != columnLeft { columnLeft = left; needsDisplay = true }
        headerView?.frame = NSRect(x: left, y: ManuscriptStyle.headerTop, width: column, height: ManuscriptStyle.headerHeight)
        gutterView.frame = NSRect(x: 0, y: 0, width: left, height: bounds.height)
        gutterView.needsDisplay = true
    }

    override func didChangeText() {
        super.didChangeText()
        gutterView.needsDisplay = true
    }

    /// Draws the gutter (running times / point rings). Called by the gutter subview.
    fileprivate func drawGutter() {
        if mode == .script { drawTimes() } else { drawPoints() }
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
            ? "Write what you'll say. Lines in [brackets] are notes to yourself. Halo won't wait for them."
            : "One idea per line. Say them however you like."
        let s = NSAttributedString(string: line, attributes: [.font: ManuscriptStyle.directionFont,
                                                              .foregroundColor: ManuscriptStyle.ink3, .paragraphStyle: p])
        let r = s.boundingRect(with: NSSize(width: width, height: 400), options: [.usesLineFragmentOrigin])
        s.draw(with: NSRect(x: o.x + (textContainer?.lineFragmentPadding ?? 5), y: o.y, width: width, height: r.height + 4),
               options: [.usesLineFragmentOrigin])
        if mode == .points {
            let note = NSAttributedString(string: "Halo ticks each one off as you cover it, in whatever words you use.",
                                          attributes: [.font: HaloType.nsUI(12.5), .foregroundColor: ManuscriptStyle.ink3])
            note.draw(at: NSPoint(x: o.x + 5, y: o.y + r.height + 10))
        }
    }

    /// First-line baseline (view coordinates) of the character at `location`.
    private func baseline(at location: Int) -> CGFloat? {
        guard let lm = layoutManager, let tc = textContainer, location < (string as NSString).length else { return nil }
        let g = lm.glyphIndexForCharacter(at: location)
        guard g < lm.numberOfGlyphs else { return nil }
        _ = tc
        let line = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        return textContainerOrigin.y + line.minY + lm.location(forGlyphAt: g).y
    }

    private func refreshTimes() {
        let key = "\(string.hashValue)-\(wpm)"
        guard key != cacheKey else { return }
        cacheKey = key
        cachedTimes = []
        let words = TextNormalizer.tokenize(string)
        var lastPara = -1
        for (i, w) in words.enumerated() where w.paragraph != lastPara {
            lastPara = w.paragraph
            cachedTimes.append((w.range.location, Double(i) / wpm * 60, w.paragraph))
        }
    }

    private func drawTimes() {
        refreshTimes()
        let right = columnLeft - 24
        for t in cachedTimes {
            guard let base = baseline(at: t.location) else { continue }
            let live = liveParagraph == t.paragraph
            let font = live ? ManuscriptStyle.gutterFontStrong : ManuscriptStyle.gutterFont
            let s = NSAttributedString(string: HaloFormat.runTime(t.seconds),
                                       attributes: [.font: font, .foregroundColor: live ? ManuscriptStyle.cueInk : ManuscriptStyle.ink3])
            let size = s.size()
            s.draw(at: NSPoint(x: right - size.width, y: base - font.ascender))
            if live { drawCue(x: columnLeft - 15, midY: base - ManuscriptStyle.bodyFont.xHeight / 2 - 0.5) }
        }
    }

    private func drawCue(x: CGFloat, midY: CGFloat) {
        let h: CGFloat = 8, w: CGFloat = 6.4
        let p = NSBezierPath()
        p.move(to: NSPoint(x: x, y: midY - h / 2))
        p.line(to: NSPoint(x: x + w, y: midY))
        p.line(to: NSPoint(x: x, y: midY + h / 2))
        p.close()
        p.lineJoinStyle = .round
        ManuscriptStyle.cue.setFill(); p.fill()
    }

    private func drawPoints() {
        let ns = string as NSString
        var loc = 0, index = 0
        let right = columnLeft - 30
        while loc < ns.length {
            let r = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            defer { loc = NSMaxRange(r) }
            let trimmed = ns.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let base = baseline(at: r.location) else { continue }
            let status = pointStatuses.flatMap { index < $0.count ? $0[index] : nil }
            index += 1
            let current = status == .current
            let font = current ? ManuscriptStyle.gutterFontStrong : ManuscriptStyle.gutterFont
            let label = NSAttributedString(string: "P\(index)", attributes: [
                .font: font, .foregroundColor: current ? ManuscriptStyle.cueInk : ManuscriptStyle.ink3])
            label.draw(at: NSPoint(x: right - label.size().width, y: base - font.ascender))
            // Ring.
            let midY = base - ManuscriptStyle.bodyFont.xHeight / 2 - 0.5
            let ring = NSRect(x: columnLeft - 19, y: midY - 3.5, width: 7, height: 7)
            let path = NSBezierPath(ovalIn: ring.insetBy(dx: 0.6, dy: 0.6))
            path.lineWidth = 1.2
            switch status {
            case .covered?: ManuscriptStyle.covered.setFill(); NSBezierPath(ovalIn: ring).fill()
            case .skipped?: ManuscriptStyle.skipped.setStroke(); path.lineWidth = 1.5; path.stroke()
            case .current?: drawCue(x: columnLeft - 18, midY: midY)
            default: ManuscriptStyle.hairline.setStroke(); path.stroke()
            }
        }
    }
}

/// Transparent strip left of the text column. A separate view, because NSTextView clips its own drawing
/// to the text area.
final class GutterView: NSView {
    weak var owner: ManuscriptTextView?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { owner?.drawGutter() }
}

// MARK: - SwiftUI bridge

struct ManuscriptEditor<Header: View>: NSViewRepresentable {
    var text: String
    var mode: PromptMode
    var wpm: Double
    var liveParagraph: Int?
    var pointStatuses: [PointStatus]?
    var onChange: (String) -> Void
    @ViewBuilder var header: () -> Header

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.findBarPosition = .aboveContent

        let tv = ManuscriptTextView(usingTextLayoutManager: false)
        tv.autoresizingMask = [.width]
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = false
        tv.textContainerInset = NSSize(width: 0, height: (ManuscriptStyle.headerTop + ManuscriptStyle.headerHeight) / 2 + 40)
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
        tv.insertionPointColor = ManuscriptStyle.cueInk
        tv.selectedTextAttributes = [.backgroundColor: ManuscriptStyle.selection]
        tv.mode = mode
        tv.wpm = wpm
        tv.typingAttributes = ManuscriptStyle.bodyAttributes(mode)
        tv.delegate = context.coordinator
        tv.textStorage?.delegate = context.coordinator
        tv.setAccessibilityLabel("Script")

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
            tv.needsDisplay = true
        }
        if !c.isEditing, tv.string != text { c.load(text) }
        tv.wpm = wpm
        tv.liveParagraph = liveParagraph
        tv.pointStatuses = pointStatuses
        (tv.headerView as? NSHostingView<Header>)?.rootView = header()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
        var parent: ManuscriptEditor
        weak var textView: ManuscriptTextView?
        var isEditing = false
        private let undo = UndoManager()

        init(_ parent: ManuscriptEditor) { self.parent = parent }

        func load(_ text: String) {
            guard let tv = textView, let s = tv.textStorage else { return }
            s.beginEditing()
            s.setAttributedString(NSAttributedString(string: text, attributes: ManuscriptStyle.bodyAttributes(parent.mode)))
            ManuscriptStyle.apply(to: s, mode: parent.mode)
            s.endEditing()
            undo.removeAllActions()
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
