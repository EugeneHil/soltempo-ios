import Foundation
import Testing
import WalletCore
import os
@testable import SolTempo

private let walletBytes: [UInt8] = (0..<32).map { $0 }
private let stakeBytes: [UInt8] = (32..<64).map { $0 }
private let voteBytes: [UInt8] = (64..<96).map { $0 }
private let wallet = WalletAddress(Base58.encode(Data(walletBytes)))
private let stakeAccount = WalletAddress(Base58.encode(Data(stakeBytes)))
private let voteAccount = WalletAddress(Base58.encode(Data(voteBytes)))
private let blockhash = "52Y2w7NXvFk4zUsVGXaq3ai8xBVNV8FX7aME2Vpz2tH"

/// Serialized initialized account data with the test wallet as both
/// authorities (independent local builder).
private func initializedAccountData() -> Data {
    func leU32(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    func leU64(_ value: UInt64) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    func leI64(_ value: Int64) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    var data = leU32(1)
    data.append(leU64(2_282_880))
    data.append(contentsOf: walletBytes)
    data.append(contentsOf: walletBytes)
    data.append(leI64(0))
    data.append(leU64(0))
    data.append(contentsOf: [UInt8](repeating: 0, count: 32))
    return data
}

/// Programmable stake fetching double: serves prepared accounts or failures.
private final class FakeStakeFetching: StakeAccountFetching, @unchecked Sendable {
    private struct State {
        var epoch: UInt64 = 10
        var accounts: [RawStakeAccount] = []
        var failure: Error?
        var withdrawalFailure: String?
        var currentRent: UInt64 = 2_282_880
        var minimum: UInt64 = 1_000_000_000
    }

    enum SimulatedError: Error { case fetchFailed }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func setEpoch(_ value: UInt64) {
        state.withLock { $0.epoch = value }
    }

    func setAccounts(_ value: [RawStakeAccount]) {
        state.withLock { $0.accounts = value }
    }

    func setFailure(_ value: Error?) {
        state.withLock { $0.failure = value }
    }

    func setWithdrawalFailure(_ value: String?) {
        state.withLock { $0.withdrawalFailure = value }
    }

    func fullWithdrawalFailure(for intent: TransactionIntent) async throws -> String? {
        state.withLock { $0.withdrawalFailure }
    }

    func setCurrentRent(_ value: UInt64) {
        state.withLock { $0.currentRent = value }
    }

    func setMinimum(_ value: UInt64) {
        state.withLock { $0.minimum = value }
    }

    func currentMinimumDelegation() async throws -> UInt64 {
        try state.withLock { slot in
            if let failure = slot.failure { throw failure }
            return slot.minimum
        }
    }

    func currentStakeRentExemptReserve() async throws -> UInt64 {
        try state.withLock { slot in
            if let failure = slot.failure { throw failure }
            return slot.currentRent
        }
    }

    func currentUnixTime() async throws -> Int64 { 100 }

    func currentEpoch() async throws -> UInt64 {
        try state.withLock { slot in
            if let failure = slot.failure { throw failure }
            return slot.epoch
        }
    }

    func stakeAccounts(for authority: WalletAddress) async throws -> [RawStakeAccount] {
        try state.withLock { slot in
            if let failure = slot.failure { throw failure }
            return slot.accounts
        }
    }
}

/// Programmable RPC double for the review flow.
private final class FakeReviewRPC: DevnetRPCSending, @unchecked Sendable {
    func validatorDetails(for vote: WalletAddress) async throws -> ValidatorDetails {
        ValidatorDetails(identity: vote, name: "Example", commission: 5, lastVoteSlot: 123)
    }

    func genesisHash() async throws -> String { DevnetRPC.devnetGenesisHash }
    func balance(of address: WalletAddress) async throws -> UInt64 { 5_000_000_000 }
    func latestBlockhash() async throws -> (blockhash: String, lastValidBlockHeight: UInt64) { (blockhash, 1_000) }
    func feeForMessage(_ message: Data) async throws -> UInt64? { 5_000 }
    func simulate(_ message: Data, checking check: StakeSimulationCheck?) async throws -> SimulatedTransaction {
        SimulatedTransaction(failed: false, errorMessage: nil)
    }
    func currentBlockHeight() async throws -> UInt64 { 900 }
}

private final class NoSigningWallet: WalletSigning, @unchecked Sendable {
    func sign(_ message: ApprovedMessage) async throws -> Signature {
        Signature(bytes: Data(repeating: 0x5A, count: 64))
    }

    func activeAddress() async throws -> WalletAddress? { wallet }
}

@Suite("Stake screen view model")
@MainActor
struct StakeViewModelTests {
    private func initializedAccount(balance: UInt64) -> RawStakeAccount {
        RawStakeAccount(
            address: stakeAccount,
            data: initializedAccountData(),
            observedSlot: nil,
            lamports: balance
        )
    }

    @Test("Refresh lists positions and policy rows at the observed epoch")
    func refreshListsPositionsAndPolicyRows() async {
        let fetching = FakeStakeFetching()
        let balance: UInt64 = 2_282_880 + 3_000_000_000
        fetching.setAccounts([initializedAccount(balance: balance)])
        let model = StakeViewModel(accounts: StakeAccounts(fetcher: fetching), walletAddress: wallet)

        await model.refresh()

        #expect(model.loadError == nil)
        #expect(model.observedEpoch == 10)
        #expect(model.positions.count == 1)
        #expect(model.positions.first?.address == stakeAccount)
        #expect(model.positions.first?.balanceLamports == balance)
        #expect(model.actions.count == 3)
        let delegateRow = model.actions.first { $0.kind == .delegate }
        #expect(delegateRow?.available == true)
        let withdrawRow = model.actions.first { $0.kind == .withdraw }
        #expect(withdrawRow?.available == true)
    }

    @Test("A failed listing surfaces the error and keeps the previous positions")
    func failedListingKeepsPositionsAndSurfacesTheError() async {
        let fetching = FakeStakeFetching()
        fetching.setAccounts([initializedAccount(balance: 2_282_880)])
        let model = StakeViewModel(accounts: StakeAccounts(fetcher: fetching), walletAddress: wallet)
        await model.refresh()
        #expect(model.positions.count == 1)

        fetching.setFailure(FakeStakeFetching.SimulatedError.fetchFailed)
        await model.refresh()

        #expect(model.loadError != nil)
        #expect(model.positions.count == 1)
    }

    @Test("The chain can reject a full withdrawal after the local policy permits it")
    func refreshRequiresChainApprovalForFullWithdrawal() async throws {
        let fetching = FakeStakeFetching()
        fetching.setAccounts([initializedAccount(balance: 2_282_880)])
        fetching.setWithdrawalFailure("Withdrawal is still locked.")
        let model = StakeViewModel(accounts: StakeAccounts(fetcher: fetching), walletAddress: wallet)

        await model.refresh()

        let blocked = try #require(model.actions.first { $0.kind == .withdraw })
        #expect(!blocked.available)
        #expect(blocked.unavailableReason?.contains("Withdrawal is still locked.") == true)
        #expect(model.actions.first { $0.kind == .delegate }?.available == true)

        fetching.setWithdrawalFailure(nil)
        await model.refresh()

        #expect(model.actions.first { $0.kind == .withdraw }?.available == true)
    }

    @Test("Position intents route through the review flow with the staked balance")
    func positionIntentsRouteThroughTheReviewFlow() async throws {
        let fetching = FakeStakeFetching()
        let balance: UInt64 = 2_282_880 + 3_000_000_000
        fetching.setAccounts([initializedAccount(balance: balance)])
        let model = StakeViewModel(accounts: StakeAccounts(fetcher: fetching), walletAddress: wallet)
        await model.refresh()
        let position = try #require(model.positions.first)

        fetching.setAccounts([initializedAccount(balance: 4_002_282_880)])
        let intent = try await model.intent(for: .delegate, position: position, voter: voteAccount)
        #expect(intent.action == .delegateStake)
        #expect(intent.amountLamports == 4_000_000_000)
        #expect(intent.source == wallet)
        #expect(intent.destination == stakeAccount)
        #expect(intent.voteAccount == voteAccount)

        // The intent reviews into a draft quote on the shared flow model.
        let flow = TransactionFlowModel(
            quoter: TransactionQuoter(rpc: FakeReviewRPC(), wallet: NoSigningWallet()),
            coordinator: TransactionCoordinator(
                sender: FakeReviewSender(),
                wallet: NoSigningWallet(),
                store: MemoryJournal()
            )
        )
        await flow.review(intent)
        #expect(flow.draftQuote != nil)
        #expect(flow.errorMessage == nil)
    }

    @Test("Create intents validate funding and stage the transient signer")
    func createIntentsStageTheTransientSigner() async throws {
        let fetching = FakeStakeFetching()
        let model = StakeViewModel(accounts: StakeAccounts(fetcher: fetching), walletAddress: wallet)

        await #expect(throws: StakeIntentError.insufficientRentReserve(needed: 2_282_880, offered: 1_000_000)) {
            try await model.createIntent(fundingSOL: "0.001")
        }

        fetching.setCurrentRent(844_600)
        let staged = try await model.createIntent(fundingSOL: "0.001")
        #expect(staged.intent.rentReserveLamports == 844_600)
        #expect(staged.intent.amountLamports == 1_000_000)
        let funded = try await model.createIntent(fundingSOL: "2")
        let intent = funded.intent
        #expect(intent.action == .createStake)
        #expect(intent.amountLamports == 2_000_000_000)
        #expect(intent.source == wallet)
        #expect(staged.transientSigner.address == staged.intent.destination)
        fetching.setFailure(FakeStakeFetching.SimulatedError.fetchFailed)
        await #expect(throws: FakeStakeFetching.SimulatedError.fetchFailed) {
            try await model.createIntent(fundingSOL: "2")
        }
    }

    @Test("Delegation subtracts the current network rent, even when the account records an older reserve")
    func delegationUsesCurrentNetworkRent() async throws {
        let fetching = FakeStakeFetching()
        fetching.setCurrentRent(844_600)
        fetching.setAccounts([initializedAccount(balance: 3_000_844_600)])
        let model = StakeViewModel(accounts: StakeAccounts(fetcher: fetching), walletAddress: wallet)
        await model.refresh()
        let position = try #require(model.positions.first)

        let intent = try await model.intent(for: .delegate, position: position, voter: voteAccount)

        #expect(intent.amountLamports == 3_000_000_000)
        #expect(intent.rentReserveLamports == 844_600)
        fetching.setMinimum(3_000_000_001)
        await #expect(throws: StakeIntentError.belowMinimumDelegation(minimum: 3_000_000_001, offered: 3_000_000_000)) {
            try await model.intent(for: .delegate, position: position, voter: voteAccount)
        }
    }
}

/// Local sending double (file-private doubles are not visible to sibling files).
private final class FakeReviewSender: TransactionSending, @unchecked Sendable {
    func send(_ message: Data) async throws {}
    func status(of signature: Signature) async throws -> SignatureStatus { .notFound }
    func historyCoverage(for signature: Signature) async throws -> HistoryCoverage { .covered }
    func currentBlockHeight() async throws -> UInt64 { 900 }
}

/// Local journal double.
private final class MemoryJournal: PendingTransactionStore, @unchecked Sendable {
    private let journal: OSAllocatedUnfairLock<[PendingTransactionRecord]> = OSAllocatedUnfairLock(initialState: [])

    func save(_ record: PendingTransactionRecord) throws {
        journal.withLock {
            $0.removeAll { $0.intent == record.intent }
            $0.append(record)
        }
    }

    func records() throws -> [PendingTransactionRecord] {
        journal.withLock { $0 }
    }

    func remove(_ record: PendingTransactionRecord) throws {
        journal.withLock { $0.removeAll { $0 == record } }
    }

    func record(for intent: TransactionIntent) throws -> PendingTransactionRecord? {
        journal.withLock { $0.first { $0.intent == intent } }
    }
}
