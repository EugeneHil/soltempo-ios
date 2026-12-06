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

    init(accounts: StakeAccounts, walletAddress: WalletAddress) {
        self.accounts = accounts
        self.walletAddress = walletAddress
    }

    /// Re-lists positions by authority and refreshes the policy rows. This
    /// also rediscovers positions after a wallet recovery.
    func refresh() async {
        do {
            let listed = try await accounts.list(for: walletAddress)
            positions = listed
            actions = StakePolicy.actions(for: listed, wallet: walletAddress)
            observedEpoch = listed.first?.observedEpoch
            loadError = nil
        } catch {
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
    ) throws -> TransactionIntent {
        try StakeInstructions.makeIntent(for: action, position: position, voter: voter)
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
