import Foundation
import Testing
import WalletCore
import os
@testable import SolTempo

/// Public, non-secret addresses used as review labels only. The source reuses
/// the published recovery vector address; it is never funded by these tests.
private let sourceAddress = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
private let destinationAddress = "Gr8Zs6CuR8trZ5eD8innhZKBU4p5DToXicfu2tPRsJXZ"
private let voteAccountAddress = "5KporntzQkHiVMKxnFuUGcwPKhtVdhaFkneEkhnoZi1U"
private let defaultAmountSOL = "2"
private let defaultAmountLamports: UInt64 = 2_000_000_000
private let defaultFeeLamports: UInt64 = 5_000
private let defaultBalanceLamports: UInt64 = 5_000_000_000
/// Valid 32-byte base58 blockhash; the real message layout binds its bytes.
private let defaultBlockhash = "52Y2w7NXvFk4zUsVGXaq3ai8xBVNV8FX7aME2Vpz2tH"
private let defaultLastValidBlockHeight: UInt64 = 1_000
/// Raw 32-byte form of the public stake program address.
private let stakeProgramBytes: [UInt8] = [
    6, 161, 216, 23, 145, 55, 84, 42, 152, 52, 55, 189, 254, 42, 122, 178,
    85, 127, 83, 92, 138, 120, 114, 43, 104, 164, 157, 192, 0, 0, 0, 0,
]

/// Programmable Devnet RPC double; records the messages priced with fees.
private final class FakeRPC: DevnetRPCSending, @unchecked Sendable {
    private struct State {
        var genesis: String = DevnetRPC.devnetGenesisHash
        var balance: UInt64 = defaultBalanceLamports
        var blockhash: String = defaultBlockhash
        var lastValidBlockHeight: UInt64 = defaultLastValidBlockHeight
        var currentHeight: UInt64 = defaultLastValidBlockHeight - 100
        var fee: UInt64? = defaultFeeLamports
        var simulation = SimulatedTransaction(failed: false, errorMessage: nil)
        var simulationCheck: StakeSimulationCheck?
        var pricedMessages: [Data] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func setGenesis(_ value: String) { state.withLock { $0.genesis = value } }
    func setBalance(_ value: UInt64) { state.withLock { $0.balance = value } }
    func setFee(_ value: UInt64?) { state.withLock { $0.fee = value } }
    func setSimulation(_ value: SimulatedTransaction) { state.withLock { $0.simulation = value } }
    func setCurrentHeight(_ value: UInt64) { state.withLock { $0.currentHeight = value } }

    var pricedMessages: [Data] {
        state.withLock { $0.pricedMessages }
    }

    var simulationCheck: StakeSimulationCheck? {
        state.withLock { $0.simulationCheck }
    }

    func validatorDetails(for vote: WalletAddress) async throws -> ValidatorDetails {
        ValidatorDetails(identity: vote, name: "Example", commission: 5, lastVoteSlot: 123)
    }

    func genesisHash() async throws -> String {
        state.withLock { $0.genesis }
    }

    func balance(of address: WalletAddress) async throws -> UInt64 {
        state.withLock { $0.balance }
    }

    func latestBlockhash() async throws -> (blockhash: String, lastValidBlockHeight: UInt64) {
        state.withLock { ($0.blockhash, $0.lastValidBlockHeight) }
    }

    func feeForMessage(_ message: Data) async throws -> UInt64? {
        state.withLock { slot in
            slot.pricedMessages.append(message)
            return slot.fee
        }
    }

    func simulate(_ message: Data, checking check: StakeSimulationCheck?) async throws -> SimulatedTransaction {
        state.withLock { slot in
            slot.simulationCheck = check
            return slot.simulation
        }
    }

    func currentBlockHeight() async throws -> UInt64 {
        state.withLock { $0.currentHeight }
    }
}

/// Signing double that counts requests; quoting must never reach it.
private final class CountingWallet: WalletSigning, @unchecked Sendable {
    private let signCount = OSAllocatedUnfairLock(initialState: 0)

    func sign(_ message: ApprovedMessage) async throws -> Signature {
        signCount.withLock { $0 += 1 }
        throw WalletError.noWallet
    }

    func activeAddress() async throws -> WalletAddress? {
        WalletAddress(sourceAddress)
    }

