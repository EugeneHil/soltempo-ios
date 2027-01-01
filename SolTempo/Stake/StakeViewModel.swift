import Foundation
import Observation
import WalletCore

/// Drives the staking screen: lists the wallet's positions at the observed
/// epoch, exposes policy-gated actions and composes review intents through
/// the shared review flow.
@MainActor
@Observable
final class StakeViewModel {
    let walletAddress: WalletAddress

    /// The wallet's positions at the last successful refresh.
    private(set) var positions: [StakePosition] = []
    /// Policy availability rows for the listed positions.
    private(set) var actions: [StakeActionAvailability] = []
    /// The epoch the current observation was taken at.
    private(set) var observedEpoch: UInt64?
    /// The listing failure, when the last refresh failed. A failed listing
    /// keeps the previous positions until a fresh one succeeds.
    private(set) var loadError: String?
    /// The staged transient signer of a pending create intent.
    private(set) var pendingCreateSigner: SigningKey?

    private let accounts: StakeAccounts
    private var refreshRevision = 0

    init(accounts: StakeAccounts, walletAddress: WalletAddress) {
        self.accounts = accounts
        self.walletAddress = walletAddress
    }

    /// Re-lists positions by authority and refreshes the policy rows. This
    /// also rediscovers positions after a wallet recovery.
    func refresh() async {
        refreshRevision &+= 1
        let revision = refreshRevision
        do {
            let listed = try await accounts.list(for: walletAddress)
            let checkedActions = await accounts.actions(for: listed, wallet: walletAddress)
            guard revision == refreshRevision, !Task.isCancelled else { return }
            positions = listed
            actions = checkedActions
            observedEpoch = listed.first?.observedEpoch
            loadError = nil
        } catch {
            guard revision == refreshRevision, !Task.isCancelled else { return }
            loadError = "The stake listing failed: \(error)"
        }
    }

    /// The policy rows for one position.
    func availability(for position: StakePosition) -> [StakeActionAvailability] {
        actions.filter { $0.position == position.address }
    }

    /// Composes the review intent for one position action. Amounts come from
    /// the observed balances: the stakeable balance for a delegation, the
    /// staked amount for a deactivation, the whole balance for a withdrawal.
    func intent(
        for action: StakeActionKind,
        position: StakePosition,
        voter: WalletAddress?
    ) async throws -> TransactionIntent {
        let positions = try await accounts.list(for: walletAddress)
        guard let current = positions.first(where: { $0.address == position.address }),
              let availability = StakePolicy.actions(for: [current], wallet: walletAddress)
                .first(where: { $0.kind == action }) else {
            throw QuoteError.incompleteIntent("The position changed. Refresh positions and try again.")
        }
        let needsWithdrawalSimulation = action == .withdraw && current.withdrawer == walletAddress
            && current.delegation?.deactivationEpoch == current.observedEpoch
        guard availability.available || needsWithdrawalSimulation else {
            throw QuoteError.incompleteIntent("The position changed. Refresh positions and try again.")
        }
        return try await accounts.intent(for: action, position: current, voter: voter)
    }

    /// Composes a create intent and stages its transient signer. The signer
    /// must be handed to the approval so the journaled address and the
    /// signing key stay bound; it is consumed once at approval time.
    func createIntent(fundingSOL: String) throws -> TransactionIntent {
        let staged = try StakeInstructions.makeCreateIntent(payer: walletAddress, fundingSOL: fundingSOL)
        pendingCreateSigner = staged.transientSigner
        return staged.intent
    }

    /// Consumes the staged create signer after its approval.
    func consumeCreateSigner() -> SigningKey? {
        let signer = pendingCreateSigner
        pendingCreateSigner = nil
        return signer
    }
}
