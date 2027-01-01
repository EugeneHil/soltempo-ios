import Foundation
import Testing
import WalletCore
import os
@testable import SolTempo

/// Public, non-secret addresses used as review labels only.
private let sourceAddress = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
private let destinationAddress = "Gr8Zs6CuR8trZ5eD8innhZKBU4p5DToXicfu2tPRsJXZ"
private let defaultFeeLamports: UInt64 = 5_000
private let defaultBalanceLamports: UInt64 = 5_000_000_000
/// Valid 32-byte base58 blockhash; the real message layout binds its bytes.
private let defaultBlockhash = "52Y2w7NXvFk4zUsVGXaq3ai8xBVNV8FX7aME2Vpz2tH"
private let defaultLastValidBlockHeight: UInt64 = 1_000

/// Signing double that counts requests and returns a stable fake signature.
private final class CountingWallet: WalletSigning, @unchecked Sendable {
    private struct State {
        var count = 0
        var signature: Signature = Signature(bytes: Data(repeating: 0x5A, count: 64))
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Makes subsequent signatures distinct from earlier ones.
    func rotateSignature() {
        state.withLock { $0.signature = Signature(bytes: Data(repeating: 0x5B, count: 64)) }
    }

    func sign(_ message: ApprovedMessage) async throws -> Signature {
        state.withLock { slot in
            slot.count += 1
            return slot.signature
        }
    }

    func activeAddress() async throws -> WalletAddress? {
        WalletAddress(sourceAddress)
    }

    var requestCount: Int {
        state.withLock { $0.count }
    }
}

/// Programmable sending double: records sends, simulates statuses, coverage
/// and heights, and can throw on send or status like a flaky transport.
private final class FakeSender: TransactionSending, @unchecked Sendable {
    private struct State {
        var sendCount = 0
        var statusCount = 0
        var executionFee: UInt64?
        var sendError: Error?
        var status: SignatureStatus = .notFound
        var statusError: Error?
        var coverage: HistoryCoverage = .unavailable
        var height: UInt64 = defaultLastValidBlockHeight - 500
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func setExecutionFee(_ value: UInt64) {
        state.withLock { $0.executionFee = value }
    }

    func executionFee(for signature: Signature) async throws -> UInt64? {
        state.withLock { $0.executionFee }
    }

    func makeSendThrow(_ error: Error) {
        state.withLock { $0.sendError = error }
    }

    func makeStatusThrow(_ error: Error) {
        state.withLock { $0.statusError = error }
    }

    func setStatus(_ value: SignatureStatus) {
        state.withLock { $0.status = value }
    }

    func setCoverage(_ value: HistoryCoverage) {
        state.withLock { $0.coverage = value }
    }

    func setHeight(_ value: UInt64) {
        state.withLock { $0.height = value }
    }

    var sendCount: Int {
        state.withLock { $0.sendCount }
    }

    func send(_ message: Data) async throws {
        try state.withLock { slot in
            slot.sendCount += 1
            if let error = slot.sendError { throw error }
        }
    }

    var statusCount: Int { state.withLock { $0.statusCount } }

    func status(of signature: Signature) async throws -> SignatureStatus {
        try state.withLock { slot in
            slot.statusCount += 1
            if let error = slot.statusError { throw error }
            return slot.status
        }
    }

    func historyCoverage(for signature: Signature) async throws -> HistoryCoverage {
        state.withLock { $0.coverage }
    }

    func currentBlockHeight() async throws -> UInt64 {
        state.withLock { $0.height }
    }
}

enum JournalTestError: Error, Equatable {
    case simulatedWriteFailure
}

/// In-memory journal double; counts saves and can fail writes on demand.
private final class InMemoryPendingTransactionStore: PendingTransactionStore, @unchecked Sendable {
    private struct State {
        var records: [PendingTransactionRecord] = []
        var saveCount = 0
        var failWrites = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func armWriteFailures() {
        state.withLock { $0.failWrites = true }
    }

    var saveCount: Int {
        state.withLock { $0.saveCount }
    }

