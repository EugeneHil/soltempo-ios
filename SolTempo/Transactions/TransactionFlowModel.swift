import SwiftUI
import WalletCore

/// Drives the approval screen over the injected quoter and coordinator:
/// approves reviewed quotes, surfaces receipts and errors, and reconciles the
/// journal at launch and when the app returns to the foreground. Red skeleton:
/// the behavior lands with the green commit.
@MainActor
@Observable
final class TransactionFlowModel {
    private let quoter: TransactionQuoter
    private let coordinator: TransactionCoordinator

    /// The receipt of the latest approval, when one succeeded.
    private(set) var receipt: Receipt?
    /// Receipts closed by reconciliation, latest reconciliation first.
    private(set) var closedReceipts: [Receipt] = []
    private(set) var errorMessage: String?

    init(quoter: TransactionQuoter, coordinator: TransactionCoordinator) {
        self.quoter = quoter
        self.coordinator = coordinator
    }

    /// Reconciles every journaled record. Call at launch and on foregrounding.
    func reconcile() async {}

    /// Approves the reviewed quote on the coordinator.
    func approve(_ quote: TransactionQuote) async {}
}
