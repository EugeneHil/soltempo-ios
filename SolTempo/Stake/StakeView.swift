import SwiftUI
import WalletCore

/// The staking screen: the wallet's stake positions with policy-gated
/// actions, create-account composition, and the shared review flow. Positions
/// are listed by authority, so a recovered wallet rediscovers them.
struct StakeView: View {
    let flow: TransactionFlowModel
    let walletAddress: WalletAddress

    @State private var model: StakeViewModel
    @State private var voteAccountText = ""
    @State private var fundingText = ""
    @State private var inputError: String?

    init(flow: TransactionFlowModel, walletAddress: WalletAddress) {
        self.flow = flow
        self.walletAddress = walletAddress
        _model = State(initialValue: StakeViewModel(
            accounts: StakeAccounts(fetcher: DevnetRPC()),
            walletAddress: walletAddress
        ))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.spacing) {
                header
                createSection
                TextField("Validator vote account", text: $voteAccountText)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                positionsSection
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
                        onApprove: {
                            Task { await flow.approve(draft, transientSigner: model.consumeCreateSigner()) }
                        }
                    )
                } else if let error = flow.errorMessage {
                    Text(error).font(DesignTokens.captionFont).foregroundStyle(DesignTokens.errorColor)
                }
                ForEach((flow.pendingReceipts + flow.closedReceipts).filter {
                    $0.intent.source == walletAddress
                        && (flow.draftQuote == nil || $0.signature != flow.receipt?.signature)
                }, id: \.signature.bytes) { receipt in
                    SubmissionReceiptView(receipt: receipt)
                }
            }
            .padding(DesignTokens.padding)
        }
        .task { await model.refresh() }
        .onChange(of: fundingText) { flow.invalidateReview() }
        .onChange(of: voteAccountText) { flow.invalidateReview() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: DesignTokens.spacing) {
            Text("Your stake positions")
                .font(DesignTokens.sectionTitleFont)
            Text("Observed on Devnet at epoch \(model.observedEpoch.map(String.init) ?? "—"). Review every operation before approving.")
                .font(DesignTokens.captionFont)
            if let loadError = model.loadError {
                Text(loadError)
                    .font(DesignTokens.captionFont)
                    .foregroundStyle(DesignTokens.errorColor)
            }
        }
    }

    private var createSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.spacing) {
            Text("Create a stake account")
                .font(DesignTokens.sectionTitleFont)
            Text("Funds a fresh account with at least its rent-exempt reserve. A transient key signs the creation and is discarded; the account address is journaled.")
                .font(DesignTokens.captionFont)
            TextField("Funding in SOL", text: $fundingText)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Review creation") {
                Task { await reviewCreate() }
            }
            .buttonStyle(.bordered)
        }
        .padding(DesignTokens.padding)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: DesignTokens.cornerRadius))
    }

    @ViewBuilder
    private var positionsSection: some View {
        if model.positions.isEmpty {
            Text(model.loadError == nil ? "No stake positions yet for this wallet." : "")
                .font(DesignTokens.captionFont)
        } else {
            ForEach(model.positions, id: \.address) { position in
                positionCard(position)
            }
        }
    }

    private func positionCard(_ position: StakePosition) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.spacing) {
            Text(position.address.value)
                .font(DesignTokens.monospacedValueFont)
                .textSelection(.enabled)
            Text("\(Self.activationLabel(position.activation)) · balance \(Self.decimalSOL(position.balanceLamports)) SOL")
                .font(DesignTokens.captionFont)

            let rows = model.availability(for: position)
            ForEach(rows, id: \.kind) { row in
                actionRow(row, position: position)
            }
        }
        .padding(DesignTokens.padding)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: DesignTokens.cornerRadius))
    }

    @ViewBuilder
    private func actionRow(_ row: StakeActionAvailability, position: StakePosition) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if row.available {
                Button(row.kind == .delegate ? "Delegate…" : Self.actionLabel(row.kind)) {
                    Task { await review(position: position, action: row.kind) }
                }
                .buttonStyle(.bordered)
            } else {
                Text("\(Self.actionLabel(row.kind)) unavailable: \(row.unavailableReason ?? "")")
                    .font(DesignTokens.captionFont)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private static func actionLabel(_ kind: StakeActionKind) -> String {
        switch kind {
        case .delegate: "Delegate"
        case .deactivate: "Deactivate"
        case .withdraw: "Withdraw"
        }
    }

    private func reviewCreate() async {
        inputError = nil
        do {
            let intent = try model.createIntent(fundingSOL: fundingText.trimmingCharacters(in: .whitespaces))
            await flow.review(intent)
        } catch let error as StakeIntentError {
            inputError = Self.createMessage(for: error)
        } catch {
            inputError = "Could not compose the creation: \(error)"
        }
    }

    private func review(position: StakePosition, action: StakeActionKind) async {
        inputError = nil
        do {
            let voter = action == .delegate ? Self.parsedVoteAccount(voteAccountText) : nil
            let intent = try model.intent(for: action, position: position, voter: voter)
            await flow.review(intent)
        } catch let error as StakeIntentError {
            inputError = Self.createMessage(for: error)
        } catch {
            inputError = "Could not compose the operation: \(error)"
        }
    }

    /// The vote account for a delegation, parsed from the suggestion-free
    /// entry field.
    private static func parsedVoteAccount(_ text: String) -> WalletAddress? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard Base58.decode(trimmed)?.count == 32 else { return nil }
        return WalletAddress(trimmed)
    }

    private static func createMessage(for error: StakeIntentError) -> String {
        switch error {
        case .insufficientRentReserve(let needed, let offered):
            "Insufficient funding: a stake account needs at least \(needed) lamports of rent-exempt reserve; the entry covers \(offered)."
        case .belowMinimumDelegation(let minimum, let offered):
            "Below the native minimum delegation: \(minimum) lamports are required; this position stakes \(offered)."
        case .missingVoteAccount:
            "Enter the validator's vote account address to delegate."
        case .missingDelegation:
            "This account was never delegated, so there is nothing to deactivate."
        }
    }

    private static func activationLabel(_ activation: StakeActivation) -> String {
        switch activation {
        case .inactive: "inactive"
        case .activating: "activating"
        case .active: "active"
        case .deactivating: "deactivating"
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
}
