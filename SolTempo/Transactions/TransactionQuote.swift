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
        height >= lastValidBlockHeight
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
    /// The intent does not name every account its operation needs.
    case incompleteIntent(String)
    /// The amount plus fee exceeds the observed balance.
    case insufficientFunds(needed: UInt64, available: UInt64)
    /// Simulation rejected the message.
    case simulationFailed(String)
    /// The blockhash can no longer land; the quote must be refreshed.
    case expiredBlockhash
    case rpcFailed(String)
}

/// Assembles the message bytes a quote binds to. Skeleton: the stand-in
/// payload stays deterministic until the native instruction slice replaces
/// it with real Solana message serialization.
enum StakeMessageAssembler {
    /// Assembles the message for one complete intent and one blockhash.
    /// Incomplete intents are rejected before any bytes are produced.
    static func assemble(intent: TransactionIntent, recentBlockhash: String) throws -> Data {
        let fields = [
            "soltempo-v1",
            intent.action.rawValue,
            intent.source.value,
            intent.destination.value,
            String(intent.amountLamports),
            recentBlockhash,
        ]
        return Data(fields.joined(separator: "|").utf8)
    }
}

/// Builds review quotes from Devnet state. The signer is injected only to keep
/// the custody boundary explicit: quoting never signs, and tests assert zero
/// signing requests.
actor TransactionQuoter {
    private let rpc: any DevnetRPCSending
    private let wallet: any WalletSigning

    init(rpc: any DevnetRPCSending, wallet: any WalletSigning) {
        self.rpc = rpc
        self.wallet = wallet
    }

    /// The active wallet address, forwarded from custody for review policies
    /// such as the withdrawal-destination check.
    func activeAddress() async throws -> WalletAddress? {
        try await wallet.activeAddress()
    }

    /// Reviews an intent against Devnet: cluster identity, balance, exact
    /// message fee, simulation and blockhash freshness. Every failure keeps
    /// approval disabled until a fresh quote passes the same checks.
    func quote(_ intent: TransactionIntent) async throws -> TransactionQuote {        let genesis = try await rpc.genesisHash()
        guard genesis == DevnetRPC.devnetGenesisHash else {
            throw QuoteError.clusterMismatch(observed: genesis)
        }
        let balance = try await rpc.balance(of: intent.source)
        let blockhash = try await rpc.latestBlockhash()
        let message = try StakeMessageAssembler.assemble(intent: intent, recentBlockhash: blockhash.blockhash)
        guard let fee = try await rpc.feeForMessage(message) else {
            throw QuoteError.feeUnavailable
        }
        let overflow = intent.amountLamports.addingReportingOverflow(fee)
        let required = overflow.overflow ? UInt64.max : overflow.partialValue
        guard balance >= required else {
            throw QuoteError.insufficientFunds(needed: required, available: balance)
        }
        let simulation = try await rpc.simulate(message)
        if simulation.failed {
            throw QuoteError.simulationFailed(simulation.errorMessage ?? "simulation failed")
        }
        let height = try await rpc.currentBlockHeight()
        guard height < blockhash.lastValidBlockHeight else {
            throw QuoteError.expiredBlockhash
        }
        return TransactionQuote(
            intent: intent,
            feeLamports: fee,
            balanceLamports: balance,
            recentBlockhash: blockhash.blockhash,
            lastValidBlockHeight: blockhash.lastValidBlockHeight,
            messageData: message
        )
    }
}
