import Foundation

public enum PointStatus: String, Sendable, Equatable {
    case upcoming
    case current
    case covered
    /// Passed over (a later point was covered first) — stays visible so it isn't forgotten.
    case skipped
}

public struct PointState: Sendable, Equatable, Identifiable {
    public let id: Int
    public let text: String
    public var status: PointStatus
    /// 0...1 estimate of how much of this point has been covered.
    public var coverage: Double
}

/// Tracks bullet talking points that the speaker covers in their own words.
///
/// Contract (the app depends on this; keep it stable):
/// - `init(points:)`, `ingest(_:) -> [PointState]` on every recognizer update, `markCovered(_:)`,
///   `focus(_:)` (manual: make a point current), `reset()`.
/// - Exactly one point is `.current` (the first not-covered point after the last covered one), unless all are covered.
///
/// NOTE: Placeholder implementation (keyword overlap). Replaced by the real matcher.
public final class PointsTracker {
    public private(set) var states: [PointState]
    private var heardWords: [String] = []
    private var segmentBase = 0

    public init(points: [String]) {
        states = points.enumerated().map { PointState(id: $0.offset, text: $0.element, status: .upcoming, coverage: 0) }
        recomputeStatuses()
    }

    @discardableResult
    public func ingest(_ update: TranscriptUpdate) -> [PointState] {
        let words = TextNormalizer.words(update.text)
        heardWords.removeSubrange(min(segmentBase, heardWords.count)...)
        heardWords.append(contentsOf: words)
        if update.isFinal { segmentBase = heardWords.count }
        let recent = Set(heardWords.suffix(60))
        for i in states.indices where states[i].status != .covered {
            let keys = Set(TextNormalizer.words(states[i].text).filter { $0.count > 3 })
            guard !keys.isEmpty else { continue }
            let hit = Double(keys.intersection(recent).count) / Double(keys.count)
            states[i].coverage = max(states[i].coverage, hit)
            if states[i].coverage >= 0.5 { states[i].status = .covered }
        }
        recomputeStatuses()
        return states
    }

    public func markCovered(_ id: Int) {
        guard states.indices.contains(id) else { return }
        states[id].status = .covered
        states[id].coverage = 1
        recomputeStatuses()
    }

    public func focus(_ id: Int) {
        guard states.indices.contains(id) else { return }
        for i in states.indices where i >= id { states[i].status = .upcoming; states[i].coverage = 0 }
        recomputeStatuses()
    }

    public func reset() {
        heardWords = []; segmentBase = 0
        for i in states.indices { states[i].status = .upcoming; states[i].coverage = 0 }
        recomputeStatuses()
    }

    private func recomputeStatuses() {
        let lastCovered = states.lastIndex(where: { $0.status == .covered }) ?? -1
        var currentSet = false
        for i in states.indices where states[i].status != .covered {
            if i < lastCovered { states[i].status = .skipped }
            else if !currentSet { states[i].status = .current; currentSet = true }
            else { states[i].status = .upcoming }
        }
    }
}
