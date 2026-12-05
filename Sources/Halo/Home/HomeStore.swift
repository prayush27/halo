import AppKit
import Combine
import CoreAudio
import SwiftUI
import HaloCore

/// What Home shows, derived from `AppModel` but published only when Home-relevant things change (Home must
/// not re-render 30 times a second while the prompter is live, or on every keystroke in the editor).
@MainActor
final class HomeStore: ObservableObject {
    static let shared = HomeStore()

    enum Sort: String, CaseIterable { case recent, name
        var label: String { self == .recent ? "Recent" : "Name" }
    }

    @Published private(set) var docs: [ScriptDocument] = []
    @Published private(set) var isLive = false
    @Published private(set) var liveID: UUID?
    /// `AppModel.selectedID`, mirrored so Home doesn't observe the whole model (it ticks while live).
    @Published private(set) var selectedID: UUID?
    @Published private(set) var hideFromShare = true
    @Published private(set) var slideApp: SlideApp?
    @Published private(set) var micName: String?
    @Published var sort: Sort { didSet { UserDefaults.standard.set(sort.rawValue, forKey: "halo.home.sort") } }

    /// While true (editor showing), library changes are held back and applied when Home comes back.
    var frozen = false { didSet { if !frozen { pullDocs() } } }

    private var cancellables: Set<AnyCancellable> = []
    private var summaries: [UUID: (stamp: Date, body: String, s: ScriptSummary)] = [:]

    private init() {
        sort = Sort(rawValue: UserDefaults.standard.string(forKey: "halo.home.sort") ?? "") ?? .recent
        let m = AppModel.shared
        docs = m.documents
        m.$documents.sink { [weak self] d in
            guard let self, !self.frozen else { return }
            // Coalesce bursts (imports of several files) into one update.
            DispatchQueue.main.async { if !self.frozen { self.pullDocs() } }
            _ = d
        }.store(in: &cancellables)
        selectedID = m.selectedID
        m.$selectedID.removeDuplicates().sink { [weak self] id in self?.selectedID = id }.store(in: &cancellables)
        m.$isLive.removeDuplicates().sink { [weak self] v in
            self?.isLive = v
            DispatchQueue.main.async { self?.liveID = AppModel.shared.isLive ? AppModel.shared.liveDocument?.id : nil }
        }.store(in: &cancellables)
        m.$settings.map(\.hideFromScreenShare).removeDuplicates().sink { [weak self] in self?.hideFromShare = $0 }
            .store(in: &cancellables)

        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            ws.publisher(for: n).sink { [weak self] _ in MainActor.assumeIsolated { self?.refreshSlides() } }
                .store(in: &cancellables)
        }
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.refreshMic(); self?.refreshSlides() } }
            .store(in: &cancellables)
        refreshSlides()
        refreshMic()
    }

    private func pullDocs() {
        let d = AppModel.shared.documents
        if d != docs { docs = d }
    }

    /// For snapshots: show these documents without touching the library.
    func overrideForSnapshot(docs d: [ScriptDocument], slideApp app: SlideApp?, mic: String?) {
        pinned = true; docs = d; slideApp = app; micName = mic
    }

    /// For snapshots: show Home as if `id` were live (nil: not live), without starting a session.
    func overrideLiveForSnapshot(_ id: UUID?) {
        isLive = id != nil; liveID = id
    }

    private var pinned = false

    func refreshSlides() {
        guard !pinned else { return }
        let app = SlideApp.allCases.first { $0.isRunning }
        if app != slideApp { slideApp = app }
    }

    func refreshMic() {
        guard !pinned else { return }
        let n = Self.defaultInputName()
        if n != micName { micName = n }
    }

    // MARK: Derived

    var sortedDocs: [ScriptDocument] {
        switch sort {
        case .recent: docs.sorted { $0.updatedAt > $1.updatedAt }
        case .name: docs.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    /// "Continue": the script you were reading last, unless you finished it; otherwise the most recently
    /// edited script with something in it.
    var continueDoc: ScriptDocument? {
        let progress = ReadingProgress.shared
        let candidates = docs.filter { !summary($0).isEmpty }
        func last(_ d: ScriptDocument) -> Date {
            max(d.updatedAt, progress[d.id]?.at ?? .distantPast)
        }
        let unfinished = candidates.filter { !(progress[$0.id]?.finished ?? false) }
        return (unfinished.isEmpty ? candidates : unfinished).max { last($0) < last($1) }
    }

    func summary(_ d: ScriptDocument) -> ScriptSummary {
        if let c = summaries[d.id], c.stamp == d.updatedAt, c.body == d.body { return c.s.retitled(d.title) }
        let s = ScriptSummary(d, wpm: AppModel.shared.deskWPM)
        summaries[d.id] = (d.updatedAt, d.body, s)
        return s
    }

    /// Name of the default input device, straight from Core Audio (no microphone permission needed).
    static func defaultInputName() -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr,
              id != 0 else { return nil }
        var nameAddr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                  mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var nsize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &nameAddr, 0, nil, &nsize, &name) == noErr, let n = name else { return nil }
        return n.takeRetainedValue() as String
    }
}

