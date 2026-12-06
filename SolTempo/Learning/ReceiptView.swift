import SwiftUI
import WalletCore

/// Renders a SolReceipt on the shared tokens: the data-source label, the
/// status, the operation facts, the next eligible action, and the Devnet
/// explorer link for live signatures only.
struct ReceiptView: View {
    let receipt: SolReceipt

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.spacing) {
            Text(receipt.source == .live ? DesignTokens.liveSourceLabel : DesignTokens.replaySourceLabel)
                .font(DesignTokens.captionFont)
            statusBanner
            row("Operation", receipt.intent.action.rawValue)
            row("Amount", "\(Self.decimalSOL(receipt.amountLamports)) SOL")
            if let fee = receipt.feeLamports {
                row("Message fee (journaled from the review quote)", "\(Self.decimalSOL(fee)) SOL")
            } else {
                row("Message fee", "Not priced at review time")
            }
            row("Wallet", receipt.wallet.value)
            row("Destination", receipt.destination.value)
            if let stake = receipt.stakeAccount {
                row("Stake account", stake.value)
            }
            if let epoch = receipt.epoch {
                row("Observed epoch", String(epoch))
            }
            row("Signature", Self.short(receipt.signature))
            nextActionBanner
            if let url = receipt.explorerURL {
                Link("Open in Explorer", destination: url)
                    .font(DesignTokens.captionFont)
            }
        }
        .padding(DesignTokens.padding)
    }

    @ViewBuilder
    private var statusBanner: some View {
        switch receipt.status {
        case .pending:
            banner("Pending — the cluster has not reported the outcome yet.", color: .secondary)
        case .confirmed:
            banner("Confirmed.", color: DesignTokens.successColor)
        }
    }

    @ViewBuilder
    private var nextActionBanner: some View {
        switch receipt.nextAction {
        case .none:
            EmptyView()
        case .waitUntilEpoch(let epoch):
            banner(
                "Deactivation is cooling down; the SOL becomes withdrawable after epoch \(epoch). A confirmed deactivation still locks the funds until then.",
                color: .secondary
            )
        case .withdrawAvailable:
            banner("The whole balance may move now — review a withdrawal.", color: DesignTokens.successColor)
        }
    }

    private func banner(_ text: String, color: Color) -> some View {
        Text(text)
            .font(DesignTokens.captionFont)
            .foregroundStyle(color)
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

    /// Formats integer lamports as an exact decimal SOL string.
    private static func decimalSOL(_ lamports: UInt64) -> String {
        let whole = lamports / 1_000_000_000
        let fraction = lamports % 1_000_000_000
        guard fraction > 0 else { return "\(whole)" }
        var digits = String(fraction)
        digits = String(repeating: "0", count: 9 - digits.count) + digits
        while digits.hasSuffix("0") { digits.removeLast() }
        return "\(whole).\(digits)"
    }

    /// A short stable base58 identity for the signature.
    private static func short(_ signature: Signature) -> String {
        String(Base58.encode(signature.bytes).prefix(12)) + "…"
    }
}
