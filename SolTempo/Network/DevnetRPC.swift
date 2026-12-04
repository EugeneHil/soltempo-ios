import Foundation
import WalletCore

/// One simulated transaction outcome. A failed simulation must never reach
/// approval.
struct SimulatedTransaction: Sendable, Equatable {
    let failed: Bool
    /// The program-level failure text when `failed` is true.
    let errorMessage: String?

    init(failed: Bool, errorMessage: String?) {
        self.failed = failed
        self.errorMessage = errorMessage
    }
}

/// Devnet JSON-RPC surface the quote path depends on. Implementations use the
/// confirmed commitment consistently.
protocol DevnetRPCSending: Sendable {
    /// The cluster's genesis hash, the identity a pinned endpoint must match.
    func genesisHash() async throws -> String
    /// The lamport balance of an address.
    func balance(of address: WalletAddress) async throws -> UInt64
    /// The latest confirmed blockhash and the last block height that accepts it.
    func latestBlockhash() async throws -> (blockhash: String, lastValidBlockHeight: UInt64)
    /// The exact fee for a serialized message, or nil when unavailable.
    func feeForMessage(_ message: Data) async throws -> UInt64?
    /// Simulates a serialized message and reports failure without submitting.
    func simulate(_ message: Data) async throws -> SimulatedTransaction
    /// The current observed block height.
    func currentBlockHeight() async throws -> UInt64
}

/// Failures surfaced by the Devnet JSON-RPC transport.
enum DevnetRPCError: Error, Equatable {
    case transportFailed(String)
    case rpcFailed(String)
    case malformedResponse(String)
    /// The endpoint's genesis does not match the pinned Devnet identity.
    case clusterMismatch(observed: String)
}

/// The fixed Devnet JSON-RPC client. All reads use the confirmed commitment;
/// the endpoint is pinned and every live session starts with the genesis check.
struct DevnetRPC: DevnetRPCSending {
    /// The fixed HTTPS Devnet endpoint.
    static let endpoint = URL(string: "https://api.devnet.solana.com")!
    /// Devnet's genesis hash, verified live against the endpoint on 2026-12-03.
    /// A different value means the endpoint does not serve Devnet and its state
    /// must not be trusted or signed against.
    static let devnetGenesisHash = "EtWTRABZaYq6iMfeYKouRu166VU2xqa1wcaWoxPkrZBG"

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func genesisHash() async throws -> String {
        let result = try await callRPC(method: "getGenesisHash", params: [])
        guard let hash = result as? String else {
            throw DevnetRPCError.malformedResponse("getGenesisHash result is not a string")
        }
        return hash
    }

    func balance(of address: WalletAddress) async throws -> UInt64 {
        let result = try await callRPC(method: "getBalance", params: [address.value, ["commitment": "confirmed"]])
        return try scalarValue(from: result, field: "value", method: "getBalance")
    }

    func latestBlockhash() async throws -> (blockhash: String, lastValidBlockHeight: UInt64) {
        let result = try await callRPC(method: "getLatestBlockhash", params: [["commitment": "confirmed"]])
        guard let dict = result as? [String: Any], let value = dict["value"] as? [String: Any] else {
            throw DevnetRPCError.malformedResponse("getLatestBlockhash result has no value object")
        }
        guard let blockhash = value["blockhash"] as? String else {
            throw DevnetRPCError.malformedResponse("getLatestBlockhash value has no blockhash")
        }
        guard let height = (value["lastValidBlockHeight"] as? NSNumber)?.uint64Value else {
            throw DevnetRPCError.malformedResponse("getLatestBlockhash value has no lastValidBlockHeight")
        }
        return (blockhash, height)
    }

    func feeForMessage(_ message: Data) async throws -> UInt64? {
        let result = try await callRPC(
            method: "getFeeForMessage",
            params: [message.base64EncodedString(), ["commitment": "confirmed"]]
        )
        guard let dict = result as? [String: Any] else {
            throw DevnetRPCError.malformedResponse("getFeeForMessage result is not an object")
        }
        let value = dict["value"]
        if value == nil || value is NSNull {
            return nil
        }
        return (value as? NSNumber)?.uint64Value
    }

    func simulate(_ message: Data) async throws -> SimulatedTransaction {
        let result = try await callRPC(
            method: "simulateTransaction",
            params: [message.base64EncodedString(), ["sigVerify": false, "commitment": "confirmed"]]
        )
        guard let dict = result as? [String: Any], let value = dict["value"] as? [String: Any] else {
            throw DevnetRPCError.malformedResponse("simulateTransaction result has no value object")
        }
        let err = value["err"]
        if err == nil || err is NSNull {
            return SimulatedTransaction(failed: false, errorMessage: nil)
        }
        return SimulatedTransaction(failed: true, errorMessage: "\(err.map(String.init(describing:)) ?? "failed")")
    }

    func currentBlockHeight() async throws -> UInt64 {
        let result = try await callRPC(method: "getBlockHeight", params: [])
        return try scalarValue(from: result, field: nil, method: "getBlockHeight")
    }

    // MARK: Submission (TransactionSending)

    func send(_ message: Data) async throws {
        throw DevnetRPCError.rpcFailed("red skeleton")
    }

    func status(of signature: Signature) async throws -> SignatureStatus {
        throw DevnetRPCError.rpcFailed("red skeleton")
    }

    func historyCoverage(for signature: Signature) async throws -> HistoryCoverage {
        throw DevnetRPCError.rpcFailed("red skeleton")
    }

    // MARK: JSON-RPC plumbing

    /// Sends one JSON-RPC call to the pinned endpoint and unwraps `result`.
    private func callRPC(method: String, params: [Any]) async throws -> Any {
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw DevnetRPCError.transportFailed("\(error)")
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw DevnetRPCError.transportFailed("unexpected HTTP status \(status)")
        }
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw DevnetRPCError.malformedResponse("response body is not JSON")
        }
        guard let dict = object as? [String: Any] else {
            throw DevnetRPCError.malformedResponse("response body is not an object")
        }
        if let error = dict["error"] {
            throw DevnetRPCError.rpcFailed("\(error)")
        }
        guard let result = dict["result"] else {
            throw DevnetRPCError.malformedResponse("response has no result")
        }
        return result
    }

    /// Extracts an unsigned-integer field from a JSON-RPC result object, or the
    /// result itself when `field` is nil.
    private func scalarValue(from result: Any, field: String?, method: String) throws -> UInt64 {
        var candidate: Any? = result
        if let field {
            guard let dict = result as? [String: Any] else {
                throw DevnetRPCError.malformedResponse("\(method) result is not an object")
            }
            candidate = dict[field]
        }
        guard let number = candidate as? NSNumber else {
            throw DevnetRPCError.malformedResponse("\(method) has no numeric \(field ?? "result")")
        }
        return number.uint64Value
    }
}

/// The Devnet client doubles as the submission transport: signing happens on
/// the device, and the coordinator journals before this sender ever runs.
extension DevnetRPC: TransactionSending {}
