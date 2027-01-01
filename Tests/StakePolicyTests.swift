import Foundation
import Testing
import WalletCore
@testable import SolTempo

private let wallet = WalletAddress("HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk")
private let stranger = WalletAddress("Gr8Zs6CuR8trZ5eD8innhZKBU4p5DToXicfu2tPRsJXZ")
private let stakeAddress = WalletAddress("Stk1111111111111111111111111111111111111")

/// Builds an initialized or delegated position for policy tests.
private func makePosition(
    addressOverride: WalletAddress? = nil,
    staker: WalletAddress = wallet,
    withdrawer: WalletAddress = wallet,
    lockup: StakeLockup? = nil,
    rentExemptReserve: UInt64 = 2_282_880,
    stakeLamports: UInt64? = nil,
    activationEpoch: UInt64 = 1,
    deactivationEpoch: UInt64? = nil,
    observedEpoch: UInt64,
    observedUnixTime: Int64? = nil
) -> StakePosition {
    let delegation = stakeLamports.map {
        StakeDelegation(
            voter: StakeFixture.voter,
            stakeLamports: $0,
            activationEpoch: activationEpoch,
            deactivationEpoch: deactivationEpoch
        )
    }
    return StakePosition(
        address: addressOverride ?? stakeAddress,
        staker: staker,
        withdrawer: withdrawer,
        lockup: lockup,
        rentExemptReserveLamports: rentExemptReserve,
        delegation: delegation,
        observedEpoch: observedEpoch,
        observedSlot: nil,
        observedUnixTime: observedUnixTime
    )
}

/// The availability of one action kind for one address in the policy result.
private func availability(
    _ actions: [StakeActionAvailability],
    kind: StakeActionKind,
    address: WalletAddress
) -> StakeActionAvailability? {
    actions.first { $0.kind == kind && $0.position == address }
}

@Suite("Stake action policy")
struct StakePolicyTests {
    @Test("Initialized accounts offer delegation and withdrawal for the authorities")
    func initializedAccountsOfferDelegationAndWithdrawal() throws {
        let position = makePosition(stakeLamports: nil, observedEpoch: 10)
        let actions = StakePolicy.actions(for: [position], wallet: wallet)

        let delegate = try #require(availability(actions, kind: .delegate, address: stakeAddress))
        #expect(delegate.available)
        #expect(delegate.unavailableReason == nil)

        let deactivate = try #require(availability(actions, kind: .deactivate, address: stakeAddress))
        #expect(!deactivate.available)
        #expect(deactivate.unavailableReason == "This account was never delegated.")

        let withdraw = try #require(availability(actions, kind: .withdraw, address: stakeAddress))
        #expect(withdraw.available)
        #expect(withdraw.unavailableReason == nil)
    }

    @Test("Activating accounts may deactivate but keep withdrawal locked")
    func activatingAccountsDeactivateButKeepWithdrawalLocked() throws {
        let position = makePosition(stakeLamports: 3_000_000_000, activationEpoch: 10, observedEpoch: 10)
        let actions = StakePolicy.actions(for: [position], wallet: wallet)

        let delegate = try #require(availability(actions, kind: .delegate, address: stakeAddress))
        #expect(!delegate.available)
        #expect(delegate.unavailableReason == "This account already has an active delegation.")

        let deactivate = try #require(availability(actions, kind: .deactivate, address: stakeAddress))
        #expect(deactivate.available)

        let withdraw = try #require(availability(actions, kind: .withdraw, address: stakeAddress))
        #expect(!withdraw.available)
        #expect(withdraw.unavailableReason == "Stake is still active — deactivate it first and wait for the epoch to pass.")
    }

    @Test("Active accounts deactivate for the staker")
    func activeAccountsDeactivateForTheStaker() throws {
        let position = makePosition(stakeLamports: 3_000_000_000, activationEpoch: 1, observedEpoch: 10)
        let actions = StakePolicy.actions(for: [position], wallet: wallet)

        let deactivate = try #require(availability(actions, kind: .deactivate, address: stakeAddress))
        #expect(deactivate.available)

        let withdraw = try #require(availability(actions, kind: .withdraw, address: stakeAddress))
        #expect(!withdraw.available)
        #expect(withdraw.unavailableReason == "Stake is still active — deactivate it first and wait for the epoch to pass.")
    }

    @Test("Deactivating accounts stay locked until the cooldown epoch passes")
    func deactivatingAccountsStayLockedUntilCooldown() throws {
        let position = makePosition(
            stakeLamports: 4_000_000_000,
            activationEpoch: 1,
            deactivationEpoch: 5,
            observedEpoch: 5
        )
        let actions = StakePolicy.actions(for: [position], wallet: wallet)

        let deactivate = try #require(availability(actions, kind: .deactivate, address: stakeAddress))
        #expect(!deactivate.available)
        #expect(deactivate.unavailableReason == "Deactivation started in epoch 5. Check withdrawal availability after cooldown.")

        let withdraw = try #require(availability(actions, kind: .withdraw, address: stakeAddress))
        #expect(!withdraw.available)
        #expect(withdraw.unavailableReason == "Cooldown started in epoch 5. Check withdrawal availability after the epoch changes.")
    }

