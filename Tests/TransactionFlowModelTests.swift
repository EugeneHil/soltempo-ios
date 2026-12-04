import Foundation
import Testing
import WalletCore
import os
@testable import SolTempo

private let sourceAddress = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
private let destinationAddress = "Gr8Zs6CuR8trZ5eD8innhZKBU4p5DToXicfu2tPRsJXZ"
private let defaultFeeLamports: UInt64 = 5_000
private let defaultBalanceLamports: UInt64 = 5_000_000_000
private let defaultBlockhash = "FlowBlockhash111111111111111111111111111111"
private let defaultLastValidBlockHeight: UInt64 = 1_000

private final class FlowCountingWallet: WalletSigning, @unchecked Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)

    func sign(_ message: ApprovedMessage) async throws -> Signature {
        count.withLock { $0 += 1 }
        return Signature(bytes: Data([0x5A]))
    }

    func activeAddress() async throws -> WalletAddress? {
        WalletAddress(sourceAddress)
    }

    var requestCount: Int {
        count.withLock { $0 }
    }
}

private final class FlowFakeSender: TransactionSending, @unchecked Sendable {
    private struct State {
        var sendCount = 0
        var status: SignatureStatus = .notFound
        var coverage: HistoryCoverage = .covered
        var height: UInt64 = defaultLastValidBlockHeight - 500
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func setStatus(_ value: SignatureStatus) {
        state.withLock { $0.status = value }
    }

    func setHeight(_ value: UInt64) {
        state.withLock { $0.height = value }
    }

    var sendCount: Int {
        state.withLock { $0.sendCount }
    }

    func send(_ message: Data) async throws {
        state.withLock { $0.sendCount += 1 }
    }

    func status(of signature: Signature) async throws -> SignatureStatus {
        state.withLock { $0.status }
    }

    func historyCoverage(for signature: Signature) async throws -> HistoryCoverage {
        state.withLock { $0.coverage }
    }

    func currentBlockHeight() async throws -> UInt64 {
        state.withLock { $0.height }
    }
}

/// Minimal RPC double; the flow model never quotes on these paths.
private struct FlowStubRPC: DevnetRPCSending {
    func genesisHash() async throws -> String { DevnetRPC.devnetGenesisHash }
    func balance(of address: WalletAddress) async throws -> UInt64 { defaultBalanceLamports }
    func latestBlockhash() async throws -> (blockhash: String, lastValidBlockHeight: UInt64) {
        (defaultBlockhash, defaultLastValidBlockHeight)
    }
    func feeForMessage(_ message: Data) async throws -> UInt64? { defaultFeeLamports }
    func simulate(_ message: Data) async throws -> SimulatedTransaction {
        SimulatedTransaction(failed: false, errorMessage: nil)
    }
    func currentBlockHeight() async throws -> UInt64 { defaultLastValidBlockHeight - 500 }
}

enum FlowJournalTestError: Error, Equatable {
    case simulatedWriteFailure
}

/// In-memory journal double; counts saves and can fail writes on demand.
private final class InMemoryPendingTransactionStore: PendingTransactionStore, @unchecked Sendable {
    private struct Slot {
        var records: [PendingTransactionRecord] = []
        var saveCount = 0
        var failWrites = false
    }

    private let state = OSAllocatedUnfairLock(initialState: Slot())

    func save(_ record: PendingTransactionRecord) throws {
        try state.withLock { slot in
            guard !slot.failWrites else { throw FlowJournalTestError.simulatedWriteFailure }
            slot.saveCount += 1
            slot.records.removeAll { $0.intent == record.intent }
            slot.records.append(record)
        }
    }

    func records() throws -> [PendingTransactionRecord] {
        state.withLock { $0.records }
    }

    func remove(_ record: PendingTransactionRecord) throws {
        state.withLock { slot in
            slot.records.removeAll { $0 == record }
        }
    }

