import Foundation
import WalletCore

/// A reviewed operation bound to one precise message: what would be sent, what
/// it costs, which balance pays, and until when the bound blockhash stays
/// valid. Editing the operation requires a fresh quote and a fresh review.
struct TransactionQuote: Sendable, Equatable {
    let intent: TransactionIntent
    /// The exact message fee in lamports.
    let feeLamports: UInt64
    /// The source balance observed while quoting.
    let balanceLamports: UInt64
    /// The blockhash bound into the message.
    let recentBlockhash: String
    /// The last block height that accepts the bound blockhash.
    let lastValidBlockHeight: UInt64
    /// The exact message bytes the fee and simulation were checked against.
    let messageData: Data

    /// True when the observed chain height crossed the validity bound.
    func isExpired(atHeight height: UInt64) -> Bool {
        false
    }
}

/// Quote-path failures. Approval stays disabled until a fresh quote passes.
enum QuoteError: Error, Equatable {
    /// The intent's SOL amount failed exact parsing.
    case amountInvalid(SOLAmountError)
    /// The endpoint serves a different cluster.
    case clusterMismatch(observed: String)
    /// The endpoint cannot price the exact message.
    case feeUnavailable
    /// The amount plus fee exceeds the observed balance.
    case insufficientFunds(needed: UInt64, available: UInt64)
    /// Simulation rejected the message.
    case simulationFailed(String)
    /// The blockhash can no longer land; the quote must be refreshed.
    case expiredBlockhash
    case rpcFailed(String)
}

/// Assembles the message bytes a quote binds to. Red skeleton: the deterministic
/// assembly lands with the green commit; real stake instruction serialization
/// arrives with the native stake task and replaces the payload format.
enum StakeMessageAssembler {
    static func assemble(intent: TransactionIntent, recentBlockhash: String) -> Data {
        Data()
    }
}

/// Builds review quotes from Devnet state. The signer is injected only to keep
/// the custody boundary explicit: quoting never signs, and tests assert zero
/// signing requests. Red skeleton: `quote` fails without building a quote.
actor TransactionQuoter {
    private let rpc: any DevnetRPCSending
    private let wallet: any WalletSigning

    init(rpc: any DevnetRPCSending, wallet: any WalletSigning) {
        self.rpc = rpc
        self.wallet = wallet
    }

    /// Reviews an intent against Devnet: cluster identity, balance, exact
    /// message fee, simulation and blockhash freshness.
    func quote(_ intent: TransactionIntent) async throws -> TransactionQuote {
        throw QuoteError.rpcFailed("red skeleton")
    }
}
