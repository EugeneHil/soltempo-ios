import SwiftUI
import WalletCore

/// The staking review screen: compose an operation, review it into a quote
/// and approve. Withdrawal destinations are locked to the owner's wallet, and
/// the approval binds to the current draft, so editing the form invalidates a
/// previously reviewed quote.
struct QuoteView: View {
    let flow: TransactionFlowModel
    let walletAddress: WalletAddress?

    @State private var action: TransactionIntent.Action = .delegateStake
    @State private var amountText: String = ""
    @State private var destinationText: String = ""
    @State private var voteAccountText: String = ""
    @State private var inputError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.spacing) {
                Text("Stake on Devnet")
                    .font(DesignTokens.sectionTitleFont)
                Text("Review the exact operation, fee and addresses before approving. Devnet test SOL only.")
                    .font(DesignTokens.captionFont)

                Picker("Operation", selection: $action) {
                    ForEach(TransactionIntent.Action.allCases.filter { $0 != .createStake }, id: \.self) { candidate in
                        Text(candidate.rawValue).tag(candidate)
                    }
                }

                TextField("Amount in SOL", text: $amountText)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("Stake account address", text: $destinationText)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                if action == .withdrawStake {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Withdrawal destination (your wallet)")
                            .font(DesignTokens.captionFont)
                        Text(walletAddress?.value ?? "—")
                            .font(DesignTokens.monospacedValueFont)
                            .textSelection(.enabled)
                    }
                }

                if action == .delegateStake {
                    TextField("Validator vote account", text: $voteAccountText)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Button("Review quote") { Task { await review() } }
                    .buttonStyle(.borderedProminent)

                if let inputError {
                    Text(inputError)
                        .font(DesignTokens.captionFont)
                        .foregroundStyle(DesignTokens.errorColor)
                }

                if let draft = flow.draftQuote {
                    ApprovalView(
                        quote: draft,
                        receipt: flow.receipt,
                        errorMessage: flow.errorMessage,
                        onApprove: { Task { await flow.approve(draft) } }
                    )
                } else if let error = flow.errorMessage {
                    Text(error).font(DesignTokens.captionFont).foregroundStyle(DesignTokens.errorColor)
                }
            }
            .padding(DesignTokens.padding)
        }
        .onChange(of: action) { flow.invalidateReview() }
        .onChange(of: amountText) { flow.invalidateReview() }
        .onChange(of: destinationText) { flow.invalidateReview() }
        .onChange(of: voteAccountText) { flow.invalidateReview() }
    }

    private func review() async {
        inputError = nil
        guard let source = walletAddress else {
            inputError = "Approve a wallet first."
            return
        }
        let trimmed = destinationText.trimmingCharacters(in: .whitespaces)
        guard Base58.decode(trimmed)?.count == 32 else {
            inputError = "Enter a valid stake account address."
            return
        }
        let target = WalletAddress(trimmed)
        let destination = action == .withdrawStake ? source : target
        let voteAccount: WalletAddress?
        if action == .delegateStake {
            let trimmedVote = voteAccountText.trimmingCharacters(in: .whitespaces)
            guard !trimmedVote.isEmpty else {
                inputError = "Enter the validator's vote account address."
                return
            }
            voteAccount = WalletAddress(trimmedVote)
        } else {
            voteAccount = nil
        }
        do {
            let intent = try TransactionIntent(
                action: action,
                amountSOL: amountText.trimmingCharacters(in: .whitespaces),
                source: source,
                destination: destination,
                stakeAccount: action == .withdrawStake ? target : nil,
                voteAccount: voteAccount
            )
            await flow.review(intent)
        } catch let error as SOLAmountError {
            inputError = "The amount is not a valid SOL value: \(error)"
        } catch {
            inputError = "Could not compose the operation: \(error)"
        }
    }
}
