import Foundation
import Testing
import WalletCore
import os
@testable import SolTempo

private let sourceAddress = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
private let destinationAddress = "Gr8Zs6CuR8trZ5eD8innhZKBU4p5DToXicfu2tPRsJXZ"
private let defaultFeeLamports: UInt64 = 5_000
private let defaultBalanceLamports: UInt64 = 5_000_000_000
/// Valid 32-byte base58 blockhash; the real message layout binds its bytes.
private let defaultBlockhash = "8wqBEaP8DYyD5jNvZrW7vMUP7Ph3Yp55XF1HQYRjNCz"
private let defaultLastValidBlockHeight: UInt64 = 1_000

private final class FlowCountingWallet: WalletSigning, @unchecked Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)

    func sign(_ message: ApprovedMessage) async throws -> Signature {
        count.withLock { $0 += 1 }
        return Signature(bytes: Data(repeating: 0x5A, count: 64))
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

/// Programmable RPC double with a genesis call counter: the withdrawal
/// destination policy must reject before any network access.
private final class FlowFakeRPC: DevnetRPCSending, @unchecked Sendable {
    private struct Slot {
        var genesis = DevnetRPC.devnetGenesisHash
        var balance = defaultBalanceLamports
        var fee: UInt64? = defaultFeeLamports
        var simulation = SimulatedTransaction(failed: false, errorMessage: nil)
        var genesisCalls = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: Slot())

    func setFee(_ value: UInt64?) {
        state.withLock { $0.fee = value }
    }

    var genesisCallCount: Int {
        state.withLock { $0.genesisCalls }
    }

    func validatorDetails(for vote: WalletAddress) async throws -> ValidatorDetails {
        ValidatorDetails(identity: vote, name: "Example", commission: 5, lastVoteSlot: 123)
    }

    func genesisHash() async throws -> String {
        state.withLock { slot in
            slot.genesisCalls += 1
            return slot.genesis
        }
    }

    func balance(of address: WalletAddress) async throws -> UInt64 {
        state.withLock { $0.balance }
    }

    func latestBlockhash() async throws -> (blockhash: String, lastValidBlockHeight: UInt64) {
        (defaultBlockhash, defaultLastValidBlockHeight)
    }

    func feeForMessage(_ message: Data) async throws -> UInt64? {
        state.withLock { $0.fee }
    }

    func simulate(_ message: Data, checking check: StakeSimulationCheck?) async throws -> SimulatedTransaction {
        state.withLock { $0.simulation }
    }

    func currentBlockHeight() async throws -> UInt64 {
        defaultLastValidBlockHeight - 500
    }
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
            destination: WalletAddress(destinationAddress),
            voteAccount: WalletAddress(destinationAddress)
        )
    }

    private func review(_ intent: TransactionIntent, in model: TransactionFlowModel) async throws -> TransactionQuote {
        await model.review(intent)
        return try #require(model.draftQuote)
    }

    private func makeModel()
        -> (model: TransactionFlowModel, wallet: FlowCountingWallet, sender: FlowFakeSender, store: InMemoryPendingTransactionStore, rpc: FlowFakeRPC)
    {
        let wallet = FlowCountingWallet()
        let sender = FlowFakeSender()
        let store = InMemoryPendingTransactionStore()
        let rpc = FlowFakeRPC()
        let quoter = TransactionQuoter(rpc: rpc, wallet: wallet)
        let coordinator = TransactionCoordinator(sender: sender, wallet: wallet, store: store)
        let model = TransactionFlowModel(quoter: quoter, coordinator: coordinator)
        return (model, wallet, sender, store, rpc)
    }

    @Test("A creation binds its transient signer to the reviewed account")
    func creationBindsSigner() async throws {
        let (model, wallet, sender, store, _) = makeModel()
        let staged = try StakeInstructions.makeCreateIntent(
            payer: WalletAddress(sourceAddress), fundingSOL: "2", rentReserve: 844_600
        )
        await model.reviewPrepared { (staged.intent, staged.transientSigner) }
        let quote = try #require(model.draftQuote)
        await model.approve(quote)
        #expect(wallet.requestCount == 1)
        #expect(sender.sendCount == 1)
        #expect(try store.records().first?.intent.destination == staged.transientSigner.address)
    }

    @Test("Expiry during review requires a fresh quote before signing")
    func expiryBeforeApproval() async throws {
        let (model, wallet, sender, store, _) = makeModel()
        let quote = try await review(makeIntent(), in: model)
        sender.setHeight(quote.lastValidBlockHeight + 1)
        await model.approve(quote)
        #expect(model.draftQuote == nil)
        #expect(model.errorMessage != nil)
        #expect(wallet.requestCount == 0)
        #expect(try store.records().isEmpty)
        #expect(sender.sendCount == 0)
    }

    @Test("Polling confirms the original signature without another submission")
    func pollingConfirmsOriginalSignature() async throws {
        let (model, wallet, sender, store, _) = makeModel()
        let quote = try await review(makeIntent(), in: model)
        await model.approve(quote)
        let signature = try #require(model.receipt?.signature)
        sender.setStatus(.confirmed)
        await model.poll()
        #expect(model.receipt?.state == .confirmed)
        #expect(model.closedReceipts.first?.signature == signature)
        #expect(model.observedAt[signature.bytes] != nil)
        #expect(model.closedReceipts.first?.explorerURL?.absoluteString ==
            "https://explorer.solana.com/tx/\(Base58.encode(signature.bytes))?cluster=devnet")
        #expect(model.pendingReceipts.isEmpty)
        #expect(try store.records().isEmpty)
        #expect(wallet.requestCount == 1)
        #expect(sender.sendCount == 1)
    }

    @Test("Relaunch restores the original Explorer link")
    func restoredLink() async throws {
        let (model, wallet, sender, store, rpc) = makeModel()
        let quote = try await review(makeIntent(), in: model)
        await model.approve(quote)
        let original = try #require(model.receipt)
        let restored = TransactionFlowModel(
            quoter: TransactionQuoter(rpc: rpc, wallet: wallet),
            coordinator: TransactionCoordinator(sender: sender, wallet: wallet, store: store)
        )
        sender.setStatus(.confirmed)
        await restored.poll()
        #expect(restored.closedReceipts.first?.explorerURL == original.explorerURL)
        #expect(restored.closedReceipts.first?.state == .confirmed)
        #expect(sender.sendCount == 1)
    }

    @Test("Changing tabs invalidates the previous review")
    func changingTabsInvalidatesReview() async throws {
        let (model, wallet, sender, _, _) = makeModel()
        let quote = try await review(makeIntent(), in: model)
        model.selectTab(.compose)
        await model.approve(quote)
        #expect(model.draftQuote == nil)
        #expect(wallet.requestCount == 0)
        #expect(sender.sendCount == 0)
    }

    @Test("Approving a quote surfaces the pending receipt")
    func approvingSurfacesThePendingReceipt() async throws {
        let (model, wallet, sender, store, _) = makeModel()
        let intent = try makeIntent()

        let quote = try await review(intent, in: model)
        await model.approve(quote)

        #expect(model.receipt == Receipt(intent: intent, signature: Signature(bytes: Data(repeating: 0x5A, count: 64)), state: .pending, estimatedFee: defaultFeeLamports))
        #expect(model.errorMessage == nil)
        #expect(try store.records().count == 1)
        #expect(sender.sendCount == 1)
        #expect(wallet.requestCount == 1)
    }

    @Test("Approving a blocked intent surfaces an actionable error")
    func approvingABlockedIntentSurfacesAnError() async throws {
        let (model, wallet, _, store, _) = makeModel()
        let intent = try makeIntent()
        let quote = try await review(intent, in: model)
        await model.approve(quote)

        await model.approve(quote)

        #expect(model.errorMessage != nil)
        #expect(try store.records().count == 1)
        #expect(wallet.requestCount == 1)
    }

    @Test("Reconciling closes journaled confirmations")
    func reconcilingClosesJournaledConfirmations() async throws {
        let (model, wallet, sender, store, _) = makeModel()
        let intent = try makeIntent()
        let quote = try await review(intent, in: model)
        await model.approve(quote)
        #expect(try store.records().count == 1)

        sender.setStatus(.confirmed)
        await model.reconcile()

        #expect(try store.records().isEmpty)
        let closed = model.closedReceipts
        #expect(closed == [Receipt(intent: intent, signature: Signature(bytes: Data(repeating: 0x5A, count: 64)), state: .confirmed, estimatedFee: defaultFeeLamports, completedAt: closed.first?.completedAt)])
        #expect(wallet.requestCount == 1)
    }

    @Test("Reconciling keeps undecided records journaled and pending")
    func reconcilingKeepsUndecidedRecordsPending() async throws {
        let (model, _, sender, store, _) = makeModel()
        let intent = try makeIntent()
        let quote = try await review(intent, in: model)
        await model.approve(quote)

        sender.setStatus(.notFound)
        sender.setHeight(defaultLastValidBlockHeight - 1)
        await model.reconcile()

        #expect(try store.records().count == 1)
        await model.reconcile()
        #expect(model.pendingReceipts == [model.receipt].compactMap { $0 })
        let closed = model.closedReceipts
        #expect(closed.isEmpty)
    }

    @Test("Reviewing an intent surfaces the draft quote")
    func reviewingSurfacesTheDraftQuote() async throws {
        let (model, _, _, _, _) = makeModel()
        let intent = try makeIntent()

        await model.review(intent)

        let draft = try #require(model.draftQuote)
        #expect(draft.intent == intent)
        #expect(draft.feeLamports == defaultFeeLamports)
        #expect(draft.recentBlockhash == defaultBlockhash)
        #expect(draft.messageData == ((try? StakeMessageAssembler.assemble(intent: intent, recentBlockhash: defaultBlockhash)) ?? Data()))
        #expect(model.errorMessage == nil)
    }

    @Test("Quote failures surface as review messages without a draft")
    func quoteFailuresSurfaceAsReviewMessages() async throws {
        let (model, _, _, _, rpc) = makeModel()
        rpc.setFee(nil)
        let intent = try makeIntent()

        await model.review(intent)

        #expect(model.draftQuote == nil)
        #expect(model.errorMessage != nil)
    }

    @Test("Withdrawals may only target the owner's wallet and reject before any network access")
    func withdrawalsTargetOnlyTheOwnerWallet() async throws {
        let (model, _, _, _, rpc) = makeModel()
        let foreignIntent = try TransactionIntent(
            action: .withdrawStake,
            amountSOL: "2",
            source: WalletAddress(sourceAddress),
            destination: WalletAddress(destinationAddress)
        )

        await model.review(foreignIntent)

        #expect(model.draftQuote == nil)
        #expect(model.errorMessage != nil)
        #expect(rpc.genesisCallCount == 0)
    }

    @Test("Editing the operation invalidates approval of the stale quote")
    func editingTheOperationInvalidatesApproval() async throws {
        let (model, wallet, sender, store, _) = makeModel()
        let firstIntent = try makeIntent()
        await model.review(firstIntent)
        let staleQuote = try #require(model.draftQuote)

        model.invalidateReview()
        await model.approve(staleQuote)
        #expect(wallet.requestCount == 0)
        #expect(model.draftQuote == nil)

        let secondIntent = try makeIntent(action: .deactivateStake)
        await model.review(secondIntent)
        let freshQuote = try #require(model.draftQuote)
        #expect(freshQuote != staleQuote)

        await model.approve(staleQuote)
        #expect(model.errorMessage != nil)
        #expect(try store.records().isEmpty)
        #expect(wallet.requestCount == 0)
        #expect(sender.sendCount == 0)

        await model.approve(freshQuote)
        #expect(model.errorMessage == nil)
        #expect(model.receipt == Receipt(intent: secondIntent, signature: Signature(bytes: Data(repeating: 0x5A, count: 64)), state: .pending, estimatedFee: defaultFeeLamports))
        #expect(wallet.requestCount == 1)
    }

    @Test("Editing the form during stake amount lookup discards the prepared intent")
    func editingDuringIntentPreparationDiscardsTheIntent() async throws {
        let (model, _, _, _, rpc) = makeModel()
        let intent = try makeIntent()

        await model.review {
            model.invalidateReview()
            return intent
        }

        #expect(model.draftQuote == nil)
        #expect(rpc.genesisCallCount == 0)
    }
}
