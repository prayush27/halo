import AppKit
import Combine
import HaloCore

/// AppleScript for each presentation app. Scripts address apps by bundle id and are only run while the app is open.
enum SlideScripts {
    /// Returns the playing slide number, or 0 when no slideshow is running.
    static func currentSlideSource(_ app: SlideApp) -> String {
        switch app {
        case .keynote:
            return """
            tell application id "com.apple.iWork.Keynote"
                if not playing then return 0
                if (count of documents) is 0 then return 0
                return slide number of current slide of front document
            end tell
            """
        case .powerpoint:
            return """
            tell application id "com.microsoft.Powerpoint"
                if (count of slide show windows) is 0 then return 0
                return slide index of slide of slideshow view of slide show window 1
            end tell
            """
        }
    }

    /// Returns {deck name, notes of the playing slide}.
    static func currentNotesSource(_ app: SlideApp) -> String {
        switch app {
        case .keynote:
            return """
            tell application id "com.apple.iWork.Keynote"
                set d to front document
                return {name of d, (presenter notes of current slide of d) as text}
            end tell
            """
        case .powerpoint:
            return """
            tell application id "com.microsoft.Powerpoint"
                set w to slide show window 1
                set s to slide of slideshow view of w
                return {name of presentation of w, my notesOf(s)}
            end tell
            \(powerPointNotesHandler)
            """
        }
    }

    /// Returns {deck name, notes of slide 1, notes of slide 2, …} for the front/active deck.
    static func deckNotesSource(_ app: SlideApp) -> String {
        switch app {
        case .keynote:
            return """
            tell application id "com.apple.iWork.Keynote"
                if (count of documents) is 0 then error "Open a presentation in Keynote first." number 1001
                set d to front document
                set haloOut to {name of d}
                repeat with s in slides of d
                    set end of haloOut to (presenter notes of s) as text
                end repeat
                return haloOut
            end tell
            """
        case .powerpoint:
            return """
            tell application id "com.microsoft.Powerpoint"
                if (count of presentations) is 0 then error "Open a presentation in PowerPoint first." number 1001
                set p to active presentation
                set haloOut to {name of p}
                repeat with i from 1 to (count of slides of p)
                    set end of haloOut to my notesOf(slide i of p)
                end repeat
                return haloOut
            end tell
            \(powerPointNotesHandler)
            """
        }
    }

    /// Opens a .key file in Keynote and returns its notes like `deckNotesSource`.
    static func keynoteFileNotesSource(path: String) -> String {
        let escaped = path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return """
        tell application id "com.apple.iWork.Keynote"
            set d to open (POSIX file "\(escaped)")
            set haloOut to {name of d}
            repeat with s in slides of d
                set end of haloOut to (presenter notes of s) as text
            end repeat
            return haloOut
        end tell
        """
    }

    /// PowerPoint keeps notes in the body placeholder of each slide's notes page (usually placeholder 2).
    static let powerPointNotesHandler = """
    on notesOf(s)
        tell application id "com.microsoft.Powerpoint"
            try
                repeat with ph in (place holders of notes page of s)
                    if placeholder type of ph is placeholder type body placeholder then
                        return content of text range of text frame of ph
                    end if
                end repeat
            end try
            try
                return content of text range of text frame of place holder 2 of notes page of s
            end try
        end tell
        return ""
    end notesOf
    """
}

/// Pure helpers for turning slide notes into a Halo script.
enum SlideDeck {
    /// Whole-deck script: `[Slide N]` stage-direction lines (skipped by the tracker) between each slide's notes.
    static func script(fromNotes notes: [String]) -> String {
        notes.enumerated().map { i, n in
            let body = PasteCleaner.clean(n)
            return body.isEmpty ? "[Slide \(i + 1)]" : "[Slide \(i + 1)]\n\(body)"
        }
        .joined(separator: "\n\n")
    }

