import Foundation
import WalletCore

/// The reviewed operation a quote binds to. The amount arrives as a decimal
/// SOL string and parses exactly into integer lamports.
struct TransactionIntent: Sendable, Equatable {
    /// Native staking operations the v1 app supports.
    enum Action: String, Sendable, Equatable, CaseIterable {
        case delegateStake = "Delegate stake"
        case deactivateStake = "Deactivate stake"
        case withdrawStake = "Withdraw stake"
    }

    let action: Action
    /// The reviewed amount in integer lamports.
    let amountLamports: UInt64
    /// The wallet paying and signing the operation.
    let source: WalletAddress
    /// The receiving account: the owner's wallet for withdrawals, the stake
    /// account's validator-facing side for delegation.
    let destination: WalletAddress

    /// Builds the intent, parsing the decimal SOL amount exactly.
    init(action: Action, amountSOL: String, source: WalletAddress, destination: WalletAddress) throws {
        self.action = action
        self.amountLamports = try lamports(fromSOL: amountSOL)
        self.source = source
        self.destination = destination
    }
}

/// Exact-decimal SOL parsing failures.
enum SOLAmountError: Error, Equatable {
    /// The value is not a plain decimal SOL amount.
    case malformed(String)
    /// The value carries more than nine fractional digits.
    case tooManyDecimals(String)
    /// The value exceeds the UInt64 lamport bound.
    case overflow(String)
}

/// Parses a decimal SOL amount into integer lamports: at most nine fractional
/// digits, no sign, no exponent, and a UInt64 lamport bound. Red skeleton: the
/// exact parse lands with the green commit.
func lamports(fromSOL value: String) throws -> UInt64 {
    throw SOLAmountError.malformed(value)
}
