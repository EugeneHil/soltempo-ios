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

    var message: String {
        switch self {
        case .insufficientRentReserve(let needed, let offered):
            "Insufficient funding: a stake account needs at least \(needed) lamports of rent-exempt reserve; the entry covers \(offered)."
        case .belowMinimumDelegation(let minimum, let offered):
            "Below the native minimum delegation: \(minimum) lamports are required; this position stakes \(offered)."
        case .missingVoteAccount:
            "Enter the validator's vote account address to delegate."
        case .missingDelegation:
            "This account was never delegated, so there is nothing to deactivate."
        }
    }
}

/// Builds native stake program instructions and the review intents that bind
/// them. The wire layouts follow the live BPF stake program (audited core
/// port, live on all clusters): bincode u32 discriminants Initialize = 0,
/// DelegateStake = 2, Withdraw = 4, Deactivate = 5; system CreateAccount =
/// 0 with lamports, the 200-byte stake state space and the stake program as
/// owner; compact account metas without sysvars.
enum StakeInstructions {
    /// The serialized stake state occupies exactly this many bytes on chain.
    static let stakeAccountSpace: UInt64 = 200
    /// The canonical rent-exempt reserve recorded in stake account metadata.
    static let rentExemptReserveLamports: UInt64 = 2_282_880
    /// The native minimum delegation enforced by the stake program.
    static let minimumDelegationLamports: UInt64 = 1_000_000_000

    /// Raw 32-byte form of the public stake program address.
    private static let stakeProgramBytes: [UInt8] = [
        6, 161, 216, 23, 145, 55, 84, 42, 152, 52, 55, 189, 254, 42, 122, 178,
        85, 127, 83, 92, 138, 120, 114, 43, 104, 164, 157, 192, 0, 0, 0, 0,
    ]

    // MARK: Little-endian writers

