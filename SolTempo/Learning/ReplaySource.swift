import Foundation
import Observation

/// One replay step: the recorded chain view and its recorded timeline
/// reading. Snapshots are pure data — playback never touches the network.
struct StakeSnapshot: Sendable, Equatable {
    let epoch: UInt64
    let positions: [StakePosition]
    /// The fixture timeline reading for this step; stable across playbacks.
    let timestamp: Date

    init(epoch: UInt64, positions: [StakePosition], timestamp: Date) {
        self.epoch = epoch
        self.positions = positions
        self.timestamp = timestamp
    }
}

/// A recorded scenario: ordered steps with the observed positions at each.
/// The fixture timeline is the clock — recorded timestamps replay verbatim.
struct ReplayScript: Sendable, Equatable, Codable {
    struct Event: Sendable, Equatable, Codable {
        let epoch: UInt64
        let recordedAt: Date
        let positions: [StakePosition]
    }

    let scenario: String
    let events: [Event]
}

/// Plays a recorded scenario offline, in fixture order: every advance
/// yields the next recorded step with its recorded timestamp. Playback is
/// pure data — no network, no signing, and identical bytes on every run.
struct ReplaySource {
    private let events: [ReplayScript.Event]
    private(set) var index: Int = 0

    init(script: ReplayScript) {
        self.events = script.events
    }

    /// The next recorded step. Past the final event the last snapshot holds,
    /// so the final state persists for inspection.
    mutating func advance() -> StakeSnapshot {
        guard let event = events.isEmpty
            ? nil
            : events[min(index, events.count - 1)]
        else {
            return StakeSnapshot(epoch: 0, positions: [], timestamp: Date(timeIntervalSince1970: 0))
        }
        index += 1
        return StakeSnapshot(epoch: event.epoch, positions: event.positions, timestamp: event.recordedAt)
    }

    /// True once every recorded step has been played.
    var isFinished: Bool { index >= events.count }
}

/// Owns the replay session: fixture state lives here and nowhere else, so a
/// mode switch clears it without touching the live journal or the live
/// receipts.
@MainActor
@Observable
final class ReplayModel {
    /// The current replay step, if any.
    private(set) var snapshot: StakeSnapshot?
    /// The scenario receipts rendered against the current step.
    private(set) var receipts: [SolReceipt] = []

    private var source: ReplaySource?
    private let makeSource: () -> ReplaySource
    private let recordedRecords: [PendingTransactionRecord]

    /// Builds a replay session over a fresh-source factory and the recorded
    /// operations of the scenario.
    init(makeSource: @escaping () -> ReplaySource, recordedRecords: [PendingTransactionRecord]) {
        self.makeSource = makeSource
        self.recordedRecords = recordedRecords
    }

    /// Enters replay mode: a fresh deterministic source and empty state.
    func begin() {
        source = makeSource()
        snapshot = nil
        receipts = []
    }

    /// Plays the next recorded step and re-renders the scenario receipts
    /// against it.
    func advance() {
        guard let source else { return }
        var playing = source
        let step = playing.advance()
        self.source = playing
        snapshot = step
        receipts = recordedRecords.map { SolReceipt(record: $0, observation: step, source: .replay) }
    }

    /// Leaves replay mode: every fixture state drops; the live journal and
    /// the live receipts are untouched.
    func clear() {
        source = nil
        snapshot = nil
        receipts = []
    }
}

extension ReplayModel {
    static func scenario(url: URL) throws -> ReplayModel {
        ReplayModel(makeSource: { ReplaySource(script: ReplayScript(scenario: "", events: [])) }, recordedRecords: [])
    }
}