    func save(_ record: PendingTransactionRecord) throws {
        try state.withLock { slot in
            guard !slot.failWrites else { throw JournalTestError.simulatedWriteFailure }
            slot.saveCount += 1
            slot.records.removeAll { $0.intent.submissionKey == record.intent.submissionKey }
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
}

private struct SendTransportError: Error, CustomStringConvertible {
    let description = "simulated timeout after server acceptance"
}

@Suite("Transaction submission and reconciliation")
struct TransactionCoordinatorTests {
    private func makeIntent(action: TransactionIntent.Action = .delegateStake, amountSOL: String = "2") throws -> TransactionIntent {
        try TransactionIntent(
            action: action,
            amountSOL: amountSOL,
            source: WalletAddress(sourceAddress),
            destination: WalletAddress(destinationAddress),
            voteAccount: WalletAddress(destinationAddress)
        )
    }

    private func makeQuote(
        intent: TransactionIntent,
        blockhash: String = defaultBlockhash,
        lastValidHeight: UInt64 = defaultLastValidBlockHeight
    ) -> TransactionQuote {
        TransactionQuote(
            intent: intent,
            feeLamports: defaultFeeLamports,
            balanceLamports: defaultBalanceLamports,
            recentBlockhash: blockhash,
            lastValidBlockHeight: lastValidHeight,
            messageData: (try? StakeMessageAssembler.assemble(intent: intent, recentBlockhash: blockhash)) ?? Data()
        )
    }

    private func makeStack() -> (coordinator: TransactionCoordinator, wallet: CountingWallet, sender: FakeSender, store: InMemoryPendingTransactionStore) {
        let wallet = CountingWallet()
        let sender = FakeSender()
        let store = InMemoryPendingTransactionStore()
        let coordinator = TransactionCoordinator(sender: sender, wallet: wallet, store: store)
        return (coordinator, wallet, sender, store)
    }

    @Test("A pre-reserve journal blocks duplicate delegation after relaunch")
    func legacyDelegationJournal() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FilePendingTransactionStore(directory: directory)
        let signature = Signature(bytes: Data(repeating: 0x31, count: 64))
        let legacy = """
        [{
          "intent": {
            "action": "Delegate stake", "amountLamports": 2000000000,
            "source": "\(sourceAddress)", "destination": "\(destinationAddress)",
            "voteAccount": "\(destinationAddress)"
          },
          "signature": {"bytes": "\(signature.bytes.base64EncodedString())"},
          "recentBlockhash": "\(defaultBlockhash)", "lastValidBlockHeight": 1000,
          "cluster": "devnet", "feeLamports": 5000
        }]
        """
        try Data(legacy.utf8).write(to: store.journalURL)
        let original = try #require(store.records().first)
        #expect(original.intent.rentReserveLamports == nil)
        let otherVote = TransactionIntent(
            action: .delegateStake, amountLamports: original.intent.amountLamports,
            source: original.intent.source, destination: original.intent.destination,
            voteAccount: StakeFixture.voter, rentReserveLamports: 844_600
        )
        #expect(try store.record(for: otherVote) == nil)
        let wallet = CountingWallet()
        let sender = FakeSender()
        let coordinator = TransactionCoordinator(sender: sender, wallet: wallet, store: store)
        let reviewed = TransactionIntent(
            action: .delegateStake, amountLamports: 2_000_000_000,
            source: WalletAddress(sourceAddress), destination: WalletAddress(destinationAddress),
            voteAccount: WalletAddress(destinationAddress), rentReserveLamports: 844_600
        )
        await #expect(throws: ApprovalError.blockedByUnresolvedIntent) {
            try await coordinator.approve(makeQuote(intent: reviewed))
        }
        let opened = try await coordinator.receipt(for: reviewed)
        #expect(opened?.signature == signature)
        #expect(opened?.intent == original.intent)
        #expect(opened?.estimatedFee == 5_000)
        #expect(try store.records() == [original])
        sender.setHeight(defaultLastValidBlockHeight + 1)
        sender.setCoverage(.unavailable)
        await coordinator.reconcile()
        let unresolved = try await coordinator.receipt(for: reviewed)
        #expect(unresolved?.state == .unresolvedHistory)
        #expect(unresolved?.signature == signature)
        #expect(wallet.requestCount == 0)
        #expect(sender.sendCount == 0)
    }

