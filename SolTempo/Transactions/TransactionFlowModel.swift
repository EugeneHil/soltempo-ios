import Observation
import WalletCore

/// Drives the approval screen over the injected quoter and coordinator:
/// approves reviewed quotes, surfaces receipts and errors, and reconciles the
/// journal at launch and when the app returns to the foreground.
@MainActor
@Observable
final class TransactionFlowModel {
    private let quoter: TransactionQuoter
    private let coordinator: TransactionCoordinator

    /// The receipt of the latest approval, when one succeeded.
    private(set) var receipt: Receipt?
    /// The quote currently under review, if any.
    private(set) var draftQuote: TransactionQuote?
    /// Receipts closed by reconciliation, in reconciliation order.
    private(set) var closedReceipts: [Receipt] = []
    private(set) var errorMessage: String?

    init(quoter: TransactionQuoter, coordinator: TransactionCoordinator) {
        self.quoter = quoter
        self.coordinator = coordinator
    }

    /// Reconciles every journaled record. Call at launch and on foregrounding;
    /// the journal owns the outcome across relaunches.
    func reconcile() async {
        await coordinator.reconcile()
        closedReceipts = await coordinator.closedReceipts()
    }

    /// Reviews an intent into a bindable quote. Red skeleton: the review
    /// behavior lands with the green commit.
    func review(_ intent: TransactionIntent) async {}

    /// Approves the reviewed quote. Blocked intents surface an actionable
    /// error while the original receipt stays open; a failed journal write
    /// means nothing was sent.
    func approve(_ quote: TransactionQuote) async {
        errorMessage = nil
        do {
            receipt = try await coordinator.approve(quote)
        } catch {
            if case ApprovalError.blockedByUnresolvedIntent = error {
                errorMessage = "This operation is already awaiting its outcome; its original receipt stays open."
            } else if case ApprovalError.journalWriteFailed = error {
                errorMessage = "Could not journal the submission. Nothing was sent; your wallet is unchanged."
            } else {
                errorMessage = "Approval failed: \(error)"
            }
        }
    }
}
