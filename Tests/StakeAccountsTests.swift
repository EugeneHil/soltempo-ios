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

    func currentEpoch() async throws -> UInt64 {
        try state.withLock { slot in
            if slot.fail { throw FetchTestError.simulatedFetchFailure }
            return slot.epoch
        }
    }

    func stakeAccounts(withdraw authority: WalletAddress) async throws -> [RawStakeAccount] {
        try state.withLock { slot in
            if slot.fail { throw FetchTestError.simulatedFetchFailure }
            return slot.accounts
        }
    }
}

@Suite("Stake account listing")
struct StakeAccountsTests {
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
        #expect(delegated?.activation == .active)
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
