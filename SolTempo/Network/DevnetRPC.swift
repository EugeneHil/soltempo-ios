import CoreFoundation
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

/// Stake account state the simulated transaction must produce before approval.
enum StakeSimulationCheck: Sendable, Equatable {
    case fullWithdrawal(WalletAddress)
    case stakeAmount(WalletAddress, UInt64)

    var address: WalletAddress {
        switch self {
        case .fullWithdrawal(let address), .stakeAmount(let address, _): address
        }
    }
}

struct ValidatorDetails: Sendable, Equatable {
    let identity: WalletAddress
    let name: String?
    let commission: UInt64
    let lastVoteSlot: UInt64
}

/// Devnet JSON-RPC surface the quote path depends on. Implementations use the
/// confirmed commitment consistently.
protocol DevnetRPCSending: Sendable {
    /// The cluster's genesis hash, the identity a pinned endpoint must match.
    func genesisHash() async throws -> String
    func validatorDetails(for vote: WalletAddress) async throws -> ValidatorDetails
    /// The lamport balance of an address.
    func balance(of address: WalletAddress) async throws -> UInt64
    /// The latest confirmed blockhash and the last block height that accepts it.
    func latestBlockhash() async throws -> (blockhash: String, lastValidBlockHeight: UInt64)
    /// The exact fee for a serialized message, or nil when unavailable.
    func feeForMessage(_ message: Data) async throws -> UInt64?
    /// Simulates a serialized message and reports failure without submitting.
    func simulate(_ message: Data, checking check: StakeSimulationCheck?) async throws -> SimulatedTransaction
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

    func validatorDetails(for vote: WalletAddress) async throws -> ValidatorDetails {
        let method = "getVoteAccounts"
        let result = try await callRPC(method: method, params: [
            ["commitment": "confirmed", "votePubkey": vote.value],
        ])
        guard let accounts = result as? [String: Any],
              let current = accounts["current"] as? [[String: Any]],
              let entry = current.first(where: { $0["votePubkey"] as? String == vote.value }),
              let node = entry["nodePubkey"] as? String, Base58.decode(node)?.count == 32 else {
            throw QuoteError.incompleteIntent("Select a current Devnet validator vote account.")
        }
        let commission = try scalarValue(from: entry, field: "commission", method: method)
        guard commission <= 100 else {
            throw DevnetRPCError.malformedResponse("Invalid validator commission")
        }
        let slot = try scalarValue(from: entry, field: "lastVote", method: method)
        let name = try? await validatorName(identity: node)
        return ValidatorDetails(identity: WalletAddress(node), name: name, commission: commission, lastVoteSlot: slot)
    }

    private func validatorName(identity: String) async throws -> String? {
        let filters: [[String: Any]] = [
            ["memcmp": ["offset": 1, "bytes": "Va1idator1nfo111111111111111111111111111111"]],
            ["memcmp": ["offset": 34, "bytes": identity]],
        ]
        let result = try await callRPC(method: "getProgramAccounts", params: [
            "Config1111111111111111111111111111111111111",
            ["commitment": "confirmed", "encoding": "jsonParsed", "filters": filters],
        ])
        guard let entries = result as? [[String: Any]] else { return nil }
        for entry in entries {
            guard let account = entry["account"] as? [String: Any],
                  let data = account["data"] as? [String: Any],
                  let parsed = data["parsed"] as? [String: Any],
                  parsed["type"] as? String == "validatorInfo",
                  let info = parsed["info"] as? [String: Any],
                  let keys = info["keys"] as? [[String: Any]],
                  keys.contains(where: { $0["pubkey"] as? String == identity && $0["signer"] as? Bool == true }),
                  let config = info["configData"] as? [String: Any],
                  let name = config["name"] as? String else { continue }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return String(trimmed.prefix(80)) }
        }
        return nil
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

    func fullWithdrawalFailure(for intent: TransactionIntent) async throws -> String? {
        guard intent.action == .withdrawStake, let stakeAccount = intent.stakeAccount else {
            throw QuoteError.incompleteIntent("A full withdrawal needs its stake account.")
        }
        let blockhash = try await latestBlockhash()
        let message = try StakeMessageAssembler.assemble(intent: intent, recentBlockhash: blockhash.blockhash)
        let simulation = try await simulate(message, checking: .fullWithdrawal(stakeAccount))
        guard simulation.failed else { return nil }
        let reason = simulation.errorMessage ?? "The transaction failed."
        return "Devnet did not confirm the full withdrawal. \(reason)"
    }

