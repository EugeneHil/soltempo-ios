import Foundation
import WalletCore

/// One serialized stake account as the source reported it.
struct RawStakeAccount: Sendable, Equatable {
    let address: WalletAddress
    let data: Data
    /// The account's lamport balance at the observation.
    let lamports: UInt64
    /// The slot of the observation when the source reports one.
    let observedSlot: UInt64?

    init(address: WalletAddress, data: Data, observedSlot: UInt64? = nil, lamports: UInt64 = 0) {
        self.address = address
        self.data = data
        self.observedSlot = observedSlot
        self.lamports = lamports
    }
}

/// The stake-account surface the reader depends on. Implementations report
/// accounts by stake or withdrawal authority so recovery can rediscover positions.
protocol StakeAccountFetching: Sendable {
    /// The currently observed epoch.
    func currentEpoch() async throws -> UInt64
    func currentUnixTime() async throws -> Int64
    /// The serialized stake accounts naming the authority as staker or withdrawer.
    func stakeAccounts(for authority: WalletAddress) async throws -> [RawStakeAccount]
    /// The network's current rent-exempt reserve for a native stake account.
    func currentStakeRentExemptReserve() async throws -> UInt64
    func currentMinimumDelegation() async throws -> UInt64
    /// Returns the reason the chain could not confirm a full withdrawal, or nil on success.
    func fullWithdrawalFailure(for intent: TransactionIntent) async throws -> String?
}

/// Reads stake positions for a wallet.
struct StakeAccounts {
    private let fetcher: any StakeAccountFetching

    init(fetcher: any StakeAccountFetching) {
        self.fetcher = fetcher
    }

    /// Every stake position naming the wallet as an authority, observed at the source's
    /// current epoch. Uninitialized accounts are skipped; malformed data
    /// throws. Callers re-list after any state change to refresh the
    /// observation, which also rediscovers positions by authority after a
    /// wallet recovery.
    func list(for wallet: WalletAddress) async throws -> [StakePosition] {
        let epoch = try await fetcher.currentEpoch()
        let accounts = try await fetcher.stakeAccounts(for: wallet)
        let needsClock = accounts.contains { raw in
            raw.data.dropFirst(76).prefix(8).contains { $0 != 0 }
        }
        // An unavailable clock blocks withdrawal only. Stake authority actions remain usable.
        let time = needsClock ? (try? await fetcher.currentUnixTime()) : nil
        return try accounts.compactMap { raw in
            try StakeAccountDecoder.decode(
                address: raw.address,
                data: raw.data,
                observedEpoch: epoch,
                observedSlot: raw.observedSlot,
                lamports: raw.lamports,
                observedUnixTime: time
            )
        }
    }

    func actions(for positions: [StakePosition], wallet: WalletAddress) async -> [StakeActionAvailability] {
        var actions: [StakeActionAvailability] = []
        for position in positions {
            for action in StakePolicy.actions(for: [position], wallet: wallet) {
                guard action.kind == .withdraw, position.withdrawer == wallet,
                      position.lockupReason == nil,
                      action.available || position.delegation?.deactivationEpoch != nil else {
                    actions.append(action)
                    continue
                }
                let failure: String?
                do {
                    let intent = try StakeInstructions.makeIntent(for: .withdraw, position: position)
                    failure = try await fetcher.fullWithdrawalFailure(for: intent)
                } catch {
                    failure = "Devnet could not verify the full withdrawal. Refresh and try again."
                }
                actions.append(StakeActionAvailability(
                    kind: .withdraw,
                    position: action.position,
                    available: failure == nil,
                    unavailableReason: failure
                ))
            }
        }
        return actions
    }

    func createIntent(
        payer: WalletAddress,
        fundingSOL: String
    ) async throws -> (intent: TransactionIntent, transientSigner: SigningKey) {
        let reserve = try await fetcher.currentStakeRentExemptReserve()
        return try StakeInstructions.makeCreateIntent(payer: payer, fundingSOL: fundingSOL, rentReserve: reserve)
    }

    func intent(
        for action: StakeActionKind,
        position: StakePosition,
        voter: WalletAddress?
    ) async throws -> TransactionIntent {
        guard action == .delegate else {
            return try StakeInstructions.makeIntent(for: action, position: position)
        }
        let reserve = try await fetcher.currentStakeRentExemptReserve()
        let minimum = try await fetcher.currentMinimumDelegation()
        return try StakeInstructions.makeIntent(
            for: action,
            position: position,
            voter: voter,
            currentRentExemptReserve: reserve,
            minimumDelegation: minimum
        )
    }

    func manualIntent(
        action: TransactionIntent.Action,
        wallet: WalletAddress,
        stakeAccount: WalletAddress,
        voteAccount: WalletAddress? = nil,
        withdrawalAmountSOL: String = ""
    ) async throws -> TransactionIntent {
        switch action {
        case .withdrawStake:
            return try TransactionIntent(
                action: .withdrawStake,
                amountSOL: withdrawalAmountSOL,
                source: wallet,
                destination: wallet,
                stakeAccount: stakeAccount
            )
        case .delegateStake, .deactivateStake:
            let positions = try await list(for: wallet)
            guard let position = positions.first(where: { $0.address == stakeAccount && $0.staker == wallet }) else {
                throw QuoteError.incompleteIntent("Enter a stake account for which your wallet is the staker.")
            }
            if action == .delegateStake, position.delegation != nil {
                throw QuoteError.incompleteIntent("Select an initialized stake account that has never been delegated.")
            }
            return try await intent(
                for: action == .delegateStake ? .delegate : .deactivate,
                position: position,
                voter: voteAccount
            )
        case .createStake:
            throw QuoteError.incompleteIntent("Use the stake positions screen to create an account.")
        }
    }
}