    func record(for intent: TransactionIntent) throws -> PendingTransactionRecord? {
        state.withLock { slot in
            slot.records.first { $0.intent == intent }
        }
    }
}

@Suite("Transaction approval flow model")
@MainActor
struct TransactionFlowModelTests {
    private func makeIntent(action: TransactionIntent.Action = .delegateStake) throws -> TransactionIntent {
        try TransactionIntent(
            action: action,
            amountSOL: "2",
            source: WalletAddress(sourceAddress),
            destination: WalletAddress(destinationAddress)
        )
    }

    private func makeQuote(intent: TransactionIntent, blockhash: String = defaultBlockhash) -> TransactionQuote {
        TransactionQuote(
            intent: intent,
            feeLamports: defaultFeeLamports,
            balanceLamports: defaultBalanceLamports,
            recentBlockhash: blockhash,
            lastValidBlockHeight: defaultLastValidBlockHeight,
            messageData: StakeMessageAssembler.assemble(intent: intent, recentBlockhash: blockhash)
        )
    }

    private func makeModel()
        -> (model: TransactionFlowModel, wallet: FlowCountingWallet, sender: FlowFakeSender, store: InMemoryPendingTransactionStore)
    {
        let wallet = FlowCountingWallet()
        let sender = FlowFakeSender()
        let store = InMemoryPendingTransactionStore()
        let quoter = TransactionQuoter(rpc: FlowStubRPC(), wallet: wallet)
        let coordinator = TransactionCoordinator(sender: sender, wallet: wallet, store: store)
        let model = TransactionFlowModel(quoter: quoter, coordinator: coordinator)
        return (model, wallet, sender, store)
    }

    @Test("Approving a quote surfaces the pending receipt")
    func approvingSurfacesThePendingReceipt() async throws {
        let (model, wallet, sender, store) = makeModel()
        let intent = try makeIntent()

        await model.approve(makeQuote(intent: intent))

        #expect(model.receipt == Receipt(intent: intent, signature: Signature(bytes: Data([0x5A])), state: .pending))
        #expect(model.errorMessage == nil)
        #expect(try store.records().count == 1)
        #expect(sender.sendCount == 1)
        #expect(wallet.requestCount == 1)
    }

    @Test("Approving a blocked intent surfaces an actionable error")
    func approvingABlockedIntentSurfacesAnError() async throws {
        let (model, wallet, _, store) = makeModel()
        let intent = try makeIntent()
        await model.approve(makeQuote(intent: intent))

        await model.approve(makeQuote(intent: intent, blockhash: "RefreshedBlockhash"))

        #expect(model.errorMessage != nil)
        #expect(try store.records().count == 1)
        #expect(wallet.requestCount == 1)
    }

    @Test("Reconciling closes journaled confirmations")
    func reconcilingClosesJournaledConfirmations() async throws {
        let (model, wallet, sender, store) = makeModel()
        let intent = try makeIntent()
        await model.approve(makeQuote(intent: intent))
        #expect(try store.records().count == 1)

        sender.setStatus(.confirmed)
        await model.reconcile()

        #expect(try store.records().isEmpty)
        let closed = await model.closedReceipts
        #expect(closed == [Receipt(intent: intent, signature: Signature(bytes: Data([0x5A])), state: .confirmed)])
        #expect(wallet.requestCount == 1)
    }

    @Test("Reconciling keeps undecided records journaled and pending")
    func reconcilingKeepsUndecidedRecordsPending() async throws {
        let (model, _, sender, store) = makeModel()
        let intent = try makeIntent()
        await model.approve(makeQuote(intent: intent))

        sender.setStatus(.notFound)
        sender.setHeight(defaultLastValidBlockHeight - 1)
        await model.reconcile()

        #expect(try store.records().count == 1)
        await model.reconcile()
        let closed = await model.closedReceipts
        #expect(closed.isEmpty)
    }
}
