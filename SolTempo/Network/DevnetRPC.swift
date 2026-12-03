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

/// The fixed Devnet JSON-RPC client. Red skeleton: the transport lands with the
/// green commit; the pinned identity constants are real.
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
        throw DevnetRPCError.rpcFailed("red skeleton")
    }

    func balance(of address: WalletAddress) async throws -> UInt64 {
        throw DevnetRPCError.rpcFailed("red skeleton")
    }

    func latestBlockhash() async throws -> (blockhash: String, lastValidBlockHeight: UInt64) {
        throw DevnetRPCError.rpcFailed("red skeleton")
    }

    func feeForMessage(_ message: Data) async throws -> UInt64? {
        throw DevnetRPCError.rpcFailed("red skeleton")
    }

    func simulate(_ message: Data) async throws -> SimulatedTransaction {
        throw DevnetRPCError.rpcFailed("red skeleton")
    }

    func currentBlockHeight() async throws -> UInt64 {
        throw DevnetRPCError.rpcFailed("red skeleton")
    }
}
