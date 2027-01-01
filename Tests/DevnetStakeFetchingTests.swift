import Foundation
import Testing
import WalletCore
import os
@testable import SolTempo

private func makeMockedRPC() throws -> DevnetRPC {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MockURLProtocol.self]
    return DevnetRPC(session: URLSession(configuration: configuration))
}

@Suite("Devnet stake fetching")
struct DevnetStakeFetchingTests {
    init() {
        MockURLProtocol.reset()
    }

    @Test("Minimum delegation reads the confirmed value and rejects invalid amounts")
    func minimumDelegation() async throws {
        let rpc = try makeMockedRPC()
        MockURLProtocol.setHandler { _, body in
            let data = try #require(body)
            let payload = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(payload["method"] as? String == "getStakeMinimumDelegation")
            let params = try #require(payload["params"] as? [[String: String]])
            #expect(params.first?["commitment"] == "confirmed")
            return (200, Data(#"{"jsonrpc":"2.0","result":{"value":123456789},"id":1}"#.utf8))
        }
        let minimum = try await rpc.currentMinimumDelegation()
        #expect(minimum == 123_456_789)
        MockURLProtocol.setHandler { _, _ in
            (200, Data(#"{"jsonrpc":"2.0","result":{"value":-1},"id":1}"#.utf8))
        }
        await #expect(throws: DevnetRPCError.self) {
            try await rpc.currentMinimumDelegation()
        }
    }

    @Test("Timestamp lockups use the block time of the confirmed slot")
    func confirmedTime() async throws {
        let rpc = try makeMockedRPC()
        MockURLProtocol.setHandler { _, body in
            let data = try #require(body)
            let payload = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            if payload["method"] as? String == "getEpochInfo" {
                return (200, Data(#"{"jsonrpc":"2.0","result":{"absoluteSlot":123},"id":1}"#.utf8))
            }
            #expect(payload["method"] as? String == "getBlockTime")
            #expect(payload["params"] as? [Int] == [123])
            return (200, Data(#"{"jsonrpc":"2.0","result":1800000000,"id":1}"#.utf8))
        }
        let timestamp = try await rpc.currentUnixTime()
        #expect(timestamp == 1_800_000_000)
    }

    @Test("currentEpoch reads the epoch from getEpochInfo")
    func currentEpochReadsEpochInfo() async throws {
        let rpc = try makeMockedRPC()
        MockURLProtocol.setHandler { _, _ in
            (200, #"{"jsonrpc":"2.0","result":{"epoch":777,"absoluteSlot":1000,"slotIndex":1},"id":1}"#.data(using: .utf8)!)
        }

        let epoch = try await rpc.currentEpoch()

        #expect(epoch == 777)
    }

    @Test("Successful simulation must drain the stake account to confirm full withdrawal")
    func fullWithdrawalMustDrainTheStakeAccount() async throws {
        let rpc = try makeMockedRPC()
        let intent = TransactionIntent(
            action: .withdrawStake,
            amountLamports: 2_282_880,
            source: StakeFixture.withdrawer,
            destination: StakeFixture.withdrawer,
            stakeAccount: StakeFixture.custodian
        )
        let accountResponse = OSAllocatedUnfairLock(initialState: #"{"lamports":844600}"#)
        MockURLProtocol.setHandler { _, requestBody in
            let request = try #require(requestBody)
            let payload = try #require(JSONSerialization.jsonObject(with: request) as? [String: Any])
            if payload["method"] as? String == "getLatestBlockhash" {
                let result = #"{"jsonrpc":"2.0","result":{"value":{"blockhash":"52Y2w7NXvFk4zUsVGXaq3ai8xBVNV8FX7aME2Vpz2tH","lastValidBlockHeight":1000}},"id":1}"#
                return (200, Data(result.utf8))
            }
            #expect(payload["method"] as? String == "simulateTransaction")
            let params = try #require(payload["params"] as? [Any])
            let options = try #require(params.last as? [String: Any])
            let accounts = try #require(options["accounts"] as? [String: Any])
            #expect(accounts["addresses"] as? [String] == [StakeFixture.custodian.value])
            #expect(options["sigVerify"] as? Bool == false)
            let account = accountResponse.withLock { $0 }
            let result = #"{"jsonrpc":"2.0","result":{"value":{"err":null,"accounts":[\#(account)]}},"id":1}"#
            return (200, Data(result.utf8))
        }

        let remaining = try await rpc.fullWithdrawalFailure(for: intent)
        #expect(remaining != nil)

        accountResponse.withLock { $0 = #"{"lamports":false}"# }
        await #expect(throws: DevnetRPCError.malformedResponse("simulateTransaction account has no unsigned lamport balance")) {
            _ = try await rpc.fullWithdrawalFailure(for: intent)
        }

        accountResponse.withLock { $0 = #"{"lamports":0.5}"# }
        await #expect(throws: DevnetRPCError.malformedResponse("simulateTransaction account has no unsigned lamport balance")) {
            _ = try await rpc.fullWithdrawalFailure(for: intent)
        }

        accountResponse.withLock { $0 = "null" }
        let closed = try await rpc.fullWithdrawalFailure(for: intent)
        #expect(closed == nil)
    }

    @Test("Simulation rejects a stake amount that differs from the quote")
    func simulationRequiresTheQuotedStakeAmount() async throws {
        let rpc = try makeMockedRPC()
        let data = StakeFixture.delegated(stakeLamports: 2_500_000_000, activationEpoch: 5)
        let result = #"{"jsonrpc":"2.0","result":{"value":{"err":null,"accounts":[{"data":["\#(data.base64EncodedString())","base64"]}]}},"id":1}"#
        MockURLProtocol.setHandler { _, _ in (200, Data(result.utf8)) }
        let message = Data([1, 0, 0])
        let stakeAccount = StakeFixture.custodian

        let mismatch = try await rpc.simulate(message, checking: .stakeAmount(stakeAccount, 3_000_000_000))
        #expect(mismatch.failed)

        let exact = try await rpc.simulate(message, checking: .stakeAmount(stakeAccount, 2_500_000_000))
        #expect(!exact.failed)
    }

    @Test("stakeAccounts queries both authority offsets and deduplicates results")
    func stakeAccountsQueriesBothAuthorities() async throws {
        let rpc = try makeMockedRPC()
        let withdrawer = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
        let payload = StakeFixture.initialized().base64EncodedString()
        let body = #"{"jsonrpc":"2.0","result":[{"pubkey":"Stk1111111111111111111111111111111111111","account":{"data":["\#(payload)","base64"],"owner":"Stake11111111111111111111111111111111111111","lamports":2282880}}],"id":1}"#
        let requestedOffsets = OSAllocatedUnfairLock(initialState: Set<Int>())
        MockURLProtocol.setHandler { _, requestBody in
            let request = try #require(requestBody)
            let json = try #require(String(data: request, encoding: .utf8))
            #expect(json.contains("getProgramAccounts"))
            #expect(json.contains(StakeProgram.programId))
            #expect(json.contains(withdrawer))
            let payloadObject = try #require(JSONSerialization.jsonObject(with: request) as? [String: Any])
            let params = try #require(payloadObject["params"] as? [Any])
            let options = try #require(params.last as? [String: Any])
            let filters = try #require(options["filters"] as? [[String: [String: Any]]])
            let offset = try #require(filters.first?["memcmp"]?["offset"] as? Int)
            requestedOffsets.withLock { offsets in
                _ = offsets.insert(offset)
            }
            return (200, Data(body.utf8))
        }

        let accounts = try await rpc.stakeAccounts(for: WalletAddress(withdrawer))

        #expect(requestedOffsets.withLock { $0 } == Set([12, 44]))
        #expect(accounts.count == 1)
        #expect(accounts.first?.address.value == "Stk1111111111111111111111111111111111111")
        #expect(accounts.first?.data == StakeFixture.initialized())

    }
}
