import Foundation
import WalletCore

/// The warm-up state of a delegation at the observed epoch.
enum StakeActivation: String, Sendable, Equatable, Codable {
    /// A delegation exists, but its effective stake has not been measured.
    case delegated
    /// No delegation, or the delegation fully deactivated.
    case inactive
    /// Delegated this epoch or still warming up.
    case activating
    /// Fully warmed up and not deactivating.
    case active
    /// Deactivation was requested. The completion epoch is unknown.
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
    let observedUnixTime: Int64?
    /// Explicit fixture evidence for playback. Live account bytes omit effective stake.
    let recordedActivation: StakeActivation?

    init(
        address: WalletAddress,
        staker: WalletAddress,
        withdrawer: WalletAddress,
        lockup: StakeLockup?,
        rentExemptReserveLamports: UInt64,
        balanceLamports: UInt64 = 0,
        delegation: StakeDelegation?,
        observedEpoch: UInt64,
        observedSlot: UInt64?,
        observedUnixTime: Int64? = nil,
        recordedActivation: StakeActivation? = nil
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
        self.observedUnixTime = observedUnixTime
        self.recordedActivation = recordedActivation
    }

    /// The warm-up state of the delegation at the observed epoch.
    var activation: StakeActivation {
        if let recordedActivation { return recordedActivation }
        guard let delegation else { return .inactive }
        if delegation.deactivationEpoch != nil { return .deactivating }
        return delegation.activationEpoch >= observedEpoch ? .activating : .delegated
    }

    /// A live delegation does not encode the effective amount during transitions.
    var effectiveStakeLamports: UInt64? {
        switch activation {
        case .inactive: return 0
        case .active: return delegation?.stakeLamports
        case .activating, .delegated, .deactivating: return nil
        }
    }

    var lockupReason: String? {
        guard let lockup else { return nil }
        if observedEpoch < lockup.epoch {
            return "The lockup is in force until epoch \(lockup.epoch)."
        }
        guard lockup.unixTimestamp > 0 else { return nil }
        guard let observedUnixTime else { return "The chain clock is unavailable. Refresh to check the lockup." }
        guard observedUnixTime < lockup.unixTimestamp else { return nil }
        let end = Date(timeIntervalSince1970: TimeInterval(lockup.unixTimestamp))
        return "The time lockup lasts until \(end.formatted(date: .abbreviated, time: .standard))."
    }

    /// Everything that could move once the chain permits it: the account's
    /// whole observed balance. Whether it may move is the policy's judgment,
    /// which also explains the specific blocker while funds stay locked.
    var withdrawableLamports: UInt64 {
        balanceLamports
    }
}
