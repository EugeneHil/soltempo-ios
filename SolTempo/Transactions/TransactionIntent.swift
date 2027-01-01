import Foundation
import WalletCore

/// The reviewed operation a quote binds to. The amount arrives as a decimal
/// SOL string and parses exactly into integer lamports.
struct TransactionIntent: Sendable, Equatable, Hashable, Codable {
    /// Native staking operations the v1 app supports.
    enum Action: String, Sendable, Equatable, Codable, CaseIterable {
        /// Fund and initialize a new stake account from the wallet.
        case createStake = "Create stake account"
        case delegateStake = "Delegate stake"
        case deactivateStake = "Deactivate stake"
        case withdrawStake = "Withdraw stake"
    }

    let action: Action
    /// The reviewed amount in integer lamports: the funding for a create, the
    /// stakeable balance for a delegation, the staked amount for a
    /// deactivation and the whole account balance for a withdrawal.
    let amountLamports: UInt64
    /// The wallet paying and signing the operation (payer, staker or
    /// withdrawer).
    let source: WalletAddress
    /// The reviewed target: the new stake account address for a create, the
    /// stake account for a delegation or deactivation, and the owner's own
    /// wallet for a withdrawal.
    let destination: WalletAddress
    /// The stake account when it is distinct from `destination` — set for
    /// withdrawals, where the destination is the receiving wallet.
    let stakeAccount: WalletAddress?
    /// The vote account receiving the delegation.
    let voteAccount: WalletAddress?
    /// Network reserve observed when preparing a creation or delegation.
    let rentReserveLamports: UInt64?

    /// Builds the intent from an exact lamport amount.
    init(
        action: Action,
        amountLamports: UInt64,
        source: WalletAddress,
        destination: WalletAddress,
        stakeAccount: WalletAddress? = nil,
        voteAccount: WalletAddress? = nil,
        rentReserveLamports: UInt64? = nil
    ) {
        self.action = action
        self.amountLamports = amountLamports
        self.source = source
        self.destination = destination
        self.stakeAccount = stakeAccount
        self.voteAccount = voteAccount
        self.rentReserveLamports = rentReserveLamports
    }

    /// Builds the intent, parsing the decimal SOL amount exactly.
    init(
        action: Action,
        amountSOL: String,
        source: WalletAddress,
        destination: WalletAddress,
        stakeAccount: WalletAddress? = nil,
        voteAccount: WalletAddress? = nil
    ) throws {
        self.init(
            action: action,
            amountLamports: try lamports(fromSOL: amountSOL),
            source: source,
            destination: destination,
            stakeAccount: stakeAccount,
            voteAccount: voteAccount
        )
    }

    /// Only creation and withdrawal encode a lamport amount in the instruction.
    /// The rent reserve and observed stake are review metadata across journal versions.
    var submissionKey: TransactionIntent {
        let encodesAmount = action == .createStake || action == .withdrawStake
        return TransactionIntent(
            action: action,
            amountLamports: encodesAmount ? amountLamports : 0,
            source: source,
            destination: destination,
            stakeAccount: stakeAccount,
            voteAccount: voteAccount
        )
    }

    /// The stake account the intent addresses: the explicit stake account for
    /// withdrawals, otherwise the destination (the new or addressed account).
    var stakeAccountAddress: WalletAddress? {
        stakeAccount ?? (action == .withdrawStake ? nil : destination)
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
/// digits, ASCII digits only, no sign, no exponent, and a UInt64 lamport bound.
func lamports(fromSOL value: String) throws -> UInt64 {
    let trimmed = value.trimmingCharacters(in: .whitespaces)
    let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
    guard trimmed.isEmpty == false, parts.count <= 2 else {
        throw SOLAmountError.malformed(value)
    }
    let integerPart = parts[0]
    let fractionPart = parts.count == 2 ? parts[1] : Substring()
    func asciiDigits(_ text: Substring) -> Bool {
        text.allSatisfy { $0 >= "0" && $0 <= "9" }
    }
    guard asciiDigits(integerPart) || (integerPart.isEmpty && !fractionPart.isEmpty) else {
        throw SOLAmountError.malformed(value)
    }
    guard asciiDigits(fractionPart) || (fractionPart.isEmpty && !integerPart.isEmpty) else {
        throw SOLAmountError.malformed(value)
    }
    guard fractionPart.count <= 9 else {
        throw SOLAmountError.tooManyDecimals(value)
    }
    guard let whole = UInt64(integerPart) else {
        throw SOLAmountError.overflow(value)
    }
    let scaled = whole.multipliedReportingOverflow(by: 1_000_000_000)
    guard scaled.overflow == false else {
        throw SOLAmountError.overflow(value)
    }
    let fractionDigits = Array(fractionPart)
    let trailingZeros = String(repeating: "0", count: 9 - fractionDigits.count)
    let fraction = UInt64(fractionDigits.isEmpty ? "0" : String(fractionDigits) + trailingZeros) ?? 0
    let total = scaled.partialValue.addingReportingOverflow(fraction)
    guard total.overflow == false else {
        throw SOLAmountError.overflow(value)
    }
    return total.partialValue
}

/// Formats integer lamports as an exact decimal SOL string.
func decimalSOL(_ lamports: UInt64) -> String {
    let whole = lamports / 1_000_000_000
    let fraction = lamports % 1_000_000_000
    guard fraction > 0 else { return "\(whole)" }
    var digits = String(fraction)
    digits = String(repeating: "0", count: 9 - digits.count) + digits
    while digits.hasSuffix("0") { digits.removeLast() }
    return "\(whole).\(digits)"
}
