import Foundation
import Testing
import WalletCore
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

    @Test("currentEpoch reads the epoch from getEpochInfo")
    func currentEpochReadsEpochInfo() async throws {
        let rpc = try makeMockedRPC()
        MockURLProtocol.setHandler { _, _ in
            (200, #"{"jsonrpc":"2.0","result":{"epoch":777,"absoluteSlot":1000,"slotIndex":1},"id":1}"#.data(using: .utf8)!)
        }

        let epoch = try await rpc.currentEpoch()

        #expect(epoch == 777)
    }

    @Test("stakeAccounts filters the stake program by the withdrawer authority")
    func stakeAccountsFilterByWithdrawerAuthority() async throws {
        let rpc = try makeMockedRPC()
        let withdrawer = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
        let payload = StakeFixture.initialized().base64EncodedString()
        let body = #"{"jsonrpc":"2.0","result":[{"pubkey":"Stk1111111111111111111111111111111111111","account":{"data":["\#(payload)","base64"],"owner":"Stake11111111111111111111111111111111111111","lamports":2282880}}],"id":1}"#
        MockURLProtocol.setHandler { _, _ in (200, body.data(using: .utf8)!) }

        let accounts = try await rpc.stakeAccounts(withdraw: WalletAddress(withdrawer))

        #expect(accounts.count == 1)
        #expect(accounts.first?.address.value == "Stk1111111111111111111111111111111111111")
        #expect(accounts.first?.data == StakeFixture.initialized())

        let request = try #require(MockURLProtocol.lastBody)
        let json = try #require(String(data: request, encoding: .utf8))
        #expect(json.contains("getProgramAccounts"))
        #expect(json.contains(StakeProgram.programId))
        #expect(json.contains(withdrawer))
        #expect(json.contains("memcmp"))
        let payloadObject = try #require(JSONSerialization.jsonObject(with: request) as? [String: Any])
        let params = try #require(payloadObject["params"] as? [Any])
        let options = try #require(params.last as? [String: Any])
        let filters = try #require(options["filters"] as? [[String: [String: Any]]])
        #expect(filters.first?["memcmp"]?["offset"] as? Int == 44)
    }
}
