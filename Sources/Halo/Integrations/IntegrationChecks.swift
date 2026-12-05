import AppKit
import HaloCore

/// Checks for the integration parsers (`Halo --integration-checks`). They live in the app target because
/// HaloChecks only links HaloCore. Includes round-trips through real files (.pptx built with /usr/bin/zip, .docx/.rtf/.html
/// written by AppKit, a text PDF drawn with Core Text).
@MainActor
enum IntegrationChecks {
    private static var failures = 0
    private static var passed = 0

    private static func check(_ cond: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
        if cond { passed += 1 } else { failures += 1; print("FAIL \(name) \(detail())") }
    }

    static func run() async -> Int {
        // Paste cleanup
        let pasted = "\u{201C}Hello,\u{201D}  she said\u{2019}s\u{00A0}\u{00A0}fine\u{200B}.\r\n\r\n\r\n\tNext   para \u{2026}  \n"
        check(PasteCleaner.clean(pasted) == "\"Hello,\" she said's fine.\n\nNext para ...", "paste cleanup", PasteCleaner.clean(pasted).debugDescription)

        // Markdown
        let md = """
        ---
        title: Demo
        ---
        # Intro heading

        Hello **world**, this is _Halo_ and `code` with a [link](https://x.y) ![img](a.png).

        - first point
        1. second point
        > quoted line

        ```swift
        let x = 1
        ```
        ***
        <!-- hidden --> Done~~ok~~ <b>bold</b>
        """
        let stripped = MarkdownStripper.strip(md)
        check(stripped == "Intro heading\n\nHello world, this is Halo and code with a link .\n\nfirst point\nsecond point\nquoted line\n\nDone ok bold" ||
              stripped == "Intro heading\n\nHello world, this is Halo and code with a link .\n\nfirst point\nsecond point\nquoted line\n\nDoneok bold",
              "markdown strip", stripped.debugDescription)
        check(!stripped.contains("let x"), "markdown drops code fences")

        // Slide deck formatting; tokenizer must skip [Slide N] lines.
        let deck = SlideDeck.script(fromNotes: ["Welcome everyone.", "", "Thanks\u{2019} for coming."])
        check(deck == "[Slide 1]\nWelcome everyone.\n\n[Slide 2]\n\n[Slide 3]\nThanks' for coming.", "deck script", deck.debugDescription)
        check(TextNormalizer.tokenize(deck).map(\.normalized) == ["welcome", "everyone", "thanks", "for", "coming"], "deck tokenizes without slide markers")
        check(SlideDeck.deckTitle("Pitch.key") == "Pitch", "deck title strips extension")

        // PDF unwrap
        check(PDFText.unwrap("This is a hard\nwrapped para-\ngraph that goes on.") == "This is a hard wrapped paragraph that goes on.", "pdf unwrap")

        // PPTX pieces
        check(PPTXParser.resolve("../notesSlides/notesSlide2.xml", relativeTo: "ppt/slides") == "ppt/notesSlides/notesSlide2.xml", "rels resolve")
        check(PPTXParser.resolve("slides/slide1.xml", relativeTo: "ppt") == "ppt/slides/slide1.xml", "rels resolve 2")
        let notes = PPTXParser.notesText(fromNotesSlideXML: Data(Fixtures.notesSlide("Say hi &amp; smile.", "Then demo.").utf8))
        check(notes == "Say hi & smile.\nThen demo.", "notes body placeholder only", notes.debugDescription)

        // End-to-end .pptx (slide order differs from file numbering; slide 2 has no notes → slide text)
        if let url = Fixtures.makePPTX() {
            do {
                let texts = try PPTXParser.slideTexts(fileURL: url)
                check(texts == ["First slide notes.", "Second slide title\nBullet text", "Third notes."], "pptx end-to-end", "\(texts)")
                let imp = try await ScriptImporter.importFile(url)
                check(imp.body.hasPrefix("[Slide 1]\nFirst slide notes.\n\n[Slide 2]\nSecond slide title"), "pptx import", imp.body.debugDescription)
            } catch { check(false, "pptx end-to-end", "\(error)") }
        } else { check(false, "pptx fixture (zip)") }

        // Attributed document formats round-trip through AppKit writers.
        let sample = NSAttributedString(string: "Hello from a \u{201C}document\u{201D}.\n\nSecond paragraph.")
        for (ext, type) in [("docx", NSAttributedString.DocumentType.officeOpenXML), ("rtf", .rtf), ("html", .html), ("odt", .openDocument)] {
            let url = Fixtures.dir.appendingPathComponent("sample.\(ext)")
            do {
                let data = try sample.data(from: NSRange(location: 0, length: sample.length), documentAttributes: [.documentType: type])
                try data.write(to: url)
                let r = try await ScriptImporter.importFile(url)
                check(r.body == "Hello from a \"document\".\n\nSecond paragraph.", "\(ext) import", r.body.debugDescription)
            } catch { check(false, "\(ext) import", "\(error)") }
        }

        // Text PDF
        if let url = Fixtures.makePDF("Halo reads PDF text. It keeps working.") {
            let r = try? await ScriptImporter.importFile(url)
            check(r?.body == "Halo reads PDF text. It keeps working.", "pdf import", String(describing: r?.body))
        }

        // Markdown + txt files
        let mdURL = Fixtures.dir.appendingPathComponent("talk.md")
        try? "# Talk\n\nHi **there**.".write(to: mdURL, atomically: true, encoding: .utf8)
        let mdr = try? await ScriptImporter.importFile(mdURL)
        check(mdr == .init(title: "talk", body: "Talk\n\nHi there."), "md import", String(describing: mdr))

        // Hotkeys
        check(HotkeyStore.defaults.count == HotkeyAction.allCases.count, "every action has a default hotkey")
        check(HotkeyStore.defaults[.startStop]?.display == "⌃⌥⌘P", "start/stop default", HotkeyStore.defaults[.startStop]?.display ?? "")
        check(Set(HotkeyStore.defaults.values.map { "\($0.keyCode)-\($0.modifiers)" }).count == HotkeyStore.defaults.count, "no duplicate default hotkeys")

        // Live slide scripts compile against PowerPoint's dictionary when it's installed (Keynote likewise).
        for app in SlideApp.allCases where app.isInstalled {
            for (name, src) in [("current", SlideScripts.currentSlideSource(app)), ("notes", SlideScripts.currentNotesSource(app)),
                                ("deck", SlideScripts.deckNotesSource(app))] {
                var err: NSDictionary?
                let timed = AppleScriptRunner.withTimeout(src, seconds: AppleScriptRunner.pollTimeout) // as run
                let ok = NSAppleScript(source: timed)?.compileAndReturnError(&err) ?? false
                check(ok, "\(app.name) \(name) script compiles", String(describing: err))
            }
        }

        print("Integration checks: \(passed) passed, \(failures) failed")
        return failures
    }
}

