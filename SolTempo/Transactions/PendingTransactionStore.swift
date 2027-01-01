import Foundation
import WalletCore

/// A durably journaled submission awaiting its outcome. Records hold only
/// public metadata: the approved intent, the locally computed signature, the
/// validity bound the outcome is judged against and the reviewed fee.
struct PendingTransactionRecord: Sendable, Equatable, Codable {
    /// The approved operation the record belongs to.
    let intent: TransactionIntent
    /// The signature computed on the device before the first send.
    let signature: Signature
    /// The blockhash bound into the reviewed message.
    let recentBlockhash: String
    /// The last block height that accepts the bound blockhash.
    let lastValidBlockHeight: UInt64
    /// The cluster the record was submitted to.
    let cluster: String
    /// The exact fee the review priced; nil when the quote did not price
    /// one. Journaled so receipts can explain fee provenance.
    let feeLamports: UInt64?

    init(
        intent: TransactionIntent,
        signature: Signature,
        recentBlockhash: String,
        lastValidBlockHeight: UInt64,
        cluster: String,
        feeLamports: UInt64? = nil
    ) {
        self.intent = intent
        self.signature = signature
        self.recentBlockhash = recentBlockhash
        self.lastValidBlockHeight = lastValidBlockHeight
        self.cluster = cluster
        self.feeLamports = feeLamports
    }
}

/// Durable journal for pending submissions. Saves are atomic: a failed write
/// throws and leaves prior state intact, and approval aborts before any send.
protocol PendingTransactionStore: Sendable {
    /// Atomically persists the record or throws.
    func save(_ record: PendingTransactionRecord) throws
    /// Every journaled record.
    func records() throws -> [PendingTransactionRecord]
    /// Removes a record whose outcome was decided.
    func remove(_ record: PendingTransactionRecord) throws
    func complete(_ record: PendingTransactionRecord, receipt: Receipt) throws
    func history() throws -> [Receipt]
}

extension PendingTransactionStore {
    /// Match the operation across journal versions and retain the original review details.
    func record(for intent: TransactionIntent) throws -> PendingTransactionRecord? {
        let key = intent.submissionKey
        return try records().first { $0.intent.submissionKey == key }
    }

    func complete(_ record: PendingTransactionRecord, receipt: Receipt) throws {
        try remove(record)
    }

    func history() throws -> [Receipt] { [] }
}