    @Test("A later epoch still requires chain verification")
    func laterEpochRequiresVerification() throws {
        let position = makePosition(
            stakeLamports: 4_000_000_000,
            activationEpoch: 1,
            deactivationEpoch: 5,
            observedEpoch: 6
        )
        let actions = StakePolicy.actions(for: [position], wallet: wallet)

        let withdraw = try #require(availability(actions, kind: .withdraw, address: stakeAddress))
        #expect(!withdraw.available)
        let deactivate = try #require(availability(actions, kind: .deactivate, address: stakeAddress))
        #expect(!deactivate.available)
        #expect(deactivate.unavailableReason == "Deactivation started in epoch 5. Check withdrawal availability after cooldown.")
    }

    @Test("Withdrawal requires the withdrawer authority even when the stake is free")
    func withdrawalRequiresTheWithdrawerAuthority() throws {
        let position = makePosition(withdrawer: stranger, stakeLamports: nil, observedEpoch: 10)
        let actions = StakePolicy.actions(for: [position], wallet: wallet)

        let withdraw = try #require(availability(actions, kind: .withdraw, address: stakeAddress))
        #expect(!withdraw.available)
        #expect(withdraw.unavailableReason == "Only the withdrawer can withdraw from this account.")
    }

    @Test("Delegation and deactivation require the staker authority")
    func delegationRequiresTheStakerAuthority() throws {
        let initialized = makePosition(staker: stranger, stakeLamports: nil, observedEpoch: 10)
        let initializedActions = StakePolicy.actions(for: [initialized], wallet: wallet)
        let delegate = try #require(availability(initializedActions, kind: .delegate, address: stakeAddress))
        #expect(!delegate.available)
        #expect(delegate.unavailableReason == "Only the staker can delegate this account.")

        let delegated = makePosition(staker: stranger, stakeLamports: 2_000_000_000, activationEpoch: 1, observedEpoch: 10)
        let delegatedActions = StakePolicy.actions(for: [delegated], wallet: wallet)
        let deactivate = try #require(availability(delegatedActions, kind: .deactivate, address: stakeAddress))
        #expect(!deactivate.available)
        #expect(deactivate.unavailableReason == "Only the staker can deactivate this account.")
    }

    @Test("An epoch lockup blocks withdrawal and permits stake authority actions")
    func epochLockupGatesWithdrawal() throws {
        let locked = makePosition(
            lockup: StakeLockup(unixTimestamp: 0, epoch: 9, custodian: StakeFixture.custodian),
            stakeLamports: nil,
            observedEpoch: 5
        )
        let lockedActions = StakePolicy.actions(for: [locked], wallet: wallet)
        let delegate = try #require(availability(lockedActions, kind: .delegate, address: stakeAddress))
        #expect(delegate.available)
        let delegated = makePosition(lockup: locked.lockup, stakeLamports: 2_000_000_000, observedEpoch: 5)
        let delegatedActions = StakePolicy.actions(for: [delegated], wallet: wallet)
        #expect(delegatedActions.first { $0.kind == .deactivate }?.available == true)
        let withdraw = try #require(availability(lockedActions, kind: .withdraw, address: stakeAddress))
        #expect(!withdraw.available)
        #expect(withdraw.unavailableReason == "The lockup is in force until epoch 9.")

        let released = makePosition(
            lockup: StakeLockup(unixTimestamp: 0, epoch: 9, custodian: StakeFixture.custodian),
            stakeLamports: nil,
            observedEpoch: 9
        )
        let releasedActions = StakePolicy.actions(for: [released], wallet: wallet)
        let releasedDelegate = try #require(availability(releasedActions, kind: .delegate, address: stakeAddress))
        #expect(releasedDelegate.available)
        let releasedWithdraw = try #require(availability(releasedActions, kind: .withdraw, address: stakeAddress))
        #expect(releasedWithdraw.available)
    }

    @Test("Timestamp lockups require a chain clock even when the epoch has passed")
    func timestampLockup() {
        let lockup = StakeLockup(unixTimestamp: 100, epoch: 5, custodian: StakeFixture.custodian)
        for time in [nil, 99, 100] as [Int64?] {
            let position = makePosition(lockup: lockup, observedEpoch: 10, observedUnixTime: time)
            let actions = StakePolicy.actions(for: [position], wallet: wallet)
            #expect(actions.first { $0.kind == .withdraw }?.available == (time == 100))
            #expect(actions.first { $0.kind == .delegate }?.available == true)
            let delegated = makePosition(
                lockup: lockup, stakeLamports: 2_000_000_000, observedEpoch: 10, observedUnixTime: time
            )
            let delegatedActions = StakePolicy.actions(for: [delegated], wallet: wallet)
            #expect(delegatedActions.first { $0.kind == .deactivate }?.available == true)
        }
    }

    @Test("Policy reports every action for every position")
    func policyReportsEveryActionForEveryPosition() throws {
        let first = makePosition(stakeLamports: nil, observedEpoch: 10)
        let second = makePosition(
            addressOverride: WalletAddress("Stk2222222222222222222222222222222222222"),
            stakeLamports: 2_000_000_000,
            activationEpoch: 1,
            observedEpoch: 10
        )
        let actions = StakePolicy.actions(for: [first, second], wallet: wallet)
        #expect(actions.count == 6)
    }
}
