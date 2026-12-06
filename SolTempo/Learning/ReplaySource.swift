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

/// Plays a recorded scenario offline, in fixture order. Skeleton slice:
/// inert until the replay slice implementation lands.
struct ReplaySource {
    init(script: ReplayScript) {}

    /// The next recorded step. Past the final event the last snapshot holds.
    mutating func advance() -> StakeSnapshot {
        StakeSnapshot(epoch: 0, positions: [], timestamp: Date(timeIntervalSince1970: 0))
    }

    /// True once every recorded step has been played.
    var isFinished: Bool { true }
}

/// Owns the replay session: fixture state lives here and nowhere else, so a
/// mode switch clears it without touching the live journal. Skeleton slice:
/// inert until the replay slice implementation lands.
@MainActor
@Observable
final class ReplayModel {
    /// The current replay step, if any.
    private(set) var snapshot: StakeSnapshot?
    /// The scenario receipts rendered against the current step.
    private(set) var receipts: [SolReceipt] = []

    init(makeSource: @escaping () -> ReplaySource, recordedRecords: [PendingTransactionRecord]) {}

    /// Enters replay mode: a fresh deterministic source and empty state.
    func begin() {}

    /// Plays the next recorded step and re-renders the scenario receipts.
    func advance() {}

    /// Leaves replay mode: every fixture state drops; the live journal is
    /// untouched.
    func clear() {}
}