    @Test("Observed stake changes cannot bypass a pending operation")
    func changedObservedStake() async throws {
        for action in [TransactionIntent.Action.delegateStake, .deactivateStake] {
            let (coordinator, wallet, sender, store) = makeStack()
            let initial = try makeIntent(action: action)
            let first = try await coordinator.approve(makeQuote(intent: initial))
            let revised = TransactionIntent(
                action: action, amountLamports: initial.amountLamports + 1_000_000,
                source: initial.source, destination: initial.destination,
                voteAccount: initial.voteAccount,
                rentReserveLamports: action == .delegateStake ? 844_600 : nil
            )
            let quote = makeQuote(intent: revised)
            #expect(quote.messageData == makeQuote(intent: initial).messageData)
            await #expect(throws: ApprovalError.blockedByUnresolvedIntent) {
                try await coordinator.approve(quote)
            }
            let opened = try await coordinator.receipt(for: revised)
            #expect(opened == first)
            #expect(try store.records().count == 1)
            #expect(wallet.requestCount == 1)
            #expect(sender.sendCount == 1)
        }
    }

    @Test("Funding and withdrawal amounts distinguish different instructions")
    func explicitAmountsRemainDistinct() {
        for action in [TransactionIntent.Action.createStake, .withdrawStake] {
            let owner = WalletAddress(sourceAddress)
            let target = WalletAddress(destinationAddress)
            let first = TransactionIntent(
                action: action, amountLamports: 2_000_000_000, source: owner,
                destination: action == .withdrawStake ? owner : target,
                stakeAccount: action == .withdrawStake ? target : nil
            )
            let second = TransactionIntent(
                action: action, amountLamports: 3_000_000_000, source: owner,
                destination: first.destination, stakeAccount: first.stakeAccount
            )
            #expect(first.submissionKey != second.submissionKey)
            #expect(makeQuote(intent: first).messageData != makeQuote(intent: second).messageData)
        }
    }

    @Test("An invalidated review stops approval before signing")
    func invalidatedApproval() async throws {
        let (coordinator, wallet, sender, store) = makeStack()
        let quote = makeQuote(intent: try makeIntent())
        await #expect(throws: ApprovalError.reviewChanged) {
            try await coordinator.approve(quote) { false }
        }
        #expect(wallet.requestCount == 0)
        #expect(store.saveCount == 0)
        #expect(sender.sendCount == 0)
    }

    @Test("Concurrent approvals with different reserve metadata sign exactly once")
    func doubleTapSignsExactlyOnce() async throws {
        let (coordinator, wallet, sender, store) = makeStack()
        let intent = try makeIntent()
        let quote = makeQuote(intent: intent)

        let updated = TransactionIntent(
            action: intent.action, amountLamports: intent.amountLamports,
            source: intent.source, destination: intent.destination,
            voteAccount: intent.voteAccount, rentReserveLamports: 844_600
        )
        let updatedQuote = makeQuote(intent: updated)
        #expect(quote != updatedQuote)
        let firstTask = Task<Receipt, Error> { try await coordinator.approve(quote) }
        let secondTask = Task<Receipt, Error> { try await coordinator.approve(updatedQuote) }
        let outcomes = [await firstTask.result, await secondTask.result]

        let receipts = outcomes.compactMap { try? $0.get() }
        let errors = outcomes.compactMap { outcome -> ApprovalError? in
            if case .failure(let error as ApprovalError) = outcome { return error }
            return nil
        }
        #expect(receipts.count == 1)
        #expect(receipts.first?.state == .pending)
        #expect(errors == [.blockedByUnresolvedIntent])
        #expect(wallet.requestCount == 1)
        #expect(store.saveCount == 1)
        #expect(sender.sendCount == 1)
    }

