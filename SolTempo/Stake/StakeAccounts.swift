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
    /// The serialized stake accounts naming the authority as staker or withdrawer.
    func stakeAccounts(for authority: WalletAddress) async throws -> [RawStakeAccount]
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
        return try accounts.compactMap { raw in
            try StakeAccountDecoder.decode(
                address: raw.address,
                data: raw.data,
                observedEpoch: epoch,
                observedSlot: raw.observedSlot,
                lamports: raw.lamports
            )
        }
    }
}
