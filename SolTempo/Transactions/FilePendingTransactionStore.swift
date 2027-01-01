import Foundation
import WalletCore

/// Durable JSON journal for pending submissions, stored in Application Support
/// with atomic (write-temp-then-rename) saves. Records survive relaunches, so
/// a journaled outcome stays resolvable across cold starts. A missing or
/// journal reads as empty. A corrupted journal blocks submission until the
/// original records can be recovered.
struct FilePendingTransactionStore: PendingTransactionStore {
    /// The journal file location. Exposed for tests to corrupt or inspect.
    let journalURL: URL

    /// Builds a store over `directory`, defaulting to the app's Application
    /// Support container.
    init(directory: URL? = nil) {
        let base: URL
        if let directory {
            base = directory
        } else if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            base = support.appendingPathComponent("SolTempo", isDirectory: true)
        } else {
            base = FileManager.default.temporaryDirectory
        }
        journalURL = base.appendingPathComponent("pending-transactions.json", isDirectory: false)
    }

    func save(_ record: PendingTransactionRecord) throws {
        var records = try readRecords()
        records.removeAll { $0.intent == record.intent }
        records.append(record)
        try write(records)
    }

    func records() throws -> [PendingTransactionRecord] {
        try readRecords()
    }

    func remove(_ record: PendingTransactionRecord) throws {
        var records = try readRecords()
        records.removeAll { $0 == record }
        try write(records)
    }

    func record(for intent: TransactionIntent) throws -> PendingTransactionRecord? {
        try readRecords().first { $0.intent == intent }
    }

    // MARK: Persistence

    private func readRecords() throws -> [PendingTransactionRecord] {
        guard FileManager.default.fileExists(atPath: journalURL.path) else { return [] }
        let data = try Data(contentsOf: journalURL)
        return try JSONDecoder().decode([PendingTransactionRecord].self, from: data)
    }

    /// Atomically replaces the journal: data is written to a temporary file
    /// and renamed, so a crash mid-write never leaves a torn journal.
    private func write(_ records: [PendingTransactionRecord]) throws {
        try FileManager.default.createDirectory(at: journalURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(records)
        try data.write(to: journalURL, options: .atomic)
    }
}

extension FilePendingTransactionStore {
    private var historyURL: URL {
        journalURL.deletingLastPathComponent().appendingPathComponent("completed-receipts.json")
    }

    // Persist first so an interruption leaves the original submission blocked.
    func complete(_ record: PendingTransactionRecord, receipt: Receipt) throws {
        var completed = try history()
        if !completed.contains(where: { $0.signature == receipt.signature }) {
            completed.append(receipt)
            try JSONEncoder().encode(completed).write(to: historyURL, options: .atomic)
        }
        try remove(record)
    }

    func history() throws -> [Receipt] {
        guard FileManager.default.fileExists(atPath: historyURL.path) else { return [] }
        return try JSONDecoder().decode([Receipt].self, from: Data(contentsOf: historyURL))
    }
}

extension Array where Element == Receipt {
    func forWallet(_ wallet: WalletAddress) -> [Receipt] {
        filter { $0.intent.source == wallet }
    }
}