// MARK: - One script, summarised

/// Everything Home needs to draw a script: numbers, thumbnail lines, and its paragraphs with ranges (to
/// find the paragraph you left off in).
struct ScriptSummary {
    let id: UUID
    var title: String
    let mode: PromptMode
    let words: [ScriptWord]
    let points: [String]
    let seconds: TimeInterval
    /// Non-empty paragraphs (script) with their UTF-16 ranges in the body.
    let paragraphs: [(text: String, range: NSRange)]

    init(_ d: ScriptDocument, wpm: Double) {
        id = d.id; title = d.title; mode = d.mode
        words = TextNormalizer.tokenize(d.body)
        points = d.points
        seconds = Double(words.count) / wpm * 60
        var paras: [(String, NSRange)] = []
        let ns = d.body as NSString
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byParagraphs]) { sub, r, _, _ in
            let t = (sub ?? "").trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { paras.append((t, r)) }
        }
        paragraphs = paras
    }

    func retitled(_ t: String) -> ScriptSummary { var s = self; s.title = t; return s }

    var displayTitle: String { title.isEmpty ? "Untitled" : title }
    var isEmpty: Bool { mode == .points ? points.isEmpty : words.isEmpty }
    var runTime: String { HaloFormat.runTime(seconds) }

    /// First lines for a sheet thumbnail.
    var thumbLines: [String] {
        mode == .points ? Array(points.prefix(5)) : Array(paragraphs.prefix(5).map(\.text))
    }

    /// "2:26 · Yesterday", "6 points · Monday", "Empty · Today".
    func meta(_ date: Date, now: Date = Date()) -> String {
        let lead: String
        if isEmpty { lead = "Empty" }
        else if mode == .points { lead = "\(points.count) point\(points.count == 1 ? "" : "s")" }
        else { lead = runTime }
        return "\(lead) · \(Self.relative(date, now: now))"
    }

    static func relative(_ date: Date, now: Date = Date()) -> String {
        let s = now.timeIntervalSince(date)
        let cal = Calendar.current
        if s < 60 { return "Just now" }
        if s < 3600 { return "\(Int(s / 60)) min ago" }
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        if s < 6 * 86400 { return date.formatted(.dateTime.weekday(.wide)) }
        if cal.component(.year, from: date) == cal.component(.year, from: now) {
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    /// Paragraph that contains word `index` (the one you'd read next).
    func paragraph(ofWord index: Int) -> Int? {
        guard !words.isEmpty, !paragraphs.isEmpty else { return nil }
        let w = words[max(0, min(index, words.count - 1))]
        return paragraphs.firstIndex { NSLocationInRange(w.range.location, $0.range) }
            ?? paragraphs.lastIndex { $0.range.location <= w.range.location }
    }

    /// The hero page: a few paragraphs around where you left off, and which of them to mark.
    func heroLines(leftOffWord: Int?) -> (lines: [String], mark: Int?) {
        if mode == .points { return (Array(points.prefix(6)), nil) }
        guard let w = leftOffWord, w > 0, let p = paragraph(ofWord: w) else {
            return (Array(paragraphs.prefix(5).map(\.text)), nil)
        }
        // Keep the marked paragraph third from the top when there's context above it (like a page you
        // turned to), so a line or two of what you already said leads into it.
        var start = max(0, p - 2)
        // Skip a stage direction at the very top: a page shouldn't start with "[pause]".
        if start < p, paragraphs[start].text.hasPrefix("[") { start += 1 }
        let lines = paragraphs[start..<min(paragraphs.count, start + 5)].map(\.text)
        return (Array(lines), p - start)
    }

    /// The next couple of lines to say, wrapped for the notch preview (~44 characters a line).
    func nextLines(from word: Int, count: Int = 2, width: Int = 42) -> [String] {
        guard mode == .script, !words.isEmpty else { return Array(points.prefix(count)) }
        var lines: [String] = []
        var cur = ""
        var i = max(0, min(word, words.count - 1))
        while i < words.count, lines.count < count {
            let w = words[i].display
            if cur.isEmpty { cur = w }
            else if cur.count + 1 + w.count > width { lines.append(cur); cur = w }
            else { cur += " " + w }
            i += 1
        }
        if !cur.isEmpty, lines.count < count { lines.append(cur) }
        return lines
    }

    /// The first few words of the script, for the launch ("Good morning, everyone.").
    func openingWords(maxChars: Int = 30) -> String {
        if mode == .points { return points.first.map { String($0.prefix(maxChars)) } ?? "" }
        var out = ""
        for w in words {
            if !out.isEmpty, out.count + 1 + w.display.count > maxChars { break }
            out += (out.isEmpty ? "" : " ") + w.display
            if w.endsSentence, out.count > 8 { break }
        }
        return out
    }
}
