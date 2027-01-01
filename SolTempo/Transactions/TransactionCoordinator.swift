import Foundation
import WalletCore

/// The observed outcome of a submitted signature.
enum SignatureStatus: Sendable, Equatable {
    /// Seen on a fork without confirmation.
    case processed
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
    /// History contains a status for the original signature.
    case found(SignatureStatus)
    /// History covers the validity window; absence is verifiable.
    case covered
    /// History is pruned or incomplete; absence is not verifiable.
    case unavailable
}

/// Network submission and observation for the coordinator. `send` reports
/// transport failures by throwing; a thrown send is ambiguous by definition,
/// and the journaled record keeps the outcome resolvable.
protocol TransactionSending: Sendable {
    /// Submits the serialized transaction. A thrown error means the outcome is
    /// unknown, not that the transaction was rejected.
    func send(_ transaction: Data) async throws
    /// The cluster's status observation for a signature.
    func status(of signature: Signature) async throws -> SignatureStatus
    func executionFee(for signature: Signature) async throws -> UInt64?
    /// Whether history can attest the absence of the signature.
    func historyCoverage(for signature: Signature) async throws -> HistoryCoverage
    /// The currently observed block height.
    func currentBlockHeight() async throws -> UInt64
}

extension TransactionSending {
    func executionFee(for signature: Signature) async throws -> UInt64? { nil }
}

/// The states a receipt presents.
enum SubmissionState: Sendable, Equatable, Hashable, Codable {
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
struct Receipt: Sendable, Equatable, Codable {
    let intent: TransactionIntent
    let signature: Signature
    let state: SubmissionState

    let estimatedFee: UInt64?
    let actualFee: UInt64?
    let completedAt: Date?

    init(intent: TransactionIntent, signature: Signature, state: SubmissionState,
         estimatedFee: UInt64? = nil, actualFee: UInt64? = nil, completedAt: Date? = nil) {
        self.intent = intent
        self.signature = signature
        self.state = state
        self.estimatedFee = estimatedFee
        self.actualFee = actualFee
        self.completedAt = completedAt
    }