private enum Fixtures {
    static let dir: URL = {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("halo-checks-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    static let ns = #"xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships""#

    static func notesSlide(_ paras: String...) -> String {
        let ps = paras.map { "<a:p><a:r><a:t>\($0)</a:t></a:r></a:p>" }.joined()
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:notes \(ns)><p:cSld><p:spTree>
        <p:sp><p:nvSpPr><p:cNvPr id="2" name="Slide Image"/><p:cNvSpPr/><p:nvPr><p:ph type="sldImg"/></p:nvPr></p:nvSpPr></p:sp>
        <p:sp><p:nvSpPr><p:cNvPr id="3" name="Notes"/><p:cNvSpPr/><p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr><p:txBody>\(ps)</p:txBody></p:sp>
        <p:sp><p:nvSpPr><p:cNvPr id="4" name="Num"/><p:cNvSpPr/><p:nvPr><p:ph type="sldNum" idx="5"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>7</a:t></a:r></a:p></p:txBody></p:sp>
        </p:spTree></p:cSld></p:notes>
        """
    }

    static func slide(_ paras: String...) -> String {
        let ps = paras.map { "<p:sp><p:txBody><a:p><a:r><a:t>\($0)</a:t></a:r></a:p></p:txBody></p:sp>" }.joined()
        return #"<?xml version="1.0" encoding="UTF-8"?><p:sld \#(ns)><p:cSld><p:spTree>\#(ps)</p:spTree></p:cSld></p:sld>"#
    }

    static func rels(_ items: [(String, String, String)]) -> String {
        let r = items.map { #"<Relationship Id="\#($0.0)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/\#($0.1)" Target="\#($0.2)"/>"# }.joined()
        return #"<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\#(r)</Relationships>"#
    }

    /// A minimal deck: presentation order is slide3, slide1, slide2 on disk (to test ordering).
    static func makePPTX() -> URL? {
        let root = dir.appendingPathComponent("deck-src")
        let files: [String: String] = [
            "[Content_Types].xml": #"<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"/>"#,
            "ppt/presentation.xml": #"<?xml version="1.0"?><p:presentation \#(ns)><p:sldIdLst><p:sldId id="256" r:id="rId7"/><p:sldId id="257" r:id="rId5"/><p:sldId id="258" r:id="rId6"/></p:sldIdLst></p:presentation>"#,
            "ppt/_rels/presentation.xml.rels": rels([("rId5", "slide", "slides/slide1.xml"), ("rId6", "slide", "slides/slide2.xml"),
                                                     ("rId7", "slide", "slides/slide3.xml"), ("rId1", "slideMaster", "slideMasters/slideMaster1.xml")]),
            "ppt/slides/slide3.xml": slide("Opening"),
            "ppt/slides/_rels/slide3.xml.rels": rels([("rId2", "notesSlide", "../notesSlides/notesSlide9.xml")]),
            "ppt/notesSlides/notesSlide9.xml": notesSlide("First slide notes."),
            "ppt/slides/slide1.xml": slide("Second slide title", "Bullet text"),
            "ppt/slides/slide2.xml": slide("Third title"),
            "ppt/slides/_rels/slide2.xml.rels": rels([("rId2", "notesSlide", "../notesSlides/notesSlide1.xml")]),
            "ppt/notesSlides/notesSlide1.xml": notesSlide("Third notes."),
        ]
        do {
            for (path, text) in files {
                let u = root.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try text.write(to: u, atomically: true, encoding: .utf8)
            }
            let out = dir.appendingPathComponent("deck.pptx")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            p.currentDirectoryURL = root
            p.arguments = ["-q", "-r", out.path, "."]
            try p.run(); p.waitUntilExit()
            return p.terminationStatus == 0 ? out : nil
        } catch { return nil }
    }

    static func makePDF(_ text: String) -> URL? {
        let url = dir.appendingPathComponent("sample.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return nil }
        ctx.beginPDFPage(nil)
        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 14)])
            .draw(in: CGRect(x: 72, y: 600, width: 468, height: 100))
        NSGraphicsContext.restoreGraphicsState()
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }
}