    @Test("A failed journal write aborts the submission before any send")
    func failedJournalWriteAbortsSubmission() async throws {
        let (coordinator, wallet, sender, store) = makeStack()
        store.armWriteFailures()
        let quote = makeQuote(intent: try makeIntent())

        await #expect(throws: ApprovalError.journalWriteFailed) {
            try await coordinator.approve(quote)
        }
        #expect(wallet.requestCount == 1)
        #expect(sender.sendCount == 0)
        #expect(try store.records().isEmpty)
    }

    @Test("A timeout after server acceptance keeps the record and reconciles without resubmitting")
    func timeoutAfterAcceptanceReconcilesWithoutResubmission() async throws {
        let (coordinator, wallet, sender, store) = makeStack()
        sender.makeSendThrow(SendTransportError())
        let intent = try makeIntent()
        let receipt = try await coordinator.approve(makeQuote(intent: intent))

        #expect(receipt.state == .pending)
        #expect(try store.records().count == 1)

        // Relaunch: a fresh coordinator over the same journal and sender.
        let relaunched = TransactionCoordinator(sender: sender, wallet: wallet, store: store)
        sender.setStatus(.confirmed)
        await relaunched.reconcile()

        #expect(try store.records().isEmpty)
        let closed = await relaunched.closedReceipts()
        #expect(closed == [Receipt(intent: intent, signature: receipt.signature, state: .confirmed, estimatedFee: defaultFeeLamports, completedAt: closed.first?.completedAt)])
        #expect(wallet.requestCount == 1)
        #expect(sender.sendCount == 1)
    }

    @Test("A missing status within validity stays pending")
    func missingStatusWithinValidityStaysPending() async throws {
        let (coordinator, wallet, sender, store) = makeStack()
        let intent = try makeIntent()
        let receipt = try await coordinator.approve(makeQuote(intent: intent))

        sender.setStatus(.notFound)
        sender.setHeight(defaultLastValidBlockHeight)
        await coordinator.reconcile()

        #expect(try store.records().count == 1)
        let opened = try await coordinator.receipt(for: intent)
        #expect(opened == Receipt(intent: intent, signature: receipt.signature, state: .pending, estimatedFee: defaultFeeLamports))
        #expect(wallet.requestCount == 1)
    }