    var requestCount: Int {
        signCount.withLock { $0 }
    }
}

@Suite("Transaction quote review")
struct TransactionQuoteTests {
    private func makeIntent(amountSOL: String = defaultAmountSOL) throws -> TransactionIntent {
        try TransactionIntent(
            action: .delegateStake,
            amountSOL: amountSOL,
            source: WalletAddress(sourceAddress),
            destination: WalletAddress(destinationAddress),
            voteAccount: WalletAddress(voteAccountAddress)
        )
    }

    @Test("The review simulates the observed stake amount and distinguishes full from manual withdrawal")
    func quoteChecksTheExpectedStakeState() async throws {
        let rpc = FakeRPC()
        let quoter = TransactionQuoter(rpc: rpc, wallet: CountingWallet())
        let delegate = try makeIntent()
        let reviewed = try await quoter.quote(delegate)
        #expect(reviewed.validator?.commission == 5)
        #expect(reviewed.validator?.lastVoteSlot == 123)
        #expect(rpc.simulationCheck == .stakeAmount(delegate.destination, delegate.amountLamports))

        let owner = WalletAddress(sourceAddress)
        let stake = WalletAddress(destinationAddress)
        let withdrawal = TransactionIntent(
            action: .withdrawStake,
            amountLamports: defaultAmountLamports,
            source: owner,
            destination: owner,
            stakeAccount: stake
        )
        _ = try await quoter.quote(withdrawal, requiresFullWithdrawal: true)
        #expect(rpc.simulationCheck == .fullWithdrawal(stake))

        _ = try await quoter.quote(withdrawal)
        #expect(rpc.simulationCheck == nil)
    }

    @Test("A non-Devnet genesis is rejected before any review state is trusted")
    func nonDevnetGenesisIsRejected() async throws {
        let rpc = FakeRPC()
        let foreignGenesis = "NotTheDevnetGenesisHashXXXXXXXXXXXXXXXXXXXXXX"
        rpc.setGenesis(foreignGenesis)
        let wallet = CountingWallet()
        let quoter = TransactionQuoter(rpc: rpc, wallet: wallet)
        let intent = try makeIntent()

        await #expect(throws: QuoteError.clusterMismatch(observed: foreignGenesis)) {
            try await quoter.quote(intent)
        }
        #expect(wallet.requestCount == 0)
    }

