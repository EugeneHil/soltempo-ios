import Foundation
import WalletCore

/// The Solana native stake program.
enum StakeProgram {
    /// The canonical native program address: base58 of its 32-byte id. An
    /// earlier revision carried a truncated 37-character literal, which the
    /// byte-exact instruction tests exposed.
    static let programId = "Stake11111111111111111111111111111111111111"
}

extension DevnetRPC: StakeAccountFetching {
    func currentEpoch() async throws -> UInt64 {
        let result = try await callRPC(method: "getEpochInfo", params: [])
        return try scalarValue(from: result, field: "epoch", method: "getEpochInfo")
    }

    func currentStakeRentExemptReserve() async throws -> UInt64 {
        let method = "getMinimumBalanceForRentExemption"
        let result = try await callRPC(method: method, params: [
            StakeInstructions.stakeAccountSpace,
            ["commitment": "confirmed"],
        ])
        return try scalarValue(from: result, field: nil, method: method)
    }

    func currentMinimumDelegation() async throws -> UInt64 {
        let method = "getStakeMinimumDelegation"
        let result = try await callRPC(method: method, params: [["commitment": "confirmed"]])
        return try scalarValue(from: result, field: "value", method: method)
    }

    func stakeAccounts(for authority: WalletAddress) async throws -> [RawStakeAccount] {
        async let staker = stakeAccounts(for: authority, matchingOffset: StakeAccountDecoder.stakerOffset)
        async let withdrawer = stakeAccounts(for: authority, matchingOffset: StakeAccountDecoder.withdrawerOffset)
        let (byStaker, byWithdrawer) = try await (staker, withdrawer)
        var addresses = Set<WalletAddress>()
        return (byStaker + byWithdrawer).filter { addresses.insert($0.address).inserted }
    }

    private func stakeAccounts(for authority: WalletAddress, matchingOffset offset: Int) async throws -> [RawStakeAccount] {
        let result = try await callRPC(
            method: "getProgramAccounts",
            params: [
                StakeProgram.programId,
                [
                    "encoding": "base64",
                    "filters": [
                        ["memcmp": ["offset": offset, "bytes": authority.value]],
                    ],
                ],
            ]
        )
        guard let entries = result as? [[String: Any]] else {
            throw DevnetRPCError.malformedResponse("getProgramAccounts result is not an array")
        }
        return try entries.map { entry in
            guard let pubkey = entry["pubkey"] as? String else {
                throw DevnetRPCError.malformedResponse("getProgramAccounts entry has no pubkey")
            }
            guard let account = entry["account"] as? [String: Any],
                  let dataField = account["data"] as? [Any],
                  let encoded = dataField.first as? String,
                  let data = Data(base64Encoded: encoded) else {
                throw DevnetRPCError.malformedResponse("getProgramAccounts entry has no base64 account data")
            }
            let lamports = (account["lamports"] as? NSNumber)?.uint64Value ?? 0
            return RawStakeAccount(address: WalletAddress(pubkey), data: data, observedSlot: nil, lamports: lamports)
        }
    }
}
