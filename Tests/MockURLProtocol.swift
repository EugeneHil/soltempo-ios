import Foundation
import os

/// URLProtocol double that intercepts DevnetRPC traffic and serves canned
/// responses, keeping transport tests offline-deterministic. Shared by every
/// transport test file.
final class MockURLProtocol: URLProtocol, @unchecked Sendable {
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
