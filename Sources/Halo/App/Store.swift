import Foundation
import HaloCore

/// Local-only persistence. No accounts, no cloud. Scripts live in ~/Library/Application Support/Halo.
final class Store {
    let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Halo", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private var docsURL: URL { dir.appendingPathComponent("scripts.json") }
    private var backupURL: URL { dir.appendingPathComponent("scripts.backup.json") }
    private var settingsURL: URL { dir.appendingPathComponent("settings.json") }
    /// False once scripts.json failed to load (fully or partly): the backup must never be refreshed from it.
    private var mayRefreshBackup = true
    /// The backup is refreshed once per launch (first save), from the file as it was at launch.
    private var backupRefreshed = false
    /// Library writes happen here, in order, off the main thread.
    private let writeQueue = DispatchQueue(label: "halo.store.writes", qos: .utility)
    private var pendingSave: DispatchWorkItem?

    /// Loads the library. Unreadable entries are skipped rather than discarding the whole file; if scripts.json
    /// can't be read at all it is moved aside (scripts.corrupt-<timestamp>.json) and the backup is tried.
    func loadDocuments() -> [ScriptDocument] {
        let fm = FileManager.default
        if fm.fileExists(atPath: docsURL.path) {
            let loaded = Self.decodeLossy(docsURL)
            if let loaded, loaded.skipped == 0 { return loaded.docs.isEmpty ? [ScriptDocument.welcome] : loaded.docs }
            mayRefreshBackup = false
            let aside = dir.appendingPathComponent("scripts.corrupt-\(Self.stamp()).json")
            if let loaded, !loaded.docs.isEmpty {
                // Partly readable: keep what loads, and a copy of the original so the skipped scripts aren't lost.
                try? fm.copyItem(at: docsURL, to: aside)
                return loaded.docs
            }
            try? fm.moveItem(at: docsURL, to: aside)
        }
        if let backup = Self.decodeLossy(backupURL), !backup.docs.isEmpty {
            if backup.skipped > 0 { mayRefreshBackup = false }
            return backup.docs
        }
        return [ScriptDocument.welcome]
    }

    /// Saves now: encodes on the caller's thread, writes off-main. Supersedes any pending debounced save.
    func save(_ docs: [ScriptDocument]) {
        pendingSave?.cancel(); pendingSave = nil
        guard let data = try? JSONEncoder.halo.encode(docs) else { return }
        // Keep one backup (the library as it was at launch) so an update can never lose scripts.
        let refreshBackup = mayRefreshBackup && !backupRefreshed
        backupRefreshed = true
        let docsURL = docsURL, backupURL = backupURL
        writeQueue.async {
            let fm = FileManager.default
            if refreshBackup, fm.fileExists(atPath: docsURL.path) {
                try? fm.removeItem(at: backupURL)
                try? fm.copyItem(at: docsURL, to: backupURL)
            }
            try? data.write(to: docsURL, options: .atomic)
        }
    }

    /// Debounced save for typing: a burst of edits becomes one write ~0.8 s after the last.
    func scheduleSave(_ docs: [ScriptDocument]) {
        pendingSave?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.save(docs) }
        pendingSave = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: item)
    }

    /// Writes a pending debounced save now (window close, end of a session).
    func flushPending() { pendingSave?.perform() }

    /// Blocks until queued writes are on disk (app quit).
    func waitForWrites() { writeQueue.sync {} }

    /// Decodes an array of documents element by element. nil if the file is missing or isn't a JSON array.
    private static func decodeLossy(_ url: URL) -> (docs: [ScriptDocument], skipped: Int)? {
        guard let data = try? Data(contentsOf: url),
              let items = try? JSONDecoder.halo.decode([LossyDocument].self, from: data) else { return nil }
        let docs = items.compactMap(\.doc)
        return (docs, items.count - docs.count)
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    func loadSettings() -> HaloSettings {
        guard let data = try? Data(contentsOf: settingsURL),
              let s = try? JSONDecoder.halo.decode(HaloSettings.self, from: data) else { return .default }
        return s
    }

    func save(_ settings: HaloSettings) {
        guard let data = try? JSONEncoder.halo.encode(settings) else { return }
        try? data.write(to: settingsURL, options: .atomic)
    }
}

/// One array element that may fail to decode without failing the whole array.
private struct LossyDocument: Decodable {
    let doc: ScriptDocument?
    init(from decoder: Decoder) throws { doc = try? ScriptDocument(from: decoder) }
}

extension JSONEncoder {
    static let halo: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
}

extension JSONDecoder {
    static let halo: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
