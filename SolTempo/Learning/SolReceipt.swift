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
struct SolReceipt: Sendable, Equatable {
    enum Status: Sendable, Equatable {
        /// The operation has not visibly landed yet.
        case pending
        /// The observation shows the operation landed.
        case confirmed
        case failed
        case interrupted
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

    init(record: PendingTransactionRecord, observation: StakeSnapshot?, source: ReceiptSource = .live, outcome: Status? = nil) {
        let intent = record.intent
        self.intent = intent
        self.amountLamports = intent.amountLamports
        self.feeLamports = record.feeLamports
        self.wallet = intent.source
        self.destination = intent.destination
        self.signature = record.signature
        self.source = source
        self.stakeAccount = intent.stakeAccountAddress
        self.epoch = observation?.epoch

        // The follow-up observation decides whether the operation landed and
        // what the chain permits next.
        let position = observation?.positions.first { $0.address == intent.stakeAccountAddress }
        if let outcome {
            status = outcome
            nextAction = .none
        } else {
            switch intent.action {
            case .createStake, .delegateStake:
                if position != nil {
                    status = .confirmed
                    nextAction = .none
                } else {
                    status = .pending
                    nextAction = .none
                }
            case .deactivateStake:
                if let position, let deactivation = position.delegation?.deactivationEpoch {
                    if position.activation == .deactivating {
                        status = .confirmed
                        nextAction = .waitUntilEpoch(deactivation + 1)
                    } else if position.activation == .inactive {
                        status = .confirmed
                        nextAction = .withdrawAvailable
                    } else {
                        status = .pending
                        nextAction = .none
                    }
                } else {
                    status = .pending
                    nextAction = .none
                }
            case .withdrawStake:
                if position == nil {
                    status = .confirmed
                    nextAction = .none
                } else {
                    status = .pending
                    nextAction = .none
                }
            }

        }

        // Explorer links exist only for live signatures; a replay receipt's
        // signature is fixture data, never a chain lookup.
        if source == .live {
            explorerURL = URL(
                string: "\(DesignTokens.devnetExplorerTransactionURL)\(Base58.encode(record.signature.bytes))?cluster=devnet"
            )
        } else {
            explorerURL = nil
        }
    }
}
