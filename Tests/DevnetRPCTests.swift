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

private func jsonRPCResponse(_ result: String) -> Data {
    Data("""
    {"jsonrpc":"2.0","result":\(result),"id":1}
    """.utf8)
}

private let testSignature = Signature(bytes: Data(repeating: 0x2A, count: 64))

@Suite("Devnet submission transport")
struct DevnetRPCTests {
    init() {
        MockURLProtocol.reset()
    }

    @Test("Validator details bind the vote account to its signed name and last vote")
    func validatorDetails() async throws {
        let rpc = try makeMockedRPC()
        let vote = StakeFixture.voter
        let identity = StakeFixture.staker
        MockURLProtocol.setHandler { _, body in
            let data = try #require(body)
            let request = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            if request["method"] as? String == "getVoteAccounts" {
                let votes = #"{"current":[{"votePubkey":"\#(vote.value)","nodePubkey":"\#(identity.value)","commission":5,"lastVote":123}],"delinquent":[]}"#
                return (200, jsonRPCResponse(votes))
            }
            #expect(request["method"] as? String == "getProgramAccounts")
            let info = #"[{"account":{"data":{"parsed":{"type":"validatorInfo","info":{"keys":[{"pubkey":"\#(identity.value)","signer":true}],"configData":{"name":"Example validator"}}}}}}]"#
            return (200, jsonRPCResponse(info))
        }
        let details = try await rpc.validatorDetails(for: vote)
        #expect(details.name == "Example validator")
        #expect(details.commission == 5)
        #expect(details.lastVoteSlot == 123)
        #expect(details.identity == identity)
    }

    @Test("Validator metadata is optional when no name is published")
    func unnamedValidator() async throws {
        let rpc = try makeMockedRPC()
        let vote = StakeFixture.voter
        MockURLProtocol.setHandler { _, body in
            let data = try #require(body)
            let request = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            if request["method"] as? String == "getVoteAccounts" {
                return (200, jsonRPCResponse(#"{"current":[{"votePubkey":"\#(vote.value)","nodePubkey":"\#(StakeFixture.staker.value)","commission":0,"lastVote":321}]}"#))
            }
            return (200, jsonRPCResponse("[]"))
        }
        let details = try await rpc.validatorDetails(for: vote)
        #expect(details.name == nil)
        #expect(details.commission == 0)
    }

    @Test("send posts the message base64-encoded to sendTransaction")
    func sendPostsBase64ToTheSendTransactionMethod() async throws {
        let rpc = try makeMockedRPC()
        MockURLProtocol.setHandler { _, _ in (200, jsonRPCResponse("\"FakeSigBase58\"")) }
        let message = Data("stand-in message bytes".utf8)

        try await rpc.send(message)

        let body = try #require(MockURLProtocol.lastBody)
        let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(payload["method"] as? String == "sendTransaction")
        let params = try #require(payload["params"] as? [Any])
        #expect(params.first as? String == message.base64EncodedString())
    }

    @Test("status maps confirmation, program failure and absence")
    func statusMapsConfirmationFailureAndAbsence() async throws {
        let rpc = try makeMockedRPC()

        MockURLProtocol.setHandler { _, _ in (200, jsonRPCResponse(#"{"context":{"slot":1},"value":[null]}"#)) }
        #expect(try await rpc.status(of: testSignature) == .notFound)

        MockURLProtocol.setHandler { _, _ in
            (200, jsonRPCResponse(#"{"context":{"slot":2},"value":[{"slot":2,"confirmations":10,"confirmationStatus":"finalized","err":null}]}"#))
        }
        #expect(try await rpc.status(of: testSignature) == .confirmed)

        MockURLProtocol.setHandler { _, _ in
            (200, jsonRPCResponse(#"{"context":{"slot":3},"value":[{"slot":3,"confirmationStatus":"confirmed","err":{"InstructionError":[0,{"Custom":1}]}}]}"#))
        }
        let failure = try await rpc.status(of: testSignature)
        guard case .failed = failure else {
            Issue.record("expected a failed status, got \(failure)")
            return
        }
    }

    @Test("historyCoverage searches transaction history and reports coverage")
    func historyCoverageSearchesTransactionHistory() async throws {
        let rpc = try makeMockedRPC()

        MockURLProtocol.setHandler { _, _ in (200, jsonRPCResponse(#"{"context":{"slot":9},"value":[null]}"#)) }
        #expect(try await rpc.historyCoverage(for: testSignature) == .unavailable)
        let body = try #require(MockURLProtocol.lastBody)
        let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(payload["method"] as? String == "getSignatureStatuses")
        let params = try #require(payload["params"] as? [Any])
        let options = try #require(params.last as? [String: Any])
        #expect(options["searchTransactionHistory"] as? Bool == true)

        MockURLProtocol.setHandler { _, _ in
            (200, jsonRPCResponse(#"{"context":{"slot":9},"value":[{"slot":2,"confirmationStatus":"finalized","err":null}]}"#))
        }
        #expect(try await rpc.historyCoverage(for: testSignature) == .found(.confirmed))

        MockURLProtocol.setHandler { _, _ in (500, Data("server error".utf8)) }
        await #expect(throws: DevnetRPCError.transportFailed("unexpected HTTP status 500")) {
            _ = try await rpc.historyCoverage(for: testSignature)
        }
    }

    @Test("Simulation submits a transaction envelope with empty signature slots")
    func simulationSendsATransactionEnvelope() async throws {
        let rpc = try makeMockedRPC()
        MockURLProtocol.setHandler { _, _ in (200, jsonRPCResponse(#"{"value":{"err":null}}"#)) }
        let message = Data([2, 0, 0])
        _ = try await rpc.simulate(message)

        let body = try #require(MockURLProtocol.lastBody)
        let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let params = try #require(payload["params"] as? [Any])
        let encoded = try #require(params.first as? String)
        let options = try #require(params.last as? [String: Any])
        #expect(Data(base64Encoded: encoded) == Data([2]) + Data(repeating: 0, count: 128) + message)
        #expect(options["encoding"] as? String == "base64")
        #expect(options["sigVerify"] as? Bool == false)
    }

    @Test("A missing simulation outcome cannot be accepted as successful")
    func simulationRequiresAnExplicitOutcome() async throws {
        let rpc = try makeMockedRPC()
        MockURLProtocol.setHandler { _, _ in (200, jsonRPCResponse(#"{"value":{}}"#)) }

        await #expect(throws: DevnetRPCError.malformedResponse("simulateTransaction value has no err field")) {
            _ = try await rpc.simulate(Data([1, 0, 0]))
        }
    }
}

extension DevnetRPCTests {
    @Test("Execution metadata supplies the actual fee only when available")
    func executionFee() async throws {
        let rpc = try makeMockedRPC()
        MockURLProtocol.setHandler { _, body in
            let data = try #require(body)
            let request = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(request["method"] as? String == "getTransaction")
            return (200, jsonRPCResponse(#"{"meta":{"fee":5100}}"#))
        }
        #expect(try await rpc.executionFee(for: testSignature) == 5_100)
        MockURLProtocol.setHandler { _, _ in (200, jsonRPCResponse(#"{"meta":null}"#)) }
        #expect(try await rpc.executionFee(for: testSignature) == nil)
    }
}
