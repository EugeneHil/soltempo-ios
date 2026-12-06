import SwiftUI
import WalletCore

/// Presents a reviewed quote for approval and the submission states that
/// follow. The cluster label is always visible; the receipt replaces the
/// approval action once the intent is submitted.
struct ApprovalView: View {
    let quote: TransactionQuote
    let receipt: Receipt?
    let errorMessage: String?
    let onApprove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.spacing) {
            Text("Review transaction")
                .font(DesignTokens.sectionTitleFont)
            Text("Solana Devnet · test SOL only · signing happens on this device after approval")
                .font(DesignTokens.captionFont)

            row("Operation", quote.intent.action.rawValue)
            row("Amount", "\(Self.decimalSOL(fromLamports: quote.intent.amountLamports)) SOL")
            row("Message fee", "\(Self.decimalSOL(fromLamports: quote.feeLamports)) SOL")
            row("Available balance", "\(Self.decimalSOL(fromLamports: quote.balanceLamports)) SOL")
            row("Wallet", quote.intent.source.value)
            row(
                quote.intent.action == .withdrawStake ? "Withdrawal destination" : "Destination",
                quote.intent.destination.value
            )
            if let vote = quote.intent.voteAccount {
                row("Vote account", vote.value)
            }
            row("Message", Self.shortHash(quote.messageData))
            row("Valid until block", String(quote.lastValidBlockHeight))

            if let receipt {
                stateBanner(receipt.state)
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

    @ViewBuilder
    private func stateBanner(_ state: SubmissionState) -> some View {
        switch state {
        case .pending:
            banner("Pending — the cluster has not reported the outcome yet.", color: .secondary)
        case .confirmed:
            banner("Confirmed.", color: DesignTokens.successColor)
        case .failed(let message):
            banner("Failed: \(message)", color: DesignTokens.errorColor)
        case .expiredVerifiedNonInclusion:
            banner("Expired without landing — review a fresh quote to continue.", color: DesignTokens.errorColor)
        case .unresolvedHistory:
            banner("Outcome unresolved — history could not verify this transaction. Approval stays blocked.", color: DesignTokens.errorColor)
        }
    }

    private func banner(_ text: String, color: Color) -> some View {
        Text(text)
            .font(DesignTokens.captionFont)
            .foregroundStyle(color)
    }

    /// Formats integer lamports as an exact decimal SOL string.
    private static func decimalSOL(fromLamports lamports: UInt64) -> String {
        let whole = lamports / 1_000_000_000
        let fraction = lamports % 1_000_000_000
        guard fraction > 0 else { return "\(whole)" }
        var digits = String(fraction)
        digits = String(repeating: "0", count: 9 - digits.count) + digits
        while digits.hasSuffix("0") { digits.removeLast() }
        return "\(whole).\(digits)"
    }

    /// A short stable hex identity for the bound message bytes.
    private static func shortHash(_ data: Data) -> String {
        data.prefix(8).map { String(format: "%02x", $0) }.joined() + "…"
    }
}
