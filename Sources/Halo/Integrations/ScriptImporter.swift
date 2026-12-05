import AppKit
import PDFKit
import UniformTypeIdentifiers
import HaloCore

/// Turns files of many kinds into plain script text.
enum ScriptImporter {
    struct Imported: Equatable {
        var title: String
        var body: String
    }

    enum ImportError: LocalizedError {
        case unsupported(String), unreadable(String), empty(String), tooLarge(String)
        var errorDescription: String? {
            switch self {
            case .unsupported(let ext): return "Halo can't import .\(ext) files yet."
            case .unreadable(let why): return why
            case .empty(let name): return "\(name) doesn't contain any text Halo can read."
            case .tooLarge(let name): return "\(name) is too long for a script. Halo imports up to about 5 MB of text."
            }
        }
    }

    static let supportedExtensions = ["txt", "text", "md", "markdown", "rtf", "rtfd", "docx", "doc", "odt",
                                      "html", "htm", "pdf", "pptx", "key"]

    static var allowedContentTypes: [UTType] {
        supportedExtensions.compactMap { UTType(filenameExtension: $0) }
    }

    /// Most text a script may import (UTF-8 bytes); bigger files would stall the editor and the follower.
    static let maxTextBytes = 5_000_000

    /// Import a file. Plain text, Markdown, PDF and PowerPoint are parsed off the main actor; the attributed
    /// document readers stay on it (HTML import needs it); Keynote via AppleScript.
    @MainActor
    static func importFile(_ url: URL) async throws -> Imported {
        let ext = url.pathExtension.lowercased()
        let title = url.deletingPathExtension().lastPathComponent
        let name = url.lastPathComponent
        if ["txt", "text", "md", "markdown", "html", "htm"].contains(ext),
           let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > maxTextBytes {
            throw ImportError.tooLarge(name)
        }
        let raw: String
        switch ext {
        case "txt", "text", "md", "markdown", "pdf", "pptx":
            raw = try await Task.detached(priority: .userInitiated) { try readOffMain(url, ext: ext) }.value
        case "rtf", "rtfd", "docx", "doc", "odt", "html", "htm":
            raw = try readAttributed(url, ext: ext)
        case "key":
            let items = try await AppleScriptRunner.shared.run(SlideScripts.keynoteFileNotesSource(path: url.path),
                                                                app: .keynote, cache: false, launch: true).stringItems
            raw = SlideDeck.script(fromNotes: Array(items.dropFirst()))
        default:
            throw ImportError.unsupported(ext)
        }
        if raw.utf8.count > maxTextBytes { throw ImportError.tooLarge(name) }
        let body = await Task.detached(priority: .userInitiated) { PasteCleaner.clean(raw) }.value
        let spoken = body.components(separatedBy: .newlines)
            .filter { let t = $0.trimmingCharacters(in: .whitespaces); return !(t.hasPrefix("[") && t.hasSuffix("]")) }
            .joined()
        if spoken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !body.contains("[Slide") {
            throw ImportError.empty(url.lastPathComponent)
        }
        return Imported(title: title, body: body)
    }

    /// The readers that don't need the main actor.
    private static func readOffMain(_ url: URL, ext: String) throws -> String {
        switch ext {
        case "md", "markdown":
            return MarkdownStripper.strip(try readPlainText(url))
        case "pdf":
            guard let pdf = PDFDocument(url: url) else { throw ImportError.unreadable("Couldn't open \(url.lastPathComponent).") }
            var pages: [String] = []
            var bytes = 0
            for i in 0..<pdf.pageCount {
                guard let text = pdf.page(at: i)?.string else { continue }
                bytes += text.utf8.count
                if bytes > maxTextBytes { throw ImportError.tooLarge(url.lastPathComponent) }
                pages.append(text)
            }
            return PDFText.unwrap(pages.joined(separator: "\n\n"))
        case "pptx":
            return SlideDeck.script(fromNotes: try PPTXParser.slideTexts(fileURL: url))
        default:
            return try readPlainText(url)
        }
    }

    /// Import and add as a new script (selected in the editor).
    @MainActor
    static func importAsNewScript(_ url: URL) async {
        do {
            let r = try await importFile(url)
            AppModel.shared.newDocument(title: r.title, body: r.body)
        } catch {
            IntegrationUI.alert("Couldn't import \(url.lastPathComponent)", error.localizedDescription)
        }
    }

