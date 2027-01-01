import Foundation
import Observation
import WalletCore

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
        enum Outcome: String, Sendable, Codable {
            case activating, failed, interrupted, withdrawn
        }

        let outcome: Outcome?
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
    private var scenarioSteps: [(PendingTransactionRecord, SolReceipt.Status?)] = []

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
        if scenarioSteps.isEmpty {
            receipts = recordedRecords.map { SolReceipt(record: $0, observation: step, source: .replay) }
        } else {
            let (record, outcome) = scenarioSteps[min(playing.index, scenarioSteps.count) - 1]
            receipts = [SolReceipt(record: record, observation: step, source: .replay, outcome: outcome)]
        }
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
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let script = try decoder.decode(ReplayScript.self, from: Data(contentsOf: url))
        guard let position = script.events.first?.positions.first, let delegation = position.delegation else {
            throw CocoaError(.fileReadCorruptFile)
        }
        func record(_ action: TransactionIntent.Action, id: UInt8) -> PendingTransactionRecord {
            let withdrawal = action == .withdrawStake
            let intent = TransactionIntent(
                action: action, amountLamports: withdrawal ? position.balanceLamports : delegation.stakeLamports,
                source: position.staker, destination: withdrawal ? position.staker : position.address,
                stakeAccount: withdrawal ? position.address : nil,
                voteAccount: action == .delegateStake ? delegation.voter : nil
            )
            return PendingTransactionRecord(
                intent: intent, signature: Signature(bytes: Data(repeating: id, count: 64)),
                recentBlockhash: "52Y2w7NXvFk4zUsVGXaq3ai8xBVNV8FX7aME2Vpz2tH",
                lastValidBlockHeight: 1_000, cluster: "devnet", feeLamports: 5_000
            )
        }
        let model = ReplayModel(makeSource: { ReplaySource(script: script) }, recordedRecords: [])
        model.scenarioSteps = script.events.map { event in
            switch event.outcome {
            case .activating: return (record(.delegateStake, id: 1), nil)
            case .failed: return (record(.withdrawStake, id: 3), .failed)
            case .interrupted: return (record(.withdrawStake, id: 4), .interrupted)
            case .withdrawn: return (record(.withdrawStake, id: 4), nil)
            case nil: return (record(.deactivateStake, id: 2), nil)
            }
        }
        return model
    }

    var isFinished: Bool {
        source?.isFinished ?? true
    }
}
