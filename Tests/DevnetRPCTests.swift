import Foundation
import Testing
import WalletCore
import os
@testable import SolTempo

/// URLProtocol double that intercepts DevnetRPC traffic and serves canned
/// JSON-RPC responses, keeping the transport tests offline-deterministic.
private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    /// The handler runs only after being read from the shared lock; request
    /// bodies and handlers are value or Sendable types.
    private struct State: @unchecked Sendable {
        var handler: (@Sendable (URLRequest, Data?) throws -> (Int, Data))?
        var lastRequest: URLRequest?
        var lastBody: Data?
    }

    private static let state = OSAllocatedUnfairLock(initialState: State())

    static func setHandler(_ handler: (@Sendable (URLRequest, Data?) throws -> (Int, Data))?) {
        state.withLock { $0.handler = handler }
    }

    static var lastRequest: URLRequest? {
        state.withLock { $0.lastRequest }
    }

    static var lastBody: Data? {
        state.withLock { $0.lastBody }
    }

    static func reset() {
        state.withLock { $0 = State() }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    /// Reads the request body, whether URLSession delivered it inline or as a stream.
    private static func readBody(_ request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var bytes = Data()
        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read <= 0 { break }
            bytes.append(buffer, count: read)
        }
        return bytes
    }

    override func startLoading() {
        let body = Self.readBody(request)
        let handler = Self.state.withLock { slot -> (@Sendable (URLRequest, Data?) throws -> (Int, Data))? in
            slot.lastRequest = request
            slot.lastBody = body
            return slot.handler
        }
        do {
            let (statusCode, data) = try handler?(request, body) ?? (200, Data("{}".utf8))
            let response = HTTPURLResponse(
                url: request.url ?? URL(string: "https://api.devnet.solana.com")!,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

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
            (200, jsonRPCResponse(#"{"context":{"slot":3},"value":[{"slot":3,"err":{"InstructionError":[0,{"Custom":1}]}}]}"#))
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
        #expect(try await rpc.historyCoverage(for: testSignature) == .covered)
        let body = try #require(MockURLProtocol.lastBody)
        let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(payload["method"] as? String == "getSignatureStatuses")
        let params = try #require(payload["params"] as? [Any])
        let options = try #require(params.last as? [String: Any])
        #expect(options["searchTransactionHistory"] as? Bool == true)

        MockURLProtocol.setHandler { _, _ in (500, Data("server error".utf8)) }
        await #expect(throws: DevnetRPCError.transportFailed("unexpected HTTP status 500")) {
            _ = try await rpc.historyCoverage(for: testSignature)
        }
    }
}
