import Foundation
import WalletCore

/// The Solana native stake program.
enum StakeProgram {
    static let programId = "Stake11111111111111111111111111111111"
}

extension DevnetRPC: StakeAccountFetching {
    func currentEpoch() async throws -> UInt64 {
        throw DevnetRPCError.rpcFailed("red skeleton")
    }

    func stakeAccounts(withdraw authority: WalletAddress) async throws -> [RawStakeAccount] {
        throw DevnetRPCError.rpcFailed("red skeleton")
    }
}
