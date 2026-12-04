import Foundation
import WalletCore

/// The observed outcome of a submitted signature.
enum SignatureStatus: Sendable, Equatable {
    /// The transaction landed and is confirmed.
    case confirmed
    /// The transaction executed and failed.
    case failed(String)
    /// No status is visible for the signature.
    case notFound
}

/// Whether the cluster's history can attest the absence of a signature once
/// its blockhash expired.
enum HistoryCoverage: Sendable, Equatable {
    /// History covers the validity window; absence is verifiable.
    case covered
    /// History is pruned or incomplete; absence is not verifiable.
    case unavailable
}

/// Network submission and observation for the coordinator. `send` reports
/// transport failures by throwing; a thrown send is ambiguous by definition,
/// and the journaled record keeps the outcome resolvable.
protocol TransactionSending: Sendable {
    /// Submits the signed message. A thrown error means the outcome is
    /// unknown, not that the transaction was rejected.
    func send(_ message: Data) async throws
    /// The cluster's status observation for a signature.
    func status(of signature: Signature) async throws -> SignatureStatus
    /// Whether history can attest the absence of the signature.
    func historyCoverage(for signature: Signature) async throws -> HistoryCoverage
    /// The currently observed block height.
    func currentBlockHeight() async throws -> UInt64
}

/// The states a receipt presents.
enum SubmissionState: Sendable, Equatable, Hashable {
    /// Submitted; the outcome is not decided yet.
    case pending
    /// Confirmed on the cluster.
    case confirmed
    /// Executed and failed.
    case failed(String)
    /// The blockhash expired and verified history shows the transaction never
    /// landed; a new quote and explicit approval are permitted.
    case expiredVerifiedNonInclusion
    /// History could not decide the outcome after expiry; the intent stays
    /// blocked across launches.
    case unresolvedHistory
}

/// The public receipt of a submitted intent.
struct Receipt: Sendable, Equatable {
    let intent: TransactionIntent
    let signature: Signature
    let state: SubmissionState
}

/// Approval failures surfaced to the review UI.
enum ApprovalError: Error, Equatable {
    /// The journal rejected the atomic write; submission was aborted before
    /// any send.
    case journalWriteFailed
    /// An equivalent intent is already in flight or journaled with an
    /// unresolved outcome; the original receipt stays open instead.
    case blockedByUnresolvedIntent
}

/// Owns one intent from approval to reconciliation. The intent is reserved
/// before the first suspension so actor reentrancy cannot double-sign; the
/// locally computed signature and public metadata are journaled atomically
/// before the first send. Red skeleton: the behavior lands with the green
/// commit, and `TransactionCoordinatorTests` observes the expected failures.
actor TransactionCoordinator {
    private let sender: any TransactionSending
    private let wallet: any WalletSigning
    private let store: any PendingTransactionStore

    init(sender: any TransactionSending, wallet: any WalletSigning, store: any PendingTransactionStore) {
        self.sender = sender
        self.wallet = wallet
        self.store = store
    }

    /// Approves the reviewed quote: sign locally, journal atomically, then
    /// send. A transport failure after the journal write leaves the record
    /// pending and resolvable.
    func approve(_ quote: TransactionQuote) async throws -> Receipt {
        throw ApprovalError.journalWriteFailed
    }

    /// The receipt for an equivalent intent: the journaled original when one
    /// exists, otherwise nil.
    func receipt(for intent: TransactionIntent) throws -> Receipt? {
        nil
    }

    /// Reconciles every journaled record against the cluster: confirmation
    /// completes receipts, definitive failures and verified non-inclusion close
    /// them, and undecided records stay pending.
    func reconcile() async {}

    /// Receipts closed by reconciliation, in reconciliation order.
    func closedReceipts() -> [Receipt] {
        []
    }
}