    func simulate(
        _ message: Data,
        checking check: StakeSimulationCheck? = nil
    ) async throws -> SimulatedTransaction {
        guard let count = message.first, count > 0, count < 128 else {
            throw DevnetRPCError.malformedResponse("Invalid legacy message signature count")
        }
        let transaction = Data([count]) + Data(repeating: 0, count: Int(count) * 64) + message
        var options: [String: Any] = ["encoding": "base64", "sigVerify": false, "commitment": "confirmed"]
        if let check {
            options["accounts"] = ["addresses": [check.address.value], "encoding": "base64"] as [String: Any]
        }
        let result = try await callRPC(
            method: "simulateTransaction",
            params: [transaction.base64EncodedString(), options]
        )
        guard let dict = result as? [String: Any], let value = dict["value"] as? [String: Any] else {
            throw DevnetRPCError.malformedResponse("simulateTransaction result has no value object")
        }
        guard let err = value["err"] else {
            throw DevnetRPCError.malformedResponse("simulateTransaction value has no err field")
        }
        if !(err is NSNull) {
            return SimulatedTransaction(failed: true, errorMessage: String(describing: err))
        }
        let success = SimulatedTransaction(failed: false, errorMessage: nil)
        guard let check else { return success }
        guard let accounts = value["accounts"] as? [Any], accounts.count == 1, let returned = accounts.first else {
            throw DevnetRPCError.malformedResponse("simulateTransaction did not return the requested account")
        }
        switch check {
        case .fullWithdrawal:
            if returned is NSNull { return success }
            guard let account = returned as? [String: Any], let lamports = account["lamports"] as? NSNumber,
                  CFGetTypeID(lamports) != CFBooleanGetTypeID(),
                  let balance = UInt64(lamports.stringValue) else {
                throw DevnetRPCError.malformedResponse("simulateTransaction account has no unsigned lamport balance")
            }
            return balance == 0 ? success : SimulatedTransaction(
                failed: true,
                errorMessage: "The stake balance changed. Refresh to check the full withdrawal again."
            )
        case .stakeAmount(let address, let expected):
            guard let account = returned as? [String: Any],
                  let fields = account["data"] as? [String], fields.count == 2, fields[1] == "base64",
                  let data = Data(base64Encoded: fields[0]) else {
                throw DevnetRPCError.malformedResponse("simulateTransaction did not return the stake account data")
            }
            let position = try StakeAccountDecoder.decode(address: address, data: data, observedEpoch: 0, observedSlot: nil)
            return position?.delegation?.stakeLamports == expected ? success : SimulatedTransaction(
                failed: true,
                errorMessage: "The staked amount changed. Refresh and review the operation again."
            )
        }
    }

    func currentBlockHeight() async throws -> UInt64 {
        let result = try await callRPC(method: "getBlockHeight", params: [])
        return try scalarValue(from: result, field: nil, method: "getBlockHeight")
    }

    // MARK: Submission (TransactionSending)

    /// Submits a signed, serialized transaction. The cluster's response
    /// signature equals the transaction's own signature field, which the
    /// coordinator journaled before sending.
    func send(_ transaction: Data) async throws {
        let result = try await callRPC(
            method: "sendTransaction",
            params: [transaction.base64EncodedString(), ["encoding": "base64"]]
        )
        guard result is String else {
            throw DevnetRPCError.malformedResponse("sendTransaction result is not a signature string")
        }
    }

    /// The recent confirmed outcome of the journaled signature.
    func status(of signature: Signature) async throws -> SignatureStatus {
        try await signatureStatus(of: signature, searchHistory: false)
    }

    /// A match gives an outcome. A null result from Devnet's public RPC
    /// does not establish that its history covers the validity window.
    func historyCoverage(for signature: Signature) async throws -> HistoryCoverage {
        let status = try await signatureStatus(of: signature, searchHistory: true)
        return status == .notFound ? .unavailable : .found(status)
    }

    private func signatureStatus(of signature: Signature, searchHistory: Bool) async throws -> SignatureStatus {
        let result = try await callRPC(
            method: "getSignatureStatuses",
            params: [[Base58.encode(signature.bytes)], ["searchTransactionHistory": searchHistory]]
        )
        guard let dict = result as? [String: Any], let value = dict["value"] as? [Any] else {
            throw DevnetRPCError.malformedResponse("getSignatureStatuses result has no value array")
        }
        guard let element = value.first else {
            throw DevnetRPCError.malformedResponse("getSignatureStatuses returned an empty status array")
        }
        if element is NSNull { return .notFound }
        guard let status = element as? [String: Any],
              let commitment = status["confirmationStatus"] as? String,
              let err = status["err"] else {
            throw DevnetRPCError.malformedResponse("getSignatureStatuses element is missing its confirmation status or error field")
        }
        switch commitment {
        case "processed":
            return .processed
        case "confirmed", "finalized":
            return err is NSNull ? .confirmed : .failed("\(err)")
        default:
            throw DevnetRPCError.malformedResponse("getSignatureStatuses returned an unknown confirmation status")
        }
    }

    // MARK: JSON-RPC plumbing

    /// Sends one JSON-RPC call to the pinned endpoint and unwraps `result`.\n    /// Internal so the stake fetching extension in a separate file can reuse the transport.
    func callRPC(method: String, params: [Any]) async throws -> Any {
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
    func scalarValue(from result: Any, field: String?, method: String) throws -> UInt64 {
        var candidate: Any? = result
        if let field {
            guard let dict = result as? [String: Any] else {
                throw DevnetRPCError.malformedResponse("\(method) result is not an object")
            }
            candidate = dict[field]
        }
        guard let number = candidate as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              let value = UInt64(number.stringValue) else {
            throw DevnetRPCError.malformedResponse("\(method) has no numeric \(field ?? "result")")
        }
        return value
    }
}

/// The Devnet client doubles as the submission transport: signing happens on
/// the device, and the coordinator journals before this sender ever runs.
extension DevnetRPC: TransactionSending {}

extension DevnetRPC {
    func executionFee(for signature: Signature) async throws -> UInt64? {
        let options: [String: Any] = ["commitment": "confirmed", "encoding": "json",
                                      "maxSupportedTransactionVersion": 0]
        let result = try await callRPC(method: "getTransaction", params: [Base58.encode(signature.bytes), options])
        guard let transaction = result as? [String: Any], let meta = transaction["meta"] as? [String: Any] else {
            return nil
        }
        return try? scalarValue(from: meta, field: "fee", method: "getTransaction")
    }
}
