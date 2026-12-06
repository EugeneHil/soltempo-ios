import Foundation
import WalletCore

/// The warm-up state of a delegation at the observed epoch.
enum StakeActivation: Sendable, Equatable {
    /// No delegation, or the delegation fully deactivated.
    case inactive
    /// Delegated this epoch or still warming up.
    case activating
    /// Fully warmed up and not deactivating.
    case active
    /// Deactivation requested; the stake cools down through the epoch.
    case deactivating
}

/// The delegation recorded on a stake account, when one exists.
struct StakeDelegation: Sendable, Equatable, Codable {
    let voter: WalletAddress
    let stakeLamports: UInt64
    let activationEpoch: UInt64
    /// Set once deactivation is requested; `UInt64.max` on chain decodes to nil.
    let deactivationEpoch: UInt64?
}

/// The lockup recorded on a stake account, when one is in force.
struct StakeLockup: Sendable, Equatable, Codable {
    let unixTimestamp: Int64
    let epoch: UInt64
    let custodian: WalletAddress
}

/// One stake account observed at an epoch. Only public metadata: the
/// authorities, the reserve, the observed balance, the delegation and the
/// observation coordinates.
struct StakePosition: Sendable, Equatable, Codable {
    let address: WalletAddress
    let staker: WalletAddress
    let withdrawer: WalletAddress
    /// nil when no lockup is configured on the account.
    let lockup: StakeLockup?
    let rentExemptReserveLamports: UInt64
    /// The account's lamport balance at the observation. Balances power the
    /// stakeable and withdrawal amounts.
    let balanceLamports: UInt64
    /// nil while the account is initialized but never delegated.
    let delegation: StakeDelegation?
    /// The epoch the observation was taken at; observations are only compared
    /// against compatible epochs.
    let observedEpoch: UInt64
    /// The slot of the observation when the source reports one.
    let observedSlot: UInt64?

    init(
        address: WalletAddress,
        staker: WalletAddress,
        withdrawer: WalletAddress,
        lockup: StakeLockup?,
        rentExemptReserveLamports: UInt64,
        balanceLamports: UInt64 = 0,
        delegation: StakeDelegation?,
        observedEpoch: UInt64,
        observedSlot: UInt64?
    ) {
        self.address = address
        self.staker = staker
        self.withdrawer = withdrawer
        self.lockup = lockup
        self.rentExemptReserveLamports = rentExemptReserveLamports
        self.balanceLamports = balanceLamports
        self.delegation = delegation
        self.observedEpoch = observedEpoch
        self.observedSlot = observedSlot
    }

    /// The warm-up state of the delegation at the observed epoch.
    var activation: StakeActivation {
        guard let delegation else { return .inactive }
        if let deactivationEpoch = delegation.deactivationEpoch {
            return observedEpoch > deactivationEpoch ? .inactive : .deactivating
        }
        return delegation.activationEpoch >= observedEpoch ? .activating : .active
    }

    /// Lamports still locked in stake: zero only once the delegation is fully
    /// deactivated (or was never delegated).
    var effectiveStakeLamports: UInt64 {
        guard let delegation else { return 0 }
        return activation == .inactive ? 0 : delegation.stakeLamports
    }

    /// Everything that could move once the chain permits it: the account's
    /// whole observed balance. Whether it may move is the policy's judgment,
    /// which also explains the specific blocker while funds stay locked.
    var withdrawableLamports: UInt64 {
        balanceLamports
    }
}
