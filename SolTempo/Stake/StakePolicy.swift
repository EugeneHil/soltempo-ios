import Foundation
import WalletCore

/// The native stake operations the app offers for one position.
enum StakeActionKind: Sendable, Equatable, CaseIterable {
    /// Delegate an initialized, never-delegated account.
    case delegate
    /// Deactivate an eligible delegated account.
    case deactivate
    /// Withdraw every lamport once the chain permits all funds to move.
    case withdraw
}

/// One action's availability for one position. `unavailableReason` is set
/// exactly when `available` is false.
struct StakeActionAvailability: Sendable, Equatable {
    let kind: StakeActionKind
    let position: WalletAddress
    let available: Bool
    let unavailableReason: String?
}

/// Gates every stake action by the relevant authority, lockup and protocol
/// state. Red skeleton: the policy lands with the green commit and
/// `StakePolicyTests` observes the expected failures.
enum StakePolicy {
    /// Availability for every action across the given positions, judged from
    /// the wallet's authorities.
    static func actions(for positions: [StakePosition], wallet: WalletAddress) -> [StakeActionAvailability] {
        []
    }
}