    private static func u32(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    private static func u64(_ value: UInt64) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    private static func i64(_ value: Int64) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    /// Decodes an address into its raw 32-byte public key, or nil when the
    /// address is not base58.
    private static func pubkey(_ address: WalletAddress) -> Data? {
        Base58.decode(address.value)
    }

    // MARK: Native instruction serialization

    /// The native system program's CreateAccount instruction: variant 0, the
    /// funding lamports, the 200-byte stake state space and the stake program
    /// as the new account's owner. Both the payer and the new account sign.
    static func createAccount(payer: WalletAddress, newAccount: WalletAddress, lamports: UInt64) -> StakeInstruction {
        var data = u32(0)
        data.append(u64(lamports))
        data.append(u64(stakeAccountSpace))
        data.append(contentsOf: stakeProgramBytes)
        return StakeInstruction(
            programId: WalletAddress(SystemProgram.programId),
            data: data,
            accounts: [
                StakeInstructionAccount(address: payer, writable: true, signer: true),
                StakeInstructionAccount(address: newAccount, writable: true, signer: true),
            ]
        )
    }

    /// The native stake program's Initialize instruction: variant 0 with
    /// Authorized (staker, withdrawer) followed by an all-zero Lockup — the
    /// same layout the account decoder reads. The new stake account is the
    /// only account; its authority comes from having just been created by
    /// the paired CreateAccount that the transaction signs.
    static func initialize(newAccount: WalletAddress, staker: WalletAddress, withdrawer: WalletAddress) -> StakeInstruction {
        var data = u32(0)
        data.append(contentsOf: pubkey(staker) ?? Data())
        data.append(contentsOf: pubkey(withdrawer) ?? Data())
        data.append(i64(0))
        data.append(u64(0))
        data.append(contentsOf: [UInt8](repeating: 0, count: 32))
        return StakeInstruction(
            programId: WalletAddress(StakeProgram.programId),
            data: data,
            accounts: [
                StakeInstructionAccount(address: newAccount, writable: true, signer: false),
            ]
        )
    }

    /// The native DelegateStake instruction: variant 2. The stake account and
    /// vote account are state targets; the staker signs as a readonly
    /// authority account.
    static func delegate(stake: WalletAddress, vote: WalletAddress, staker: WalletAddress) -> StakeInstruction {
        StakeInstruction(
            programId: WalletAddress(StakeProgram.programId),
            data: u32(2),
            accounts: [
                StakeInstructionAccount(address: stake, writable: true, signer: false),
                StakeInstructionAccount(address: vote, writable: false, signer: false),
                StakeInstructionAccount(address: staker, writable: false, signer: true),
            ]
        )
    }

    /// The native Deactivate instruction: variant 5. The staker signs as a
    /// readonly authority account.
    static func deactivate(stake: WalletAddress, staker: WalletAddress) -> StakeInstruction {
        StakeInstruction(
            programId: WalletAddress(StakeProgram.programId),
            data: u32(5),
            accounts: [
                StakeInstructionAccount(address: stake, writable: true, signer: false),
                StakeInstructionAccount(address: staker, writable: false, signer: true),
            ]
        )
    }

    /// The native Withdraw instruction: variant 4 with the exact lamport
    /// amount (twelve bytes of data total). The recipient is writable; the
    /// withdrawer signs as a readonly authority account.
    static func withdraw(stake: WalletAddress, recipient: WalletAddress, withdrawer: WalletAddress, lamports: UInt64) -> StakeInstruction {
        StakeInstruction(
            programId: WalletAddress(StakeProgram.programId),
            data: u32(4) + u64(lamports),
            accounts: [
                StakeInstructionAccount(address: stake, writable: true, signer: false),
                StakeInstructionAccount(address: recipient, writable: true, signer: false),
                StakeInstructionAccount(address: withdrawer, writable: false, signer: true),
            ]
        )
    }

    // MARK: Review intents

    /// The review intent for one policy-gated position action. Delegation
    /// needs the selected vote account and a stakeable balance at or above
    /// the native minimum; deactivation carries the staked amount; a full
    /// withdrawal moves the account's whole observed balance.
    static func makeIntent(
        for action: StakeActionKind,
        position: StakePosition,
        voter: WalletAddress? = nil,
        currentRentExemptReserve: UInt64? = nil
    ) throws -> TransactionIntent {
        switch action {
        case .delegate:
            guard let voter else { throw StakeIntentError.missingVoteAccount }
            let reserve = currentRentExemptReserve
                ?? max(position.rentExemptReserveLamports, rentExemptReserveLamports)
            guard position.balanceLamports >= reserve else {
                throw StakeIntentError.insufficientRentReserve(needed: reserve, offered: position.balanceLamports)
            }
            let stakeable = position.balanceLamports - reserve
            guard stakeable >= minimumDelegationLamports else {
                throw StakeIntentError.belowMinimumDelegation(minimum: minimumDelegationLamports, offered: stakeable)
            }
            return TransactionIntent(
                action: .delegateStake,
                amountLamports: stakeable,
                source: position.staker,
                destination: position.address,
                voteAccount: voter
            )
        case .deactivate:
            guard let delegation = position.delegation else {
                throw StakeIntentError.missingDelegation
            }
            return TransactionIntent(
                action: .deactivateStake,
                amountLamports: delegation.stakeLamports,
                source: position.staker,
                destination: position.address
            )
        case .withdraw:
            return TransactionIntent(
                action: .withdrawStake,
                amountLamports: position.balanceLamports,
                source: position.withdrawer,
                destination: position.withdrawer,
                stakeAccount: position.address
            )
        }
    }

    /// A create intent with its fresh transient signer: the caller signs the
    /// reviewed message with both the wallet and this staged key, and the
    /// journal preserves the transient address as the intent destination.
    /// Funding below the rent-exempt reserve is rejected before review.
    static func makeCreateIntent(
        payer: WalletAddress,
        fundingSOL: String,
        entropy: any EntropySource = SystemEntropySource()
    ) throws -> (intent: TransactionIntent, transientSigner: SigningKey) {
        let funding = try lamports(fromSOL: fundingSOL)
        guard funding >= rentExemptReserveLamports else {
            throw StakeIntentError.insufficientRentReserve(needed: rentExemptReserveLamports, offered: funding)
        }
        let seed = try entropy.randomBytes(count: 32)
        let signer = try SigningKey(rawRepresentation: seed)
        let intent = TransactionIntent(
            action: .createStake,
            amountLamports: funding,
            source: payer,
            destination: signer.address
        )
        return (intent, signer)
    }
}