    /// Body for the prompter when following a live slide.
    static func liveBody(notes: String, slide: Int) -> String {
        let body = PasteCleaner.clean(notes)
        return body.isEmpty ? "[Slide \(slide) — no presenter notes]" : body
    }

    static func deckTitle(_ name: String) -> String {
        for ext in [".key", ".pptx", ".ppt"] where name.lowercased().hasSuffix(ext) { return String(name.dropLast(ext.count)) }
        return name
    }
}

/// "Follow my slides": watches Keynote / PowerPoint and swaps the prompter to the current slide's presenter notes.
@MainActor
final class SlideSync: ObservableObject {
    static let shared = SlideSync()

    @Published private(set) var isFollowing = false
    @Published private(set) var status = "Off"
    @Published private(set) var activeApp: SlideApp?
    @Published private(set) var currentSlide: Int?

    private var task: Task<Void, Never>?
    private var lastKey: String?
    private let interval: Duration = .milliseconds(250)

    func toggle() { isFollowing ? stop() : start() }

    func start() {
        guard !isFollowing else { return }
        isFollowing = true
        lastKey = nil
        status = "Waiting for a Keynote or PowerPoint slideshow…"
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let pause = await self.poll()
                try? await Task.sleep(for: pause)
            }
        }
    }

    func stop() {
        task?.cancel(); task = nil
        isFollowing = false
        activeApp = nil; currentSlide = nil; lastKey = nil
        status = "Off"
    }

    /// One poll. Returns how long to wait before the next.
    private func poll() async -> Duration {
        let running = SlideApp.allCases.filter(\.isRunning)
        if running.isEmpty {
            setIdle("Waiting — open Keynote or PowerPoint and play your slideshow")
            return .seconds(1)
        }
        for app in running {
            do {
                let n = Int(try await AppleScriptRunner.shared.run(SlideScripts.currentSlideSource(app), app: app).int32Value)
                guard isFollowing else { return interval }
                guard n > 0 else { continue }
                let key = "\(app.rawValue)#\(n)"
                if key != lastKey {
                    let out = try await AppleScriptRunner.shared.run(SlideScripts.currentNotesSource(app), app: app).stringItems
                    guard isFollowing else { return interval }
                    let deck = SlideDeck.deckTitle(out.first ?? app.name)
                    AppModel.shared.loadLive(body: SlideDeck.liveBody(notes: out.count > 1 ? out[1] : "", slide: n),
                                             title: "\(deck) — slide \(n)", mode: .script)
                    lastKey = key
                }
                activeApp = app; currentSlide = n
                status = "Following \(app.name) — slide \(n)"
                return interval
            } catch AutomationError.permissionDenied(let name) {
                stop()
                status = AutomationError.permissionDenied(name).errorDescription ?? "Permission denied"
                AppModel.shared.statusMessage = status
                return interval
            } catch {
                // Transient (app busy, no document, slideshow ending) — try the next app / next tick.
                continue
            }
        }
        setIdle("Waiting — start the slideshow in \(running.map(\.name).joined(separator: " or "))")
        return .milliseconds(500)
    }

    private func setIdle(_ text: String) {
        activeApp = nil; currentSlide = nil
        if status != text { status = text }
    }

    // MARK: Whole-deck import

    /// Import every slide's notes from the open Keynote/PowerPoint deck as a new script.
    func importOpenDeck(from app: SlideApp) async {
        do {
            let items = try await AppleScriptRunner.shared.run(SlideScripts.deckNotesSource(app), app: app, cache: false).stringItems
            guard let name = items.first else { throw AutomationError.script("No slides found.", code: 0) }
            AppModel.shared.newDocument(title: SlideDeck.deckTitle(name), body: SlideDeck.script(fromNotes: Array(items.dropFirst())))
        } catch {
            AppModel.shared.statusMessage = error.localizedDescription
            IntegrationUI.alert("Couldn't import from \(app.name)", error.localizedDescription)
        }
    }
}
