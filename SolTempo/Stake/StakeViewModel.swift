import Foundation
import Observation
import WalletCore

/// Drives the staking screen: lists the wallet's positions at the observed
/// epoch, exposes policy-gated actions and composes review intents through
/// the shared review flow. Skeleton slice: inert until the instruction slice
/// implementation lands.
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
    /// The listing failure, when the last refresh failed.
    private(set) var loadError: String?
    /// The staged transient signer of a pending create intent.
    private(set) var pendingCreateSigner: SigningKey?

    private let accounts: StakeAccounts

    init(accounts: StakeAccounts, walletAddress: WalletAddress) {
        self.accounts = accounts
        self.walletAddress = walletAddress
    }

    /// Re-lists positions by authority and refreshes the policy rows.
    func refresh() async {}

    /// The policy rows for one position.
    func availability(for position: StakePosition) -> [StakeActionAvailability] {
        []
    }

    /// Composes the review intent for one position action.
    func intent(
        for action: StakeActionKind,
        position: StakePosition,
        voter: WalletAddress?
    ) throws -> TransactionIntent {
        TransactionIntent(action: .delegateStake, amountLamports: 0, source: walletAddress, destination: position.address)
    }

    /// Composes a create intent and stages its transient signer.
    func createIntent(fundingSOL: String) throws -> TransactionIntent {
        TransactionIntent(action: .createStake, amountLamports: 0, source: walletAddress, destination: walletAddress)
    }

    /// Consumes the staged create signer after its approval.
    func consumeCreateSigner() -> SigningKey? {
        nil
    }
}
