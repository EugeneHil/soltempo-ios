import Foundation
import Testing
import WalletCore
import os
@testable import SolTempo

/// Public, non-secret addresses used as review labels only. The source reuses
/// the published recovery vector address; it is never funded by these tests.
private let sourceAddress = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
private let destinationAddress = "Gr8Zs6CuR8trZ5eD8innhZKBU4p5DToXicfu2tPRsJXZ"
private let defaultAmountSOL = "2"
private let defaultAmountLamports: UInt64 = 2_000_000_000
private let defaultFeeLamports: UInt64 = 5_000
private let defaultBalanceLamports: UInt64 = 5_000_000_000
private let defaultBlockhash = "FakeBlockhash11111111111111111111111111111111"
private let defaultLastValidBlockHeight: UInt64 = 1_000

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

    func simulate(_ message: Data) async throws -> SimulatedTransaction {
        state.withLock { $0.simulation }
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
            destination: WalletAddress(destinationAddress)
        )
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
        let intent = try makeIntent()

        await #expect(throws: QuoteError.insufficientFunds(
            needed: defaultAmountLamports + defaultFeeLamports,
            available: available
        )) {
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
        rpc.setCurrentHeight(defaultLastValidBlockHeight)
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
        #expect(quote.messageData == ((try? StakeMessageAssembler.assemble(intent: intent, recentBlockhash: defaultBlockhash)) ?? Data()))
        #expect(!quote.messageData.isEmpty)
        #expect(rpc.pricedMessages == [quote.messageData])
        #expect(!quote.isExpired(atHeight: quote.lastValidBlockHeight - 1))
        #expect(quote.isExpired(atHeight: quote.lastValidBlockHeight))
        #expect(wallet.requestCount == 0)
    }
}
