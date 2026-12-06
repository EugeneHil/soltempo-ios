import Foundation
import WalletCore

/// The Solana system program.
enum SystemProgram {
    static let programId = "11111111111111111111111111111111"
}

/// One account of a serialized instruction with its native roles: writable
/// accounts change state, signer accounts must have signed the message.
struct StakeInstructionAccount: Sendable, Equatable {
    let address: WalletAddress
    let writable: Bool
    let signer: Bool

    init(address: WalletAddress, writable: Bool, signer: Bool) {
        self.address = address
        self.writable = writable
        self.signer = signer
    }
}

/// One serialized native instruction: its program, exact data bytes and the
/// ordered account roles.
struct StakeInstruction: Sendable, Equatable {
    let programId: WalletAddress
    let data: Data
    let accounts: [StakeInstructionAccount]
}

/// Failures while composing stake review intents. Each carries the exact
/// amounts so the review can explain the specific blocker.
enum StakeIntentError: Error, Equatable {
    /// Create funding is below the stake account's rent-exempt reserve.
    case insufficientRentReserve(needed: UInt64, offered: UInt64)
    /// The stakeable balance is below the native minimum delegation.
    case belowMinimumDelegation(minimum: UInt64, offered: UInt64)
    /// A delegation was requested without a vote account.
    case missingVoteAccount
    /// Deactivation was requested for an account with no delegation.
    case missingDelegation
}

/// Builds native stake program instructions and the review intents that bind
/// them. Skeleton slice: the serialization and intent builders are inert
/// until the instruction slice implementation lands.
enum StakeInstructions {
    /// The serialized stake state occupies exactly this many bytes on chain.
    static let stakeAccountSpace: UInt64 = 200
    /// The canonical rent-exempt reserve recorded in stake account metadata.
    static let rentExemptReserveLamports: UInt64 = 2_282_880
    /// The native minimum delegation enforced by the stake program.
    static let minimumDelegationLamports: UInt64 = 1_000_000_000

    // MARK: Native instruction serialization (inert skeleton)

    static func createAccount(payer: WalletAddress, newAccount: WalletAddress, lamports: UInt64) -> StakeInstruction {
        StakeInstruction(programId: WalletAddress(SystemProgram.programId), data: Data(), accounts: [])
    }

    static func initialize(newAccount: WalletAddress, staker: WalletAddress, withdrawer: WalletAddress) -> StakeInstruction {
        StakeInstruction(programId: WalletAddress(StakeProgram.programId), data: Data(), accounts: [])
    }

    static func delegate(stake: WalletAddress, vote: WalletAddress, staker: WalletAddress) -> StakeInstruction {
        StakeInstruction(programId: WalletAddress(StakeProgram.programId), data: Data(), accounts: [])
    }

    static func deactivate(stake: WalletAddress, staker: WalletAddress) -> StakeInstruction {
        StakeInstruction(programId: WalletAddress(StakeProgram.programId), data: Data(), accounts: [])
    }

    static func withdraw(stake: WalletAddress, recipient: WalletAddress, withdrawer: WalletAddress, lamports: UInt64) -> StakeInstruction {
        StakeInstruction(programId: WalletAddress(StakeProgram.programId), data: Data(), accounts: [])
    }

    // MARK: Review intents (inert skeleton)

    /// The review intent for one policy-gated position action.
    static func makeIntent(
        for action: StakeActionKind,
        position: StakePosition,
        voter: WalletAddress? = nil
    ) throws -> TransactionIntent {
        TransactionIntent(action: .delegateStake, amountLamports: 0, source: position.staker, destination: position.address)
    }

    /// A create intent with its fresh transient signer: the caller signs the
    /// reviewed message with both the wallet and this staged key, and the
    /// journal preserves the transient address as the intent destination.
    static func makeCreateIntent(
        payer: WalletAddress,
        fundingSOL: String,
        entropy: any EntropySource = SystemEntropySource()
    ) throws -> (intent: TransactionIntent, transientSigner: SigningKey) {
        let signer = try SigningKey(rawRepresentation: Data(repeating: 7, count: 32))
        let intent = try TransactionIntent(
            action: .createStake,
            amountSOL: fundingSOL,
            source: payer,
            destination: signer.address
        )
        return (intent, signer)
    }
}
