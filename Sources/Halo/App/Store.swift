import Foundation
import HaloCore

/// Local-only persistence. No accounts, no cloud. Scripts live in ~/Library/Application Support/Halo.
struct Store {
    let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Halo", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private var docsURL: URL { dir.appendingPathComponent("scripts.json") }
    private var settingsURL: URL { dir.appendingPathComponent("settings.json") }

    func loadDocuments() -> [ScriptDocument] {
        guard let data = try? Data(contentsOf: docsURL),
              let docs = try? JSONDecoder.halo.decode([ScriptDocument].self, from: data), !docs.isEmpty
        else { return [ScriptDocument.welcome] }
        return docs
    }

    func save(_ docs: [ScriptDocument]) {
        guard let data = try? JSONEncoder.halo.encode(docs) else { return }
        // Keep one backup so an update can never lose scripts.
        if FileManager.default.fileExists(atPath: docsURL.path) {
            let backup = dir.appendingPathComponent("scripts.backup.json")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.copyItem(at: docsURL, to: backup)
        }
        try? data.write(to: docsURL, options: .atomic)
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
