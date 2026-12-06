import Foundation
import WalletCore

/// Where a receipt's data came from. The label drives the shared tokens.
enum ReceiptSource: Sendable, Equatable {
    /// A journaled live submission on Devnet.
    case live
    /// A recorded scenario played back offline.
    case replay
}

/// The learner-facing receipt of one stake operation: what happened, what it
/// cost, which addresses moved, and what the chain permits next. Built from
/// the journaled record and the stake observation that followed it.
/// Skeleton slice: derivation is inert until the replay slice lands.
struct SolReceipt: Sendable, Equatable {
    enum Status: Sendable, Equatable {
        /// The operation has not visibly landed yet.
        case pending
        /// The observation shows the operation landed.
        case confirmed
    }

    /// What the chain permits next, explained for the learner.
    enum NextAction: Sendable, Equatable {
        case none
        /// Deactivation is cooling down until this epoch passes.
        case waitUntilEpoch(UInt64)
        /// The whole balance may move now.
        case withdrawAvailable
    }

    let intent: TransactionIntent
    let status: Status
    let amountLamports: UInt64
    /// The exact fee journaled from the review quote; nil when the quote did
    /// not price one.
    let feeLamports: UInt64?
    /// The stake account the operation addressed, when one exists.
    let stakeAccount: WalletAddress?
    /// The wallet that signed and paid.
    let wallet: WalletAddress
    /// The reviewed destination.
    let destination: WalletAddress
    /// The epoch of the follow-up observation, when one exists.
    let epoch: UInt64?
    let signature: Signature
    let nextAction: NextAction
    /// The Devnet explorer link; nil for replay receipts, which carry no live
    /// signature.
    let explorerURL: URL?
    let source: ReceiptSource

    init(record: PendingTransactionRecord, observation: StakeSnapshot?, source: ReceiptSource = .live) {
        self.intent = record.intent
        self.status = .pending
        self.amountLamports = record.intent.amountLamports
        self.feeLamports = record.feeLamports
        self.stakeAccount = nil
        self.wallet = record.intent.source
        self.destination = record.intent.destination
        self.epoch = nil
        self.signature = record.signature
        self.nextAction = .none
        self.explorerURL = nil
        self.source = source
    }
}
