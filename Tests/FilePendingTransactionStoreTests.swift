import Foundation
import Testing
import WalletCore
@testable import SolTempo

private let sourceAddress = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
private let destinationAddress = "Gr8Zs6CuR8trZ5eD8innhZKBU4p5DToXicfu2tPRsJXZ"

/// Deterministic record factory for journal tests.
private func makeRecord(
    action: TransactionIntent.Action = .delegateStake,
    amountSOL: String = "2",
    signatureBytes: [UInt8] = [0x01, 0x02]
) throws -> PendingTransactionRecord {
    let intent = try TransactionIntent(
        action: action,
        amountSOL: amountSOL,
        source: WalletAddress(sourceAddress),
        destination: WalletAddress(destinationAddress)
    )
    return PendingTransactionRecord(
        intent: intent,
        signature: Signature(bytes: Data(signatureBytes)),
        recentBlockhash: "TestBlockhash11111111111111111111111111111",
        lastValidBlockHeight: 1_000,
        cluster: "devnet"
    )
}

/// Unique temporary directory per test so journals never overlap.
private func makeStore() throws -> (store: FilePendingTransactionStore, directory: URL) {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("soltempo-journal-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return (FilePendingTransactionStore(directory: directory), directory)
}

@Suite("Durable pending transaction journal")
struct FilePendingTransactionStoreTests {
    @Test("Saved records survive a fresh store instance over the same directory")
    func savedRecordsSurviveAFreshInstance() throws {
        let (store, directory) = try makeStore()
        let first = try makeRecord(action: .delegateStake)
        let second = try makeRecord(action: .withdrawStake, amountSOL: "1", signatureBytes: [0x03])
        try store.save(first)
        try store.save(second)

        let reopened = FilePendingTransactionStore(directory: directory)
        #expect(try reopened.records() == [first, second])
    }

    @Test("Removing a record deletes only the target record")
    func removingDeletesOnlyTheTargetRecord() throws {
        let (store, _) = try makeStore()
        let first = try makeRecord(action: .delegateStake)
        let second = try makeRecord(action: .withdrawStake, amountSOL: "1", signatureBytes: [0x03])
        try store.save(first)
        try store.save(second)

        try store.remove(first)

        #expect(try store.records() == [second])
    }

    @Test("record(for:) finds a journaled record by its intent")
    func recordForFindsByIntent() throws {
        let (store, _) = try makeStore()
        let record = try makeRecord(action: .delegateStake)
        try store.save(record)
        let otherIntent = try TransactionIntent(
            action: .deactivateStake,
            amountSOL: "3",
            source: WalletAddress(sourceAddress),
            destination: WalletAddress(destinationAddress)
        )

        #expect(try store.record(for: record.intent) == record)
        #expect(try store.record(for: otherIntent) == nil)
    }

    @Test("A missing journal reads as an empty journal")
    func missingJournalReadsAsEmpty() throws {
        let (store, _) = try makeStore()

        #expect(try store.records().isEmpty)
        #expect(try store.record(for: (try makeRecord()).intent) == nil)
    }

    @Test("A corrupted journal blocks new records and preserves the original bytes")
    func corruptedJournalBlocksNewRecords() throws {
        let (store, directory) = try makeStore()
        let corruptData = Data("not json at all".utf8)
        try corruptData.write(to: store.journalURL)

        let reopened = FilePendingTransactionStore(directory: directory)
        #expect(throws: DecodingError.self) { try reopened.records() }
        let candidate = try makeRecord()
        #expect(throws: DecodingError.self) { try reopened.save(candidate) }
        #expect(try Data(contentsOf: store.journalURL) == corruptData)
    }

    @Test("Saving preserves records written by another instance")
    func savingMergesWithTheCurrentJournal() throws {
        let (store, directory) = try makeStore()
        let first = try makeRecord(action: .delegateStake)
        try store.save(first)

        let second = try makeRecord(action: .deactivateStake, amountSOL: "3", signatureBytes: [0x09])
        let anotherInstance = FilePendingTransactionStore(directory: directory)
        try anotherInstance.save(second)

        #expect(try store.records() == [first, second])
    }
}

extension FilePendingTransactionStoreTests {
    @Test("Completed receipts survive relaunch and follow the selected wallet")
    func completedHistory() throws {
        let (store, directory) = try makeStore()
        let record = try makeRecord()
        try store.save(record)
        let receipt = Receipt(intent: record.intent, signature: record.signature, state: .confirmed,
                              estimatedFee: 5_000, actualFee: 5_100)
        try store.complete(record, receipt: receipt)
        let reopened = FilePendingTransactionStore(directory: directory)
        #expect(try reopened.records().isEmpty)
        let history = try reopened.history()
        #expect(history.forWallet(record.intent.source) == [receipt])
        #expect(history.forWallet(record.intent.destination).isEmpty)
        #expect(history.forWallet(record.intent.source).first?.actualFee == 5_100)

        let second = try makeRecord(action: .deactivateStake, signatureBytes: [0x03])
        try reopened.save(second)
        let next = Receipt(intent: second.intent, signature: second.signature, state: .failed("Rejected"))
        try reopened.complete(second, receipt: next)
        #expect(try store.history() == [receipt, next])
    }
}

extension FilePendingTransactionStoreTests {
    @Test("A previous journal and interrupted completion preserve the original signature")
    func interruptedCompletion() throws {
        let (store, directory) = try makeStore()
        let record = try makeRecord()
        try JSONEncoder().encode([record]).write(to: store.journalURL)
        let receipt = Receipt(intent: record.intent, signature: record.signature, state: .confirmed)
        let history = directory.appendingPathComponent("completed-receipts.json")
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: false)
        #expect(throws: (any Error).self) { try store.complete(record, receipt: receipt) }
        #expect(try store.records() == [record])
        try FileManager.default.removeItem(at: history)
        try store.complete(record, receipt: receipt)
        try store.complete(record, receipt: receipt)
        #expect(try store.history() == [receipt])
    }
}
