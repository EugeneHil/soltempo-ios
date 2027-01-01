import Foundation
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
    private var reviewRevision = 0
    enum Tab: Hashable { case stake, compose, wallet }
    private(set) var tab: Tab = .stake
    private(set) var pollRevision = 0
    private(set) var isApproving = false
    private var draftSigner: SigningKey?

    func selectTab(_ selection: Tab) {
        guard selection != tab else { return }
        tab = selection
        invalidateReview()
    }

    func retryPolling() {
        pollRevision &+= 1
    }

    func poll() async {
        for attempt in 0..<30 {
            guard !Task.isCancelled else { return }
            if attempt > 0 {
                do { try await Task.sleep(for: .seconds(2)) }
                catch { return }
            }
            await reconcile()
            guard pendingReceipts.contains(where: { $0.state == .pending }) else { return }
        }
    }

    /// The receipt of the latest approval, when one succeeded.
    private(set) var receipt: Receipt?
    /// The quote currently under review, if any.
    private(set) var draftQuote: TransactionQuote?
    /// Receipts closed by reconciliation, in reconciliation order.
    private(set) var closedReceipts: [Receipt] = []
    private(set) var pendingReceipts: [Receipt] = []
    private(set) var observedAt: [Data: Date] = [:]
    private(set) var errorMessage: String?

    init(quoter: TransactionQuoter, coordinator: TransactionCoordinator) {
        self.quoter = quoter
        self.coordinator = coordinator
    }

    /// Reconciles every journaled record. Call at launch and on foregrounding;
    /// the journal owns the outcome across relaunches.
    func reconcile() async {
        await coordinator.reconcile()
        let closed = await coordinator.closedReceipts()
        let newReceipts = closed.dropFirst(closedReceipts.count)
        closedReceipts = closed
        await refreshPendingReceipts()
        for item in newReceipts {
            observedAt[item.signature.bytes] = item.completedAt ?? Date()
        }
        if let current = receipt {
            receipt = (closedReceipts + pendingReceipts).last { $0.signature == current.signature } ?? current
        }
    }

    /// Reviews an intent into a bindable quote. Withdrawals must target the
    /// owner's own wallet and are rejected before any network access; Devnet
    /// quote failures surface as actionable review messages without a draft.
    func review(_ intent: TransactionIntent, signer: SigningKey? = nil) async {
        await review(signer: signer) { intent }
    }

    /// Binds asynchronous intent preparation to the same revision as the quote.
    func review(
        requiresFullWithdrawal: Bool = false,
        signer: SigningKey? = nil,
        _ prepare: @MainActor () async throws -> TransactionIntent
    ) async {
        await reviewPrepared(requiresFullWithdrawal: requiresFullWithdrawal) {
            (try await prepare(), signer)
        }
    }

    func reviewPrepared(
        requiresFullWithdrawal: Bool = false,
        _ prepare: @MainActor () async throws -> (TransactionIntent, SigningKey?)
    ) async {
        invalidateReview()
        let revision = reviewRevision
        do {
            let (intent, signer) = try await prepare()
            guard revision == reviewRevision else { return }
            let owner = try await quoter.activeAddress()
            guard revision == reviewRevision else { return }
            if intent.action == .withdrawStake && intent.destination != owner {
                errorMessage = "Withdrawals may only target your own wallet."
                draftQuote = nil
                return
            }
            let quote = try await quoter.quote(intent, requiresFullWithdrawal: requiresFullWithdrawal)
            guard revision == reviewRevision else { return }
            draftSigner = signer
            draftQuote = quote
        } catch let error as QuoteError {
            guard revision == reviewRevision else { return }
            errorMessage = Self.reviewMessage(for: error)
        } catch let error as StakeIntentError {
            guard revision == reviewRevision else { return }
            errorMessage = error.message
        } catch let error as SOLAmountError {
            guard revision == reviewRevision else { return }
            errorMessage = Self.reviewMessage(for: .amountInvalid(error))
        } catch {
            guard revision == reviewRevision else { return }
            errorMessage = "Review failed: \(error)"
        }
    }

    func invalidateReview() {
        reviewRevision &+= 1
        draftSigner = nil
        receipt = nil
        draftQuote = nil
        errorMessage = nil
    }

    /// Approves the quote under review. Approving a quote that is no longer
    /// the current draft — the operation was edited — is rejected; the review
    /// must be repeated for the edited operation. Create intents pass the
    /// staged transient signer that generated the new stake account address.
    func approve(_ quote: TransactionQuote) async {
        guard !isApproving else { return }
        errorMessage = nil
        guard quote == draftQuote else {
            errorMessage = "The reviewed operation changed. Review it again before approving."
            return
        }
        let revision = reviewRevision
        isApproving = true
        defer { isApproving = false }
        do {
            let submitted = try await coordinator.approve(quote, transientSigner: draftSigner) {
                await self.reviewRevision == revision
            }
            if revision == reviewRevision {
                receipt = submitted
                draftSigner = nil
            }
            await refreshPendingReceipts()
            retryPolling()
        } catch {
            guard revision == reviewRevision else { return }
            if case ApprovalError.expiredBlockhash = error {
                invalidateReview()
                errorMessage = "The quote expired. Review the operation again before signing."
            } else if case ApprovalError.reviewChanged = error {
                invalidateReview()
                errorMessage = "The wallet or review changed. Review the operation again."
            } else if case ApprovalError.blockedByUnresolvedIntent = error {
                receipt = try? await coordinator.receipt(for: quote.intent)
                errorMessage = "This operation is already awaiting its outcome; its original receipt stays open."
            } else if case ApprovalError.journalWriteFailed = error {
                errorMessage = "Could not journal the submission. Nothing was sent; your wallet is unchanged."
            } else if case ApprovalError.missingTransientSigner = error {
                errorMessage = "The staged signer for this creation is missing or no longer matches its account address."
            } else {
                errorMessage = "Approval failed: \(error)"
            }
        }
    }

    private func refreshPendingReceipts() async {
        if let pending = try? await coordinator.pendingReceipts() {
            for item in pending where !pendingReceipts.contains(item) {
                observedAt[item.signature.bytes] = item.completedAt ?? Date()
            }
            pendingReceipts = pending
        }
    }

    /// Actionable copy for every quote-review failure.
    private static func reviewMessage(for error: QuoteError) -> String {
        switch error {
        case .amountInvalid(let cause):
            "The amount is not valid: \(cause)"
        case .clusterMismatch(let observed):
            "The endpoint does not serve Devnet (genesis \(observed)). Approval is disabled."
        case .feeUnavailable:
            "The network could not price this operation. Approval is disabled."
        case .incompleteIntent(let reason):
            "This operation is incomplete: \(reason)"
        case .insufficientFunds(let needed, let available):
            "Insufficient funds: the wallet needs \(needed) lamports including fees and holds \(available)."
        case .simulationFailed(let reason):
            "Simulation rejected the operation: \(reason)"
        case .expiredBlockhash:
            "The blockhash expired before review finished. Review again for a fresh quote."
        case .rpcFailed(let reason):
            "The Devnet endpoint failed: \(reason)"
        }
    }
}
