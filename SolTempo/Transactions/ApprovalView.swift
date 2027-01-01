import CryptoKit
import SwiftUI
import WalletCore

/// Presents a reviewed quote for approval and the submission states that
/// follow. The cluster label is always visible; the receipt replaces the
/// approval action once the intent is submitted.
struct ApprovalView: View {
    let quote: TransactionQuote
    let receipt: Receipt?
    let errorMessage: String?
    let observedAt: Date?
    let onApprove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.spacing) {
            Text("Review transaction")
                .font(DesignTokens.sectionTitleFont)
            Text("Solana Devnet · test SOL only · signing happens on this device after approval")
                .font(DesignTokens.captionFont)

            row("Operation", quote.intent.action.rawValue)
            let amountIsObserved = quote.intent.action == .delegateStake || quote.intent.action == .deactivateStake
            row(amountIsObserved ? "Observed stake amount" : "Amount", "\(decimalSOL(quote.intent.amountLamports)) SOL")
            if let reserve = quote.intent.rentReserveLamports {
                row("Rent-exempt reserve", "\(decimalSOL(reserve)) SOL")
                if quote.intent.action == .createStake, quote.intent.amountLamports >= reserve {
                    let principal = quote.intent.amountLamports - reserve
                    row("Balance above reserve", "\(decimalSOL(principal)) SOL")
                }
            }
            row("Estimated fee", "\(decimalSOL(quote.feeLamports)) SOL")
            row("Available balance", "\(decimalSOL(quote.balanceLamports)) SOL")
            row("Wallet", quote.intent.source.value)
            if let stake = quote.intent.stakeAccount {
                row("Stake account", stake.value)
            }
            row("Simulation", "Passed on Devnet")
            row(
                quote.intent.action == .withdrawStake ? "Withdrawal destination" : "Destination",
                quote.intent.destination.value
            )
            if let validator = quote.validator {
                row("Validator", validator.name ?? "Name unavailable")
                row("Validator identity", validator.identity.value)
                row("Commission", "\(validator.commission)% · last vote at slot \(validator.lastVoteSlot)")
            }
            if let vote = quote.intent.voteAccount {
                row("Vote account", vote.value)
            }
            row("Message", Self.shortHash(quote.messageData))
            row("Valid until block", String(quote.lastValidBlockHeight))

            if let receipt {
                SubmissionReceiptView(receipt: receipt, observedAt: observedAt)
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(DesignTokens.captionFont)
                    .foregroundStyle(DesignTokens.errorColor)
            }
            if receipt == nil {
                Button("Approve and sign") { onApprove() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(DesignTokens.padding)
    }

    private func row(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(DesignTokens.captionFont)
            Text(value)
                .font(DesignTokens.monospacedValueFont)
                .textSelection(.enabled)
        }
    }

    /// A short stable hex identity for the bound message bytes.
    private static func shortHash(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined() + "…"
    }
}

struct SubmissionReceiptView: View {
    let receipt: Receipt
    let observedAt: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.spacing) {
            Text(receipt.intent.action.rawValue)
                .font(DesignTokens.captionFont)
            Text(DesignTokens.liveSourceLabel)
            Text("Amount: \(decimalSOL(receipt.intent.amountLamports)) SOL")
            if let estimated = receipt.estimatedFee {
                Text("Estimated fee: \(estimated) lamports")
            }
            if let actual = receipt.actualFee {
                Text("Actual fee: \(actual) lamports")
            } else if receipt.state == .confirmed || receipt.completedAt != nil {
                Text(receipt.state == .expiredVerifiedNonInclusion ? "Transaction expired without execution" : "Actual fee unavailable")
            }
            Text("Stake account: " + (receipt.intent.stakeAccount ?? receipt.intent.destination).value)
            Text("Wallet: " + receipt.intent.source.value)
            if let vote = receipt.intent.voteAccount {
                Text("Vote account: " + vote.value)
            }
            Text(Base58.encode(receipt.signature.bytes))
                .font(DesignTokens.monospacedValueFont)
                .textSelection(.enabled)
            status.font(DesignTokens.captionFont)
            if let observedAt = receipt.completedAt ?? observedAt {
                Text("Receipt updated: " + observedAt.formatted(date: .abbreviated, time: .standard))
                    .font(DesignTokens.captionFont)
            }
            if let url = receipt.explorerURL {
                Link("Open in Explorer", destination: url)
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch receipt.state {
        case .pending:
            Text("Pending — the cluster has not reported the outcome yet.").foregroundStyle(.secondary)
        case .confirmed:
            Text("Confirmed.").foregroundStyle(DesignTokens.successColor)
            if receipt.intent.action == .deactivateStake {
                Text("Cooldown can take several epochs. Refresh positions to check withdrawal availability.")
            } else {
                Text("Refresh positions to see the latest balances and available actions.")
            }
        case .failed(let message):
            Text("Failed: \(message)").foregroundStyle(DesignTokens.errorColor)
        case .expiredVerifiedNonInclusion:
            Text("Expired without landing — review a fresh quote to continue.").foregroundStyle(DesignTokens.errorColor)
        case .unresolvedHistory:
            Text("Outcome unresolved — history could not verify this transaction. Approval stays blocked.")
                .foregroundStyle(DesignTokens.errorColor)
        }
    }
}
