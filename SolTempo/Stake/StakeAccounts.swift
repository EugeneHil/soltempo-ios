import Foundation
import WalletCore

/// One serialized stake account as the source reported it.
struct RawStakeAccount: Sendable, Equatable {
    let address: WalletAddress
    let data: Data
    /// The slot of the observation when the source reports one.
    let observedSlot: UInt64?

    init(address: WalletAddress, data: Data, observedSlot: UInt64? = nil) {
        self.address = address
        self.data = data
        self.observedSlot = observedSlot
    }
}

/// The stake-account surface the reader depends on. Implementations report
/// accounts by withdrawer authority so recovery can rediscover positions.
protocol StakeAccountFetching: Sendable {
    /// The currently observed epoch.
    func currentEpoch() async throws -> UInt64
    /// The serialized stake accounts the authority can withdraw from.
    func stakeAccounts(withdraw authority: WalletAddress) async throws -> [RawStakeAccount]
}

/// Reads stake positions for a wallet. Red skeleton: the read lands with the
/// green commit and `StakeAccountsTests` observes the expected failures.
struct StakeAccounts {
    private let fetcher: any StakeAccountFetching

    init(fetcher: any StakeAccountFetching) {
        self.fetcher = fetcher
    }

    /// Every stake position the wallet can withdraw, observed at the source's
    /// current epoch. Uninitialized accounts are skipped; malformed data
    /// throws.
    func list(for wallet: WalletAddress) async throws -> [StakePosition] {
        throw StakeDecodeError.toShort(0)
    }
}
