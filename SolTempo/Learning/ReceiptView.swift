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
            row("Amount", "\(decimalSOL(receipt.amountLamports)) SOL")
            if let fee = receipt.feeLamports {
                row("Estimated fee", "\(decimalSOL(fee)) SOL")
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
            if receipt.source == .live {
                row("Signature", Self.short(receipt.signature))
            }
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
            banner("Pending — the operation is not yet visible in this observation.", color: .secondary)
        case .failed:
            banner("Withdrawal failed. The stake is still cooling down.", color: DesignTokens.errorColor)
        case .interrupted:
            banner("Connection interrupted. Check the original submission before retrying.", color: .secondary)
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
                "Deactivation is cooling down; check withdrawal availability in epoch \(epoch). A confirmed deactivation still locks the funds until then.",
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

    /// A short stable base58 identity for the signature.
    private static func short(_ signature: Signature) -> String {
        String(Base58.encode(signature.bytes).prefix(12)) + "…"
    }
}

struct OfflineReplayView: View {
    @State private var model: ReplayModel?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.spacing) {
                if let model, let snapshot = model.snapshot {
                    Text(snapshot.timestamp.formatted(date: .abbreviated, time: .shortened))
                    if let activation = snapshot.positions.first?.activation {
                        Text("Stake: " + activation.rawValue.capitalized)
                    }
                    if let receipt = model.receipts.first {
                        ReceiptView(receipt: receipt)
                        if receipt.intent.action == .withdrawStake && receipt.status == .confirmed {
                            Text("The withdrawal closed the stake account.")
                        }
                    }
                    Button("Next observation") { model.advance() }
                        .disabled(model.isFinished)
                    Button("Restart replay") {
                        model.begin()
                        model.advance()
                    }
                } else {
                    Text("Recorded scenario unavailable.")
                }
            }
            .padding(DesignTokens.padding)
        }
        .navigationTitle("Offline replay")
        .onAppear {
            guard let url = Bundle.main.url(forResource: "stake-replay-v1", withExtension: "json"),
                  let replay = try? ReplayModel.scenario(url: url) else { return }
            replay.begin()
            replay.advance()
            model = replay
        }
        .onDisappear { model?.clear() }
    }
}
