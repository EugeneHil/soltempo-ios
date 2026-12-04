import Foundation
import WalletCore

/// The reviewed operation a quote binds to. The amount arrives as a decimal
/// SOL string and parses exactly into integer lamports.
struct TransactionIntent: Sendable, Equatable, Hashable, Codable {
    /// Native staking operations the v1 app supports.
    enum Action: String, Sendable, Equatable, Codable, CaseIterable {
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
