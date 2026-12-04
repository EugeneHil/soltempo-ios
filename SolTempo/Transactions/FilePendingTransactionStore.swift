import Foundation

/// Marks unimplemented skeleton behavior; replaced by the green commit.
private struct SkeletonUnimplemented: Error {}

/// Durable JSON journal for pending submissions, stored in Application Support
/// with atomic (write-temp-then-rename) saves. Records survive relaunches, so
/// a journaled outcome stays resolvable across cold starts. Red skeleton: the
/// persistence lands with the green commit.
struct FilePendingTransactionStore: PendingTransactionStore {
    /// The journal file location. Exposed for tests to corrupt or inspect.
    let journalURL: URL

    /// Builds a store over `directory`, defaulting to the app's Application
    /// Support container.
    init(directory: URL? = nil) {
        let base = directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?.appendingPathComponent("SolTempo", isDirectory: true)
            ?? FileManager.default.temporaryDirectory
        journalURL = base.appendingPathComponent("pending-transactions.json", isDirectory: false)
    }

    func save(_ record: PendingTransactionRecord) throws {
        throw SkeletonUnimplemented()
    }

    func records() throws -> [PendingTransactionRecord] {
        throw SkeletonUnimplemented()
    }

    func remove(_ record: PendingTransactionRecord) throws {
        throw SkeletonUnimplemented()
    }

    func record(for intent: TransactionIntent) throws -> PendingTransactionRecord? {
        throw SkeletonUnimplemented()
    }
}
