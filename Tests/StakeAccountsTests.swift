import Foundation
import Testing
import WalletCore
import os
@testable import SolTempo

private let wallet = WalletAddress("HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk")

enum FetchTestError: Error, Equatable {
    case simulatedFetchFailure
}

/// Programmable fetching double serving built fixtures.
private final class FakeFetcher: StakeAccountFetching, @unchecked Sendable {
    private struct Slot {
        var epoch: UInt64 = 10
        var accounts: [RawStakeAccount] = []
        var fail = false
        var withdrawalFailure: String?
    }

    private let state = OSAllocatedUnfairLock(initialState: Slot())

    func setEpoch(_ value: UInt64) {
        state.withLock { $0.epoch = value }
    }

    func setAccounts(_ value: [RawStakeAccount]) {
        state.withLock { $0.accounts = value }
    }

    func armFailure() {
        state.withLock { $0.fail = true }
    }

    func currentUnixTime() async throws -> Int64 { 100 }

    func currentEpoch() async throws -> UInt64 {
        try state.withLock { slot in
            if slot.fail { throw FetchTestError.simulatedFetchFailure }
            return slot.epoch
        }
    }

    func currentMinimumDelegation() async throws -> UInt64 { 1_000_000_000 }

    func currentStakeRentExemptReserve() async throws -> UInt64 { 844_600 }

    func setWithdrawalFailure(_ message: String?) {
        state.withLock { $0.withdrawalFailure = message }
    }

    func fullWithdrawalFailure(for intent: TransactionIntent) async throws -> String? {
        state.withLock { $0.withdrawalFailure }
    }

    func stakeAccounts(for authority: WalletAddress) async throws -> [RawStakeAccount] {
        try state.withLock { slot in
            if slot.fail { throw FetchTestError.simulatedFetchFailure }
            return slot.accounts
        }
    }
}

@Suite("Stake account listing")
struct StakeAccountsTests {
    @Test("Manual quotes read implicit amounts and preserve the explicit withdrawal amount")
    func manualQuoteAmountsMatchTheOperation() async throws {
        let fetcher = FakeFetcher()
        let address = StakeFixture.custodian
        let accounts = StakeAccounts(fetcher: fetcher)
        fetcher.setAccounts([
            RawStakeAccount(address: address, data: StakeFixture.initialized(), lamports: 3_000_844_600),
        ])

        let delegate = try await accounts.manualIntent(
            action: .delegateStake,
            wallet: StakeFixture.staker,
            stakeAccount: address,
            voteAccount: StakeFixture.voter
        )
        #expect(delegate.amountLamports == 3_000_000_000)
        #expect(delegate.voteAccount == StakeFixture.voter)
        #expect(delegate.destination == address)

        fetcher.setAccounts([
            RawStakeAccount(
                address: address,
                data: StakeFixture.delegated(stakeLamports: 2_500_000_000, activationEpoch: 5),
                lamports: 3_000_844_600
            ),
        ])
        let deactivate = try await accounts.manualIntent(
            action: .deactivateStake,
            wallet: StakeFixture.staker,
            stakeAccount: address
        )
        #expect(deactivate.amountLamports == 2_500_000_000)
        #expect(deactivate.source == StakeFixture.staker)

        let withdraw = try await accounts.manualIntent(
            action: .withdrawStake,
            wallet: StakeFixture.withdrawer,
            stakeAccount: address,
            withdrawalAmountSOL: "0.123456789"
        )
        #expect(withdraw.amountLamports == 123_456_789)
        #expect(withdraw.destination == StakeFixture.withdrawer)
        #expect(withdraw.stakeAccount == address)
    }

    @Test("Listing decodes accounts at the fetched epoch")
    func listingDecodesAccountsAtTheFetchedEpoch() async throws {
        let fetcher = FakeFetcher()
        fetcher.setEpoch(12)
        fetcher.setAccounts([
            RawStakeAccount(
                address: WalletAddress("Stk1111111111111111111111111111111111111"),
                data: StakeFixture.delegated(stakeLamports: 3_000_000_000, activationEpoch: 10),
                observedSlot: 900
            ),
            RawStakeAccount(
                address: WalletAddress("Init111111111111111111111111111111111111"),
                data: StakeFixture.initialized()
            ),
        ])
        let accounts = StakeAccounts(fetcher: fetcher)

        let positions = try await accounts.list(for: wallet)

        #expect(positions.count == 2)
        #expect(positions.allSatisfy { $0.observedEpoch == 12 })
        let delegated = positions.first { $0.delegation != nil }
        #expect(delegated?.observedSlot == 900)
        #expect(delegated?.activation == .delegated)
    }

    @Test("Full withdrawal simulation decides availability across several epochs")
    func multiEpochCooldown() async throws {
        let fetcher = FakeFetcher()
        fetcher.setEpoch(12)
        fetcher.setAccounts([RawStakeAccount(
            address: StakeFixture.custodian,
            data: StakeFixture.delegated(stakeLamports: 3_000_000_000, activationEpoch: 1, deactivationEpoch: 5),
            lamports: 3_000_844_600
        )])
        let accounts = StakeAccounts(fetcher: fetcher)
        let positions = try await accounts.list(for: StakeFixture.withdrawer)
        fetcher.setWithdrawalFailure("Stake is still cooling down.")
        let blocked = await accounts.actions(for: positions, wallet: StakeFixture.withdrawer)
        #expect(blocked.first { $0.kind == .withdraw }?.available == false)
        fetcher.setWithdrawalFailure(nil)
        let released = await accounts.actions(for: positions, wallet: StakeFixture.withdrawer)
        #expect(released.first { $0.kind == .withdraw }?.available == true)
    }

    @Test("Uninitialized accounts are skipped")
    func uninitializedAccountsAreSkipped() async throws {
        let fetcher = FakeFetcher()
        fetcher.setAccounts([
            RawStakeAccount(
                address: WalletAddress("Zero111111111111111111111111111111111111"),
                data: StakeFixture.uninitialized()
            ),
        ])
        let accounts = StakeAccounts(fetcher: fetcher)

        let positions = try await accounts.list(for: wallet)

        #expect(positions.isEmpty)
    }

    @Test("Fetch failures propagate to the caller")
    func fetchFailuresPropagate() async throws {
        let fetcher = FakeFetcher()
        fetcher.armFailure()
        let accounts = StakeAccounts(fetcher: fetcher)

        await #expect(throws: FetchTestError.simulatedFetchFailure) {
            _ = try await accounts.list(for: wallet)
        }
    }
}