    var explorerURL: URL? {
        URL(string: "\(DesignTokens.devnetExplorerTransactionURL)\(Base58.encode(signature.bytes))?cluster=devnet")
    }
}

/// Approval failures surfaced to the review UI.
enum ApprovalError: Error, Equatable {
    case expiredBlockhash
    case reviewChanged
    /// The journal rejected the atomic write; submission was aborted before
    /// any send.
    case journalWriteFailed
    /// An equivalent intent is already in flight or journaled with an
    /// unresolved outcome; the original receipt stays open instead.
    case blockedByUnresolvedIntent
    /// A create intent arrived without its staged transient signer, or the
    /// staged signer no longer matches the journaled stake account address.
    case missingTransientSigner
    /// The reviewed message and supplied signatures cannot form a transaction.
    case invalidTransactionSignatures
}

/// Owns one intent from approval to reconciliation. The intent is reserved
/// before the first suspension so actor reentrancy cannot double-sign; the
/// locally computed signature and public metadata are journaled atomically
/// before the first send. A transport failure after the journal write is
/// ambiguous: the record keeps the outcome resolvable across launches.
actor TransactionCoordinator {
    private let sender: any TransactionSending
    private let wallet: any WalletSigning
    private let store: any PendingTransactionStore

    /// Intents currently inside `approve`, reserved before the first
    /// suspension so a concurrent approval of the same intent cannot sign.
    private var inFlight: Set<TransactionIntent> = []
    /// The latest state reconciliation observed per intent.
    private var observedStates: [TransactionIntent: SubmissionState] = [:]
    /// Receipts whose outcome was decided and whose records were closed.
    private var closed: [Receipt] = []
    private var isReconciling = false

    init(sender: any TransactionSending, wallet: any WalletSigning, store: any PendingTransactionStore) {
        self.sender = sender
        self.wallet = wallet
        self.store = store
        let pending = (try? store.records()) ?? []
        closed = ((try? store.history()) ?? []).filter { item in
            !pending.contains { $0.signature == item.signature }
        }
    }

    /// Approves the reviewed quote: sign locally, journal atomically, then
    /// send. A journaled record for the same intent blocks approval until
    /// reconciliation decides its outcome; the original receipt stays open.
    /// Create intents also carry the staged transient signer that generated
    /// the new stake account address.
    func approve(
        _ quote: TransactionQuote,
        transientSigner: SigningKey? = nil,
        isCurrent: @Sendable () async -> Bool = { true }
    ) async throws -> Receipt {
        let intent = quote.intent
        let key = intent.submissionKey
        if inFlight.contains(key) {
            throw ApprovalError.blockedByUnresolvedIntent
        }
        if try store.record(for: intent) != nil {
            throw ApprovalError.blockedByUnresolvedIntent
        }
        inFlight.insert(key)
        defer { inFlight.remove(key) }

        let height = try await sender.currentBlockHeight()
        guard !quote.isExpired(atHeight: height) else {
            throw ApprovalError.expiredBlockhash
        }

        guard try await wallet.activeAddress() == intent.source, await isCurrent() else {
            throw ApprovalError.reviewChanged
        }

        // Create intents bind the journaled stake account address to the
        // staged transient signer: the address must be the staged key's, and
        // the staged key must sign the exact journaled message, before the
        // journal accepts the record.
        let transientSignature: Signature?
        if intent.action == .createStake {
            guard let transientSigner, transientSigner.address == intent.destination else {
                throw ApprovalError.missingTransientSigner
            }
            transientSignature = try transientSigner.signature(for: quote.messageData)
        } else {
            transientSignature = nil
        }

        let signature = try await wallet.sign(
            ApprovedMessage(data: quote.messageData, purpose: intent.action.rawValue)
        )
        guard await isCurrent() else { throw ApprovalError.reviewChanged }
        let signatures = [signature] + (transientSignature.map { [$0] } ?? [])
        guard quote.messageData.first == UInt8(signatures.count),
              signatures.allSatisfy({ $0.bytes.count == 64 }) else {
            throw ApprovalError.invalidTransactionSignatures
        }
        var transaction = Data([UInt8(signatures.count)])
        for signature in signatures {
            transaction.append(signature.bytes)
        }
        transaction.append(quote.messageData)
        let record = PendingTransactionRecord(
            intent: intent,
            signature: signature,
            recentBlockhash: quote.recentBlockhash,
            lastValidBlockHeight: quote.lastValidBlockHeight,
            cluster: "devnet",
            feeLamports: quote.feeLamports
        )
        do {
            try store.save(record)
        } catch {
            throw ApprovalError.journalWriteFailed
        }
        observedStates[intent] = .pending
        // The journal owns the outcome from here. A thrown send is ambiguous,
        // not a rejection, so the record survives and stays reconcilable.
        do {
            try await sender.send(transaction)
        } catch {
            // Ambiguous transport outcome; leave the record pending.
        }
        if let completed = closed.last(where: { $0.signature == signature && $0.intent == intent }) {
            return completed
        }
        return Receipt(intent: intent, signature: signature, state: observedStates[intent] ?? .pending,
                       estimatedFee: record.feeLamports)
    }

    /// The receipt for an equivalent intent: the journaled original with its
    /// latest observed state when one exists, otherwise nil.
    func receipt(for intent: TransactionIntent) throws -> Receipt? {
        guard let record = try store.record(for: intent) else {
            return nil
        }
        return Receipt(
            intent: record.intent,
            signature: record.signature,
            state: observedStates[record.intent] ?? .pending,
            estimatedFee: record.feeLamports
        )
    }

    /// Reconciles every journaled record against the cluster: confirmation
    /// completes receipts, definitive failures and verified non-inclusion
    /// close them, and undecided records stay journaled and blocked.
    func reconcile() async {
        guard !isReconciling, let records = try? store.records(), !records.isEmpty else { return }
        isReconciling = true
        defer { isReconciling = false }
        let archived = (try? store.history()) ?? []
        for record in records {
            do {
                // A crash between the two atomic writes can leave both copies on disk.
                if let original = archived.first(where: {
                    $0.signature == record.signature && $0.intent == record.intent
                        && $0.state != .pending && $0.state != .unresolvedHistory
                }) {
                    try store.remove(record)
                    observedStates[record.intent] = original.state
                    closed.removeAll { $0.signature == original.signature }
                    closed.append(original)
                    continue
                }
                let state = try await resolve(record)
                switch state {
                case .pending, .unresolvedHistory:
                    observedStates[record.intent] = state
                    continue
                case .confirmed, .failed, .expiredVerifiedNonInclusion:
                    let actualFee: UInt64?
                    if state == .expiredVerifiedNonInclusion {
                        actualFee = nil
                    } else {
                        actualFee = try? await sender.executionFee(for: record.signature)
                    }
                    let receipt = Receipt(
                        intent: record.intent, signature: record.signature, state: state,
                        estimatedFee: record.feeLamports, actualFee: actualFee, completedAt: Date()
                    )
                    // Keep the journal eligible for polling until completion is durable.
                    observedStates[record.intent] = .pending
                    try store.complete(record, receipt: receipt)
                    observedStates[record.intent] = state
                    closed.removeAll { $0.signature == receipt.signature }
                    closed.append(receipt)
                }
            } catch {
                // Observation failed; the record stays journaled and pending.
            }
        }
    }

    /// Receipts closed by reconciliation, in reconciliation order.
    func closedReceipts() -> [Receipt] {
        closed
    }

    func pendingReceipts() throws -> [Receipt] {
        try store.records().map { record in
            Receipt(intent: record.intent, signature: record.signature,
                    state: observedStates[record.intent] ?? .pending, estimatedFee: record.feeLamports)
        }
    }

    /// Observes one record: its signature status when visible, the validity
    /// window when it is not, and verified history once the window closed.
    private func resolve(_ record: PendingTransactionRecord) async throws -> SubmissionState {
        switch try await sender.status(of: record.signature) {
        case .confirmed:
            return .confirmed
        case .failed(let message):
            return .failed(message)
        case .processed:
            return .pending
        case .notFound:
            let height = try await sender.currentBlockHeight()
            guard height > record.lastValidBlockHeight else {
                return .pending
            }
            switch try await sender.historyCoverage(for: record.signature) {
            case .covered:
                return .expiredVerifiedNonInclusion
            case .found(.confirmed):
                return .confirmed
            case .found(.failed(let message)):
                return .failed(message)
            case .found(.processed):
                return .pending
            case .found(.notFound), .unavailable:
                return .unresolvedHistory
            }
        }
    }
}