    @Test("Expiry with unavailable history blocks duplicates and opens the original receipt")
    func expiryWithUnavailableHistoryBlocksDuplicates() async throws {
        let (coordinator, wallet, sender, store) = makeStack()
        let intent = try makeIntent()
        let original = try await coordinator.approve(makeQuote(intent: intent))

        sender.setStatus(.notFound)
        sender.setCoverage(.unavailable)
        sender.setHeight(defaultLastValidBlockHeight + 1)
        await coordinator.reconcile()

        await #expect(throws: ApprovalError.blockedByUnresolvedIntent) {
            try await coordinator.approve(makeQuote(intent: intent, blockhash: "Cs8KY3PiWrCMAytMsBRQo8EdGbticVtdvufLnb2UhXh"))
        }
        let opened = try await coordinator.receipt(for: intent)
        #expect(opened == Receipt(intent: intent, signature: original.signature, state: .unresolvedHistory, estimatedFee: defaultFeeLamports))
        #expect(try store.records().count == 1)
        #expect(wallet.requestCount == 1)
        #expect(sender.sendCount == 1)
    }

    @Test("Restored history with a confirmation completes the receipt without resubmitting")
    func restoredConfirmationCompletesWithoutResubmitting() async throws {
        let (coordinator, wallet, sender, store) = makeStack()
        let intent = try makeIntent()
        let original = try await coordinator.approve(makeQuote(intent: intent))

        sender.setStatus(.notFound)
        sender.setCoverage(.unavailable)
        sender.setHeight(defaultLastValidBlockHeight + 1)
        await coordinator.reconcile()
        #expect(try store.records().count == 1)

        sender.setCoverage(.found(.confirmed))
        await coordinator.reconcile()

        #expect(try store.records().isEmpty)
        let closed = await coordinator.closedReceipts()
        #expect(closed == [Receipt(intent: intent, signature: original.signature, state: .confirmed, estimatedFee: defaultFeeLamports, completedAt: closed.first?.completedAt)])
        #expect(wallet.requestCount == 1)
        #expect(sender.sendCount == 1)
    }

    @Test("Verified non-inclusion after expiry permits a new quote and explicit approval")
    func verifiedNonInclusionPermitsNewApproval() async throws {
        let (coordinator, wallet, sender, store) = makeStack()
        let intent = try makeIntent()
        _ = try await coordinator.approve(makeQuote(intent: intent))

        sender.setStatus(.notFound)
        sender.setCoverage(.covered)
        sender.setHeight(defaultLastValidBlockHeight + 1)
        await coordinator.reconcile()

        #expect(try store.records().isEmpty)
        let closed = await coordinator.closedReceipts()
        #expect(closed.map(\.state) == [.expiredVerifiedNonInclusion])

        wallet.rotateSignature()
        let fresh = makeQuote(
            intent: intent,
            blockhash: "Cs8KY3PiWrCMAytMsBRQo8EdGbticVtdvufLnb2UhXh",
            lastValidHeight: defaultLastValidBlockHeight + 100
        )
        let second = try await coordinator.approve(fresh)
        #expect(second.state == .pending)
        #expect(try store.records().count == 1)
        #expect(wallet.requestCount == 2)
        #expect(sender.sendCount == 2)
    }

    @Test("A definitive failure closes the receipt and permits a new approval")
    func definitiveFailurePermitsNewApproval() async throws {
        let (coordinator, wallet, sender, store) = makeStack()
        let intent = try makeIntent()
        _ = try await coordinator.approve(makeQuote(intent: intent))

        sender.setStatus(.failed("InstructionFailed"))
        await coordinator.reconcile()

        #expect(try store.records().isEmpty)
        let closed = await coordinator.closedReceipts()
        #expect(closed.map(\.state) == [.failed("InstructionFailed")])

        wallet.rotateSignature()
        let second = try await coordinator.approve(makeQuote(intent: intent, blockhash: "Cs8KY3PiWrCMAytMsBRQo8EdGbticVtdvufLnb2UhXh"))
        #expect(second.state == .pending)
        #expect(wallet.requestCount == 2)
        #expect(sender.sendCount == 2)
    }

    @Test("A bare null from incomplete history keeps the intent blocked")
    func bareNullFromIncompleteHistoryKeepsIntentBlocked() async throws {
        let (coordinator, wallet, sender, store) = makeStack()
        let intent = try makeIntent()
        _ = try await coordinator.approve(makeQuote(intent: intent))

        sender.setStatus(.notFound)
        sender.setCoverage(.unavailable)
        sender.setHeight(defaultLastValidBlockHeight + 1)
        await coordinator.reconcile()

        // Even a later observation that throws leaves the record in place.
        sender.makeStatusThrow(SendTransportError())
        await coordinator.reconcile()

        #expect(try store.records().count == 1)
        await #expect(throws: ApprovalError.blockedByUnresolvedIntent) {
            try await coordinator.approve(makeQuote(intent: intent, blockhash: "Cs8KY3PiWrCMAytMsBRQo8EdGbticVtdvufLnb2UhXh"))
        }
        #expect(wallet.requestCount == 1)
    }

    @Test("Reconcile processes every journaled record")
    func reconcileProcessesAllRecords() async throws {
        let (coordinator, wallet, sender, store) = makeStack()
        let firstIntent = try makeIntent()
        let secondIntent = try makeIntent(action: .deactivateStake)
        let first = try await coordinator.approve(makeQuote(intent: firstIntent))
        wallet.rotateSignature()
        let second = try await coordinator.approve(makeQuote(intent: secondIntent))
        #expect(try store.records().count == 2)

        sender.setStatus(.confirmed)
        await coordinator.reconcile()

        #expect(try store.records().isEmpty)
        let closed = await coordinator.closedReceipts()
        #expect(closed.map(\.signature) == [first.signature, second.signature])
        #expect(closed.allSatisfy { $0.state == .confirmed })
        #expect(wallet.requestCount == 2)
    }
}

