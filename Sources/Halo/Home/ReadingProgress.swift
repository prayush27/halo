import AppKit
import Combine
import HaloCore

/// "Where you left off" for each script: the word index the live session reached when it stopped (or the
/// talking points covered). Watches `AppModel` from outside, so the live-session code isn't touched, and
/// persists to UserDefaults keyed by script id (HaloCore's document format doesn't change).
@MainActor
final class ReadingProgress: ObservableObject {
    static let shared = ReadingProgress()
    private static let key = "halo.readingProgress.v1"

    struct Entry: Codable, Equatable {
        /// Script mode: index of the next word to say (`AppModel.position`).
        var word: Int
        /// Word count when it was recorded (to tell "finished" and to survive edits).
        var total: Int
        /// Talking points covered / total.
        var covered: Int = 0
        var points: Int = 0
        var at: Date

        /// 0…1 for scripts; points covered for talking points.
        var fraction: Double {
            if points > 0 { return Double(covered) / Double(points) }
            return total > 0 ? min(1, Double(word) / Double(total)) : 0
        }
        var finished: Bool { fraction >= 0.97 }
    }

    @Published private(set) var entries: [String: Entry]
    /// Snapshot runs set this so sample progress never touches the user's defaults.
    var ephemeral = false
    private var cancellables: Set<AnyCancellable> = []
    private var installed = false

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let e = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = e
        } else {
            entries = [:]
        }
    }

    subscript(id: UUID) -> Entry? { entries[id.uuidString] }

    /// Starts watching live sessions. Idempotent.
    func install() {
        guard !installed else { return }
        installed = true
        let m = AppModel.shared
        // Record on every live → not-live edge (Stop, ⌘., a new script replacing the live one). @Published
        // delivers in willSet, so the outgoing document, words and position are still the model's here —
        // even when start() goes on to install the next script in the same turn.
        m.$isLive
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] live in if !live { self?.recordCurrent() } }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { if AppModel.shared.isLive { self?.recordCurrent() } } }
            .store(in: &cancellables)
    }

    /// Stores the live document's current position (only for scripts that are in the library).
    func recordCurrent() {
        let m = AppModel.shared
        guard let doc = m.liveDocument, m.documents.contains(where: { $0.id == doc.id }) else { return }
        switch doc.mode {
        case .script:
            guard !m.words.isEmpty else { return }
            set(Entry(word: min(m.position, m.words.count), total: m.words.count, at: Date()), for: doc.id)
        case .points:
            guard !m.pointStates.isEmpty else { return }
            let covered = m.pointStates.filter { $0.status == .covered }.count
            set(Entry(word: 0, total: 0, covered: covered, points: m.pointStates.count, at: Date()), for: doc.id)
        }
    }

    func set(_ e: Entry?, for id: UUID) {
        entries[id.uuidString] = e
        guard !ephemeral else { return }
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    /// Replaces everything in memory only (snapshots).
    func overrideForSnapshot(_ e: [UUID: Entry]) {
        ephemeral = true
        entries = Dictionary(uniqueKeysWithValues: e.map { ($0.key.uuidString, $0.value) })
    }
}