    static func readPlainText(_ url: URL) throws -> String {
        var enc = String.Encoding.utf8
        if let s = try? String(contentsOf: url, usedEncoding: &enc) { return s }
        if let s = try? String(contentsOf: url, encoding: .utf8) { return s }
        if let s = try? String(contentsOf: url, encoding: .windowsCP1252) { return s }
        throw ImportError.unreadable("Couldn't read \(url.lastPathComponent) as text.")
    }

    @MainActor
    static func readAttributed(_ url: URL, ext: String) throws -> String {
        let type: NSAttributedString.DocumentType
        switch ext {
        case "rtf": type = .rtf
        case "rtfd": type = .rtfd
        case "docx": type = .officeOpenXML
        case "doc": type = .docFormat
        case "odt": type = .openDocument
        default: type = .html
        }
        do {
            let s = try NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil)
            return s.string
        } catch {
            throw ImportError.unreadable("Couldn't read \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }
}

// MARK: - Paste cleanup

/// Cleans text pasted from the web, Word, Google Docs or PDFs: straight quotes, single spaces, real paragraphs.
enum PasteCleaner {
    static func clean(_ text: String) -> String {
        var s = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let map: [Character: String] = [
            "\u{2018}": "'", "\u{2019}": "'", "\u{201A}": "'", "\u{201B}": "'", "\u{2032}": "'",
            "\u{201C}": "\"", "\u{201D}": "\"", "\u{201E}": "\"", "\u{201F}": "\"", "\u{2033}": "\"",
            "\u{00A0}": " ", "\u{2007}": " ", "\u{202F}": " ", "\u{2009}": " ", "\u{200A}": " ", "\u{3000}": " ",
            "\u{2028}": "\n", "\u{2029}": "\n\n", "\u{000B}": "\n", "\u{000C}": "\n\n", "\t": " ",
            "\u{2026}": "...",
            "\u{00AD}": "", "\u{200B}": "", "\u{200C}": "", "\u{200D}": "", "\u{FEFF}": "", "\u{2060}": "",
            "\u{FFFC}": "",
        ]
        s = String(s.flatMap { map[$0] ?? String($0) })
        // Trim each line and collapse runs of spaces.
        var lines = s.components(separatedBy: "\n").map { line -> String in
            line.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        }
        // Collapse 2+ blank lines into one (paragraph break).
        var out: [String] = []
        for l in lines {
            if l.isEmpty, out.last?.isEmpty ?? true { continue }
            out.append(l)
        }
        while out.last?.isEmpty == true { out.removeLast() }
        lines = out
        return lines.joined(separator: "\n")
    }
}

// MARK: - PDF

enum PDFText {
    /// PDFs hard-wrap every line. Re-join wrapped lines inside a paragraph and fix hyphenated breaks,
    /// keeping a line break after lines that end a sentence and are clearly short (headings, list items).
    static func unwrap(_ text: String) -> String {
        let paragraphs = text.replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n\n")
        return paragraphs.map { para -> String in
            let lines = para.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard lines.count > 1 else { return lines.first ?? "" }
            let typical = lines.map(\.count).sorted()[lines.count / 2]
            var result = ""
            for (i, line) in lines.enumerated() {
                if i == 0 { result = line; continue }
                let prev = lines[i - 1]
                if result.hasSuffix("-"), let f = line.first, f.isLowercase {
                    result.removeLast(); result += line
                } else if prev.count < typical * 6 / 10, let last = prev.last, ".!?:".contains(last) {
                    result += "\n\n" + line
                } else {
                    result += " " + line
                }
            }
            return result
        }
        .joined(separator: "\n\n")
    }
}

// MARK: - Markdown

/// Strips Markdown syntax while keeping the words you'd say.
enum MarkdownStripper {
    static func strip(_ md: String) -> String {
        var out: [String] = []
        var inFence = false
        var inFrontMatter = false
        for (i, rawLine) in md.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").enumerated() {
            var line = rawLine
            let t = line.trimmingCharacters(in: .whitespaces)
            // YAML front matter.
            if i == 0, t == "---" { inFrontMatter = true; continue }
            if inFrontMatter { if t == "---" || t == "..." { inFrontMatter = false }; continue }
            // Code fences are dropped entirely (nobody reads code aloud).
            if t.hasPrefix("```") || t.hasPrefix("~~~") { inFence.toggle(); continue }
            if inFence { continue }
            // Horizontal rules → paragraph break.
            if t.count >= 3, Set(t.replacingOccurrences(of: " ", with: "")).count == 1, ["-", "*", "_"].contains(t.first!) {
                out.append(""); continue
            }
            // Table separator rows.
            if t.hasPrefix("|"), t.allSatisfy({ "|-: ".contains($0) }) { continue }
            line = t
            // Headings, blockquotes, list markers, task boxes.
            line = replace(line, #"^#{1,6}\s+"#, "")
            line = replace(line, #"\s+#+\s*$"#, "")
            line = replace(line, #"^(>\s?)+"#, "")
            line = replace(line, #"^([-*+]|\d+[.)])\s+(\[[ xX]\]\s+)?"#, "")
            // Tables: cells → comma-free spaced text.
            if line.hasPrefix("|") { line = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " — ") }
            // Inline: images, links, autolinks, footnote refs, HTML tags/comments.
            line = replace(line, #"!\[([^\]]*)\]\([^)]*\)"#, "")
            line = replace(line, #"\[([^\]]+)\]\([^)]*\)"#, "$1")
            line = replace(line, #"\[([^\]]+)\]\[[^\]]*\]"#, "$1")
            line = replace(line, #"^\[[^\]]+\]:\s+\S+.*$"#, "")
            line = replace(line, #"\[\^[^\]]+\]"#, "")
            line = replace(line, #"<!--.*?-->"#, "")
            line = replace(line, #"<(https?://[^>]+)>"#, "$1")
            line = replace(line, #"</?[a-zA-Z][^>]*>"#, "")
            // Emphasis / code / strikethrough.
            line = replace(line, #"(\*\*|__)(.+?)\1"#, "$2")
            line = replace(line, #"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])"#, "$1")
            line = replace(line, #"(?<![\w_])_(?!\s)(.+?)(?<!\s)_(?![\w_])"#, "$1")
            line = replace(line, #"~~(.+?)~~"#, "$1")
            line = replace(line, #"`([^`]*)`"#, "$1")
            // Hard-break backslash at end of line.
            line = replace(line, #"\\$"#, "")
            line = line.replacingOccurrences(of: "\\*", with: "*").replacingOccurrences(of: "\\_", with: "_")
                .replacingOccurrences(of: "\\#", with: "#")
            out.append(line.trimmingCharacters(in: .whitespaces))
        }
        return PasteCleaner.clean(out.joined(separator: "\n"))
    }

    private static func replace(_ s: String, _ pattern: String, _ template: String) -> String {
        s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }
}

// MARK: - PPTX

/// Reads a .pptx (a zip of XML) without PowerPoint: speaker notes in slide order, slide text as a fallback.
enum PPTXParser {
    /// One string per slide: that slide's speaker notes, or its on-slide text if it has no notes.
    static func slideTexts(fileURL: URL) throws -> [String] {
        let zip = ZipReader(url: fileURL)
        let entries = try zip.list()
        guard let pres = try? zip.read("ppt/presentation.xml"),
              let presRels = try? zip.read("ppt/_rels/presentation.xml.rels") else {
            throw ScriptImporter.ImportError.unreadable("\(fileURL.lastPathComponent) isn't a valid PowerPoint file.")
        }
        var slides = slideOrder(presentationXML: pres, relsXML: presRels)
        if slides.isEmpty { // Fallback: numeric order of slide files.
            slides = entries.filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
                .sorted { number(in: $0) < number(in: $1) }
        }
        return slides.map { slidePath -> String in
            let dir = (slidePath as NSString).deletingLastPathComponent
            let file = (slidePath as NSString).lastPathComponent
            var notes = ""
            if let rels = try? zip.read("\(dir)/_rels/\(file).rels"),
               let target = relationships(rels).first(where: { $0.type.hasSuffix("/notesSlide") })?.target,
               let xml = try? zip.read(resolve(target, relativeTo: dir)) {
                notes = notesText(fromNotesSlideXML: xml)
            }
            if !notes.isEmpty { return notes }
            guard let slideXML = try? zip.read(slidePath) else { return "" }
            return shapes(in: slideXML).flatMap(\.paragraphs).joined(separator: "\n")
        }
    }

    /// Ordered slide part paths (e.g. "ppt/slides/slide3.xml") from presentation.xml's sldIdLst.
    static func slideOrder(presentationXML: Data, relsXML: Data) -> [String] {
        let rels = Dictionary(relationships(relsXML).map { ($0.id, $0.target) }, uniquingKeysWith: { a, _ in a })
        let ids = XMLCollector.collect(presentationXML) { name, attrs in
            name == "p:sldId" ? attrs["r:id"] : nil
        }
        return ids.compactMap { rels[$0] }.map { resolve($0, relativeTo: "ppt") }
    }

    /// Text of the notes body placeholder(s) in a notesSlide part. Skips slide image, slide number, header/footer/date.
    static func notesText(fromNotesSlideXML xml: Data) -> String {
        let all = shapes(in: xml)
        let body = all.filter { $0.placeholderType == "body" }
        let chosen = body.isEmpty
            ? all.filter { !["sldNum", "sldImg", "hdr", "ftr", "dt"].contains($0.placeholderType ?? "") }
            : body
        return chosen.flatMap(\.paragraphs).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    struct Shape { var placeholderType: String?; var paragraphs: [String] }

    /// Shapes (`p:sp`) with their placeholder type and paragraph texts (`a:p` → joined `a:t` runs).
    static func shapes(in xml: Data) -> [Shape] {
        let d = ShapeParserDelegate()
        let p = XMLParser(data: xml)
        p.delegate = d
        p.parse()
        return d.shapes
    }

    struct Relationship { var id: String; var type: String; var target: String }

    static func relationships(_ xml: Data) -> [Relationship] {
        var out: [Relationship] = []
        _ = XMLCollector.collect(xml) { name, a -> String? in
            if name == "Relationship", let id = a["Id"], let t = a["Target"] {
                out.append(Relationship(id: id, type: a["Type"] ?? "", target: t))
            }
            return nil
        }
        return out
    }

    /// Resolve a relationship target ("../notesSlides/notesSlide1.xml", "slides/slide1.xml", "/ppt/…") against a dir.
    static func resolve(_ target: String, relativeTo dir: String) -> String {
        if target.hasPrefix("/") { return String(target.dropFirst()) }
        var parts = dir.split(separator: "/").map(String.init)
        for comp in target.split(separator: "/") {
            if comp == ".." { if !parts.isEmpty { parts.removeLast() } } else if comp != "." { parts.append(String(comp)) }
        }
        return parts.joined(separator: "/")
    }

    private static func number(in path: String) -> Int {
        Int(path.filter(\.isNumber)) ?? 0
    }
}

private final class ShapeParserDelegate: NSObject, XMLParserDelegate {
    var shapes: [PPTXParser.Shape] = []
    private var depth = 0 // nesting of p:sp (group shapes can nest)
    private var current: PPTXParser.Shape?
    private var para: String?
    private var inText = false

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        switch name {
        case "p:sp":
            if current == nil { current = PPTXParser.Shape(placeholderType: nil, paragraphs: []) }
            depth += 1
        case "p:ph":
            // A placeholder with no type is a body/object placeholder (ECMA-376 default "obj"); notes bodies use type="body".
            current?.placeholderType = attributes["type"] ?? "obj"
        case "a:p": para = ""
        case "a:t": inText = true
        case "a:br": para? += " "
        case "a:tab": para? += " "
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { para? += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "a:t": inText = false
        case "a:p":
            if let p = para?.trimmingCharacters(in: .whitespaces), !p.isEmpty { current?.paragraphs.append(p) }
            para = nil
        case "p:sp":
            depth -= 1
            if depth == 0, let c = current { shapes.append(c); current = nil }
        default: break
        }
    }
}

/// Collects values from element start tags with a closure. Tiny convenience over XMLParser.
private final class XMLCollector: NSObject, XMLParserDelegate {
    private let pick: (String, [String: String]) -> String?
    private var values: [String] = []
    private init(_ pick: @escaping (String, [String: String]) -> String?) { self.pick = pick }

    static func collect(_ xml: Data, _ pick: @escaping (String, [String: String]) -> String?) -> [String] {
        let c = XMLCollector(pick)
        let p = XMLParser(data: xml)
        p.delegate = c
        p.parse()
        return c.values
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if let v = pick(name, attributes) { values.append(v) }
    }
}

/// Reads zip entries with the system `/usr/bin/unzip` (always present on macOS).
struct ZipReader {
    let url: URL

    func list() throws -> [String] {
        String(decoding: try unzip(["-Z1", url.path]), as: UTF8.self)
            .split(separator: "\n").map(String.init)
    }

    func read(_ entry: String) throws -> Data {
        let d = try unzip(["-p", url.path, entry])
        if d.isEmpty { throw ScriptImporter.ImportError.unreadable("Missing \(entry)") }
        return d
    }

    private func unzip(_ args: [String]) throws -> Data {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 || p.terminationStatus == 1 else {
            throw ScriptImporter.ImportError.unreadable("Couldn't open \(url.lastPathComponent) (unzip status \(p.terminationStatus)).")
        }
        return data
    }
}
