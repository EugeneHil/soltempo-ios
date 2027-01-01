import Foundation
import WalletCore

/// The native stake operations the app offers for one position.
enum StakeActionKind: Sendable, Equatable, Hashable, CaseIterable {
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
/// state. Each action carries the exact reason it is disabled, so the UI can
/// explain the specific blocker instead of a generic unavailable state.
enum StakePolicy {
    /// Availability for every action across the given positions, judged from
    /// the wallet's authorities.
    static func actions(for positions: [StakePosition], wallet: WalletAddress) -> [StakeActionAvailability] {
        positions.flatMap { position in
            [
                delegate(position, wallet: wallet),
                deactivate(position, wallet: wallet),
                withdraw(position, wallet: wallet),
            ]
        }
    }

    // MARK: Per-action gates

    private static func delegate(_ position: StakePosition, wallet: WalletAddress) -> StakeActionAvailability {
        func unavailable(_ reason: String) -> StakeActionAvailability {
            StakeActionAvailability(kind: .delegate, position: position.address, available: false, unavailableReason: reason)
        }
        if let lockup = position.lockup, position.observedEpoch < lockup.epoch {
            return unavailable("The lockup is in force until epoch \(lockup.epoch).")
        }
        guard position.staker == wallet else {
            return unavailable("Only the staker can delegate this account.")
        }
        if position.delegation != nil {
            return unavailable("This account already has an active delegation.")
        }
        return StakeActionAvailability(kind: .delegate, position: position.address, available: true, unavailableReason: nil)
    }

    private static func deactivate(_ position: StakePosition, wallet: WalletAddress) -> StakeActionAvailability {
        func unavailable(_ reason: String) -> StakeActionAvailability {
            StakeActionAvailability(kind: .deactivate, position: position.address, available: false, unavailableReason: reason)
        }
        if let lockup = position.lockup, position.observedEpoch < lockup.epoch {
            return unavailable("The lockup is in force until epoch \(lockup.epoch).")
        }
        guard position.staker == wallet else {
            return unavailable("Only the staker can deactivate this account.")
        }
        guard position.delegation != nil else {
            return unavailable("This account was never delegated.")
        }
        if let deactivationEpoch = position.delegation?.deactivationEpoch {
            if position.activation == .deactivating {
                return unavailable("Deactivation started in epoch \(deactivationEpoch). Check withdrawal availability after cooldown.")
            }
            return unavailable("This delegation is already fully deactivated.")
        }
        return StakeActionAvailability(kind: .deactivate, position: position.address, available: true, unavailableReason: nil)
    }

    private static func withdraw(_ position: StakePosition, wallet: WalletAddress) -> StakeActionAvailability {
        func unavailable(_ reason: String) -> StakeActionAvailability {
            StakeActionAvailability(kind: .withdraw, position: position.address, available: false, unavailableReason: reason)
        }
        if let lockup = position.lockup, position.observedEpoch < lockup.epoch {
            return unavailable("The lockup is in force until epoch \(lockup.epoch).")
        }
        guard position.withdrawer == wallet else {
            return unavailable("Only the withdrawer can withdraw from this account.")
        }
        if let deactivationEpoch = position.delegation?.deactivationEpoch, position.activation == .deactivating {
            return unavailable("Cooldown started in epoch \(deactivationEpoch). Check withdrawal availability after the epoch changes.")
        }
        if position.effectiveStakeLamports > 0 {
            return unavailable("Stake is still active — deactivate it first and wait for the epoch to pass.")
        }
        return StakeActionAvailability(kind: .withdraw, position: position.address, available: true, unavailableReason: nil)
    }
}