extension TransactionCoordinatorTests {
    @Test("Relaunch finishes an interrupted archive write without contacting the network")
    func interruptedArchiveRecovery() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FilePendingTransactionStore(directory: directory)
        let intent = try makeIntent()
        let signature = Signature(bytes: Data(repeating: 0x31, count: 64))
        let pending = PendingTransactionRecord(
            intent: intent, signature: signature, recentBlockhash: defaultBlockhash,
            lastValidBlockHeight: defaultLastValidBlockHeight, cluster: "devnet", feeLamports: 5_000
        )
        let completed = Receipt(
            intent: intent, signature: signature, state: .confirmed, estimatedFee: 5_000,
            actualFee: 5_100, completedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        try store.save(pending)
        let history = directory.appendingPathComponent("completed-receipts.json")
        try JSONEncoder().encode([completed]).write(to: history, options: .atomic)
        let wallet = CountingWallet()
        let sender = FakeSender()
        sender.makeStatusThrow(SendTransportError())
        let restored = TransactionCoordinator(sender: sender, wallet: wallet, store: store)
        await restored.reconcile()
        await restored.reconcile()
        let receipts = await restored.closedReceipts()
        #expect(receipts == [completed])
        #expect(try store.records().isEmpty)
        #expect(try store.history() == [completed])
        #expect(sender.statusCount == 0)
        #expect(sender.sendCount == 0)
        #expect(wallet.requestCount == 0)
    }

    @Test("The coordinator restores the actual charge and original signature after relaunch")
    func restoredHistory() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sender = FakeSender()
        let wallet = CountingWallet()
        let coordinator = TransactionCoordinator(
            sender: sender, wallet: wallet, store: FilePendingTransactionStore(directory: directory)
        )
        let intent = try makeIntent()
        let pending = try await coordinator.approve(makeQuote(intent: intent))
        sender.setStatus(.confirmed)
        sender.setExecutionFee(5_100)
        await coordinator.reconcile()
        let restored = TransactionCoordinator(
            sender: sender, wallet: wallet, store: FilePendingTransactionStore(directory: directory)
        )
        await restored.reconcile()
        let history = await restored.closedReceipts()
        #expect(history.count == 1)
        #expect(history.first?.signature == pending.signature)
        #expect(history.first?.estimatedFee == defaultFeeLamports)
        #expect(history.first?.actualFee == 5_100)
        #expect(history.first?.completedAt != nil)
        #expect(sender.sendCount == 1)
        #expect(wallet.requestCount == 1)
    }
}

extension TransactionCoordinatorTests {
    @Test("A failed history write keeps polling eligible until the same receipt is saved")
    func retryHistoryWrite() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = FilePendingTransactionStore(directory: directory)
        let sender = FakeSender()
        let wallet = CountingWallet()
        let coordinator = TransactionCoordinator(sender: sender, wallet: wallet, store: store)
        let original = try await coordinator.approve(makeQuote(intent: makeIntent()))
        let history = directory.appendingPathComponent("completed-receipts.json")
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: false)
        sender.setStatus(.confirmed)
        await coordinator.reconcile()
        let pending = try await coordinator.pendingReceipts()
        #expect(pending == [original])
        #expect(await coordinator.closedReceipts().isEmpty)

        try FileManager.default.removeItem(at: history)
        await coordinator.reconcile()
        let completed = await coordinator.closedReceipts()
        #expect(completed.count == 1)
        #expect(completed.first?.signature == original.signature)
        #expect(completed.first?.state == .confirmed)
        #expect(sender.sendCount == 1)
        #expect(wallet.requestCount == 1)
    }
}