    @Test("Amounts with more than nine decimals are rejected")
    func moreThanNineDecimalsIsRejected() async throws {
        let wallet = CountingWallet()

        #expect(throws: SOLAmountError.tooManyDecimals("1.1234567891")) {
            try makeIntent(amountSOL: "1.1234567891")
        }
        #expect(wallet.requestCount == 0)
    }

    @Test("Lamport overflow is rejected")
    func lamportOverflowIsRejected() async throws {
        let wallet = CountingWallet()

        #expect(throws: SOLAmountError.overflow("184467440737.09551616")) {
            try makeIntent(amountSOL: "184467440737.09551616")
        }
        #expect(wallet.requestCount == 0)
    }

    @Test("A missing message fee disables approval")
    func missingFeeDisablesApproval() async throws {
        let rpc = FakeRPC()
        rpc.setFee(nil)
        let wallet = CountingWallet()
        let quoter = TransactionQuoter(rpc: rpc, wallet: wallet)
        let intent = try makeIntent()

        await #expect(throws: QuoteError.feeUnavailable) {
            try await quoter.quote(intent)
        }
        #expect(wallet.requestCount == 0)
    }

    @Test("Insufficient funds including the fee are rejected")
    func insufficientFundsIncludingFeeIsRejected() async throws {
        let rpc = FakeRPC()
        let available: UInt64 = defaultAmountLamports + defaultFeeLamports - 1
        rpc.setBalance(available)
        let wallet = CountingWallet()
        let quoter = TransactionQuoter(rpc: rpc, wallet: wallet)
        let intent = TransactionIntent(
            action: .createStake,
            amountLamports: defaultAmountLamports,
            source: WalletAddress(sourceAddress),
            destination: WalletAddress(destinationAddress)
        )

        await #expect(throws: QuoteError.insufficientFunds(
            needed: defaultAmountLamports + defaultFeeLamports,
            available: available
        )) {
            try await quoter.quote(intent)
        }
        #expect(wallet.requestCount == 0)
    }

    @Test("Delegation pays only the fee from the wallet balance")
    func delegationDoesNotChargeTheStakeAmountToTheWallet() async throws {
        let rpc = FakeRPC()
        rpc.setBalance(defaultFeeLamports)
        let wallet = CountingWallet()
        let quoter = TransactionQuoter(rpc: rpc, wallet: wallet)

        let quote = try await quoter.quote(makeIntent())

        #expect(quote.balanceLamports == defaultFeeLamports)
        #expect(wallet.requestCount == 0)
    }

    @Test("An address must decode to exactly 32 bytes")
    func shortBase58AccountIsRejected() async throws {
        let rpc = FakeRPC()
        let wallet = CountingWallet()
        let quoter = TransactionQuoter(rpc: rpc, wallet: wallet)
        let intent = TransactionIntent(
            action: .deactivateStake,
            amountLamports: 0,
            source: WalletAddress(sourceAddress),
            destination: WalletAddress("111")
        )

        await #expect(throws: QuoteError.incompleteIntent("The address 111 is not a 32-byte base58 value.")) {
            try await quoter.quote(intent)
        }
        #expect(wallet.requestCount == 0)
    }

    @Test("A simulation rejection is surfaced instead of approval")
    func simulationRejectionIsSurfaced() async throws {
        let rpc = FakeRPC()
        rpc.setSimulation(SimulatedTransaction(failed: true, errorMessage: "InstructionFailed"))
        let wallet = CountingWallet()
        let quoter = TransactionQuoter(rpc: rpc, wallet: wallet)
        let intent = try makeIntent()

        await #expect(throws: QuoteError.simulationFailed("InstructionFailed")) {
            try await quoter.quote(intent)
        }
        #expect(wallet.requestCount == 0)
    }

    @Test("An expired blockhash requires a refreshed quote")
    func expiredQuoteIsRejected() async throws {
        let rpc = FakeRPC()
        rpc.setCurrentHeight(defaultLastValidBlockHeight + 1)
        let wallet = CountingWallet()
        let quoter = TransactionQuoter(rpc: rpc, wallet: wallet)
        let intent = try makeIntent()

        await #expect(throws: QuoteError.expiredBlockhash) {
            try await quoter.quote(intent)
        }
        #expect(wallet.requestCount == 0)
    }

    @Test("A successful quote exposes the reviewed operation and binds one message")
    func successfulQuoteExposesTheReviewedOperation() async throws {
        let rpc = FakeRPC()
        let wallet = CountingWallet()
        let quoter = TransactionQuoter(rpc: rpc, wallet: wallet)
        let intent = try makeIntent()

        let quote = try await quoter.quote(intent)

        #expect(quote.intent == intent)
        #expect(quote.intent.action == .delegateStake)
        #expect(quote.intent.amountLamports == defaultAmountLamports)
        #expect(quote.intent.source.value == sourceAddress)
        #expect(quote.intent.destination.value == destinationAddress)
        #expect(quote.feeLamports == defaultFeeLamports)
        #expect(quote.balanceLamports == defaultBalanceLamports)
        #expect(quote.recentBlockhash == defaultBlockhash)
        #expect(quote.lastValidBlockHeight == defaultLastValidBlockHeight)

        // The priced bytes are a real Devnet message: compact header, the
        // stake delegation accounts, the bound blockhash and the native
        // DelegateStake instruction.
        let sourceBytes = try #require(Base58.decode(sourceAddress))
        let stakeBytes = try #require(Base58.decode(destinationAddress))
        let voteBytes = try #require(Base58.decode(voteAccountAddress))
        let blockhashBytes = try #require(Base58.decode(defaultBlockhash))
        var expected: [UInt8] = [1, 0, 2] // writable payer, two readonly unsigned
        expected.append(4)
        expected.append(contentsOf: sourceBytes) // writable fee payer (staker)
        expected.append(contentsOf: stakeBytes) // writable (stake account)
        expected.append(contentsOf: voteBytes) // readonly (vote account)
        expected.append(contentsOf: stakeProgramBytes) // readonly (program)
        expected.append(contentsOf: blockhashBytes)
        expected.append(1)
        expected.append(3) // program id index
        expected.append(3)
        expected.append(contentsOf: [1, 2, 0])
        expected.append(4)
        expected.append(contentsOf: [0x02, 0x00, 0x00, 0x00])
        #expect([UInt8](quote.messageData) == expected)

        #expect(rpc.pricedMessages == [quote.messageData])
        #expect(!quote.isExpired(atHeight: quote.lastValidBlockHeight - 1))
        #expect(!quote.isExpired(atHeight: quote.lastValidBlockHeight))
        #expect(quote.isExpired(atHeight: quote.lastValidBlockHeight + 1))
        #expect(wallet.requestCount == 0)
    }
}
