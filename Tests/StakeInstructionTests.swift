import Foundation
import Testing
import WalletCore
import os
@testable import SolTempo

// MARK: - Independent public fixtures

// Deterministic 32-byte pubkey fixtures; addresses are their base58 forms.
// These are independent copies: the serialization under test never shares
// code with the expectation builders below.
private let walletBytes: [UInt8] = (0..<32).map { $0 }
private let stakeBytes: [UInt8] = (32..<64).map { $0 }
private let voteBytes: [UInt8] = (64..<96).map { $0 }

private let wallet = WalletAddress(Base58.encode(Data(walletBytes)))
private let stakeAccount = WalletAddress(Base58.encode(Data(stakeBytes)))
private let voteAccount = WalletAddress(Base58.encode(Data(voteBytes)))

/// Raw 32-byte forms of the program addresses, generated offline from the
/// public base58 strings with an independent decoder.
private let stakeProgramBytes: [UInt8] = [
    6, 161, 216, 23, 145, 55, 84, 42, 152, 52, 55, 189, 254, 42, 122, 178,
    85, 127, 83, 92, 138, 120, 114, 43, 104, 164, 157, 192, 0, 0, 0, 0,
]
private let systemProgramBytes = [UInt8](repeating: 0, count: 32)
private let stakeProgramAddress = WalletAddress("Stake11111111111111111111111111111111111111")
private let systemProgramAddress = WalletAddress("11111111111111111111111111111111")

/// Valid base58 blockhashes (32 bytes) for message assembly.
private let blockhash = "52Y2w7NXvFk4zUsVGXaq3ai8xBVNV8FX7aME2Vpz2tH"
private let otherBlockhash = "8wqBEaP8DYyD5jNvZrW7vMUP7Ph3Yp55XF1HQYRjNCz"

// MARK: - Independent expectation builders

private func leU32(_ value: UInt32) -> Data {
    withUnsafeBytes(of: value.littleEndian) { Data($0) }
}

private func leU64(_ value: UInt64) -> Data {
    withUnsafeBytes(of: value.littleEndian) { Data($0) }
}

private func leI64(_ value: Int64) -> Data {
    withUnsafeBytes(of: value.littleEndian) { Data($0) }
}

/// The native system program's CreateAccount instruction data: variant 0,
/// lamports u64, space u64, owner pubkey.
private func expectedCreateData(lamports: UInt64) -> Data {
    var data = leU32(0)
    data.append(leU64(lamports))
    data.append(leU64(200))
    data.append(contentsOf: stakeProgramBytes)
    return data
}

/// The native stake program's Initialize data: variant 0, Authorized
/// { staker, withdrawer }, Lockup { unix_timestamp, epoch, custodian } with
/// the same layout the account decoder reads.
private func expectedInitializeData(staker: [UInt8], withdrawer: [UInt8]) -> Data {
    var data = leU32(0)
    data.append(contentsOf: staker)
    data.append(contentsOf: withdrawer)
    data.append(leI64(0))
    data.append(leU64(0))
    data.append(contentsOf: [UInt8](repeating: 0, count: 32))
    return data
}

private func role(_ address: WalletAddress, writable: Bool, signer: Bool) -> StakeInstructionAccount {
    StakeInstructionAccount(address: address, writable: writable, signer: signer)
}

/// Serialized initialized stake account data with the test wallet as both
/// authorities (independent local builder).
private func initializedAccountData() -> Data {
    var data = leU32(1)
    data.append(leU64(2_282_880)) // rent-exempt reserve
    data.append(contentsOf: walletBytes) // staker
    data.append(contentsOf: walletBytes) // withdrawer
    data.append(leI64(0)) // lockup timestamp
    data.append(leU64(0)) // lockup epoch
    data.append(contentsOf: [UInt8](repeating: 0, count: 32)) // custodian
    return data
}

/// An initialized or delegated position with an explicit account balance.
private func makePosition(
    balance: UInt64,
    delegation: StakeDelegation? = nil,
    rentReserve: UInt64 = 2_282_880
) -> StakePosition {
    StakePosition(
        address: stakeAccount,
        staker: wallet,
        withdrawer: wallet,
        lockup: nil,
        rentExemptReserveLamports: rentReserve,
        balanceLamports: balance,
        delegation: delegation,
        observedEpoch: 10,
        observedSlot: nil
    )
}

/// Deterministic entropy so the transient create signer has known bytes.
private struct DeterministicEntropy: EntropySource {
    let seed: UInt8

    func randomBytes(count: Int) throws -> Data {
        Data((0..<count).map { UInt8(seed &+ UInt8($0)) })
    }
}

// MARK: - Instruction serialization

@Suite("Native stake instruction serialization")
struct StakeInstructionSerializationTests {
    @Test("createAccount matches the native system CreateAccount byte for byte")
    func createAccountMatchesNative() {
        let instruction = StakeInstructions.createAccount(payer: wallet, newAccount: stakeAccount, lamports: 3_000_000_000)

        #expect(instruction.programId == systemProgramAddress)
        #expect(instruction.data == expectedCreateData(lamports: 3_000_000_000))
        #expect(instruction.accounts == [
            role(wallet, writable: true, signer: true),
            role(stakeAccount, writable: true, signer: true),
        ])
    }

    @Test("initialize matches the native stake Initialize byte for byte")
    func initializeMatchesNative() {
        let instruction = StakeInstructions.initialize(newAccount: stakeAccount, staker: wallet, withdrawer: wallet)

        #expect(instruction.programId == stakeProgramAddress)
        #expect(instruction.data == expectedInitializeData(staker: walletBytes, withdrawer: walletBytes))
        #expect(instruction.accounts == [
            role(stakeAccount, writable: true, signer: false),
        ])
    }

    @Test("delegate matches the native DelegateStake byte for byte")
    func delegateMatchesNative() {
        let instruction = StakeInstructions.delegate(stake: stakeAccount, vote: voteAccount, staker: wallet)

        #expect(instruction.programId == stakeProgramAddress)
        #expect(instruction.data == leU32(2))
        #expect(instruction.accounts == [
            role(stakeAccount, writable: true, signer: false),
            role(voteAccount, writable: false, signer: false),
            role(wallet, writable: false, signer: true),
        ])
    }

    @Test("deactivate matches the native Deactivate byte for byte")
    func deactivateMatchesNative() {
        let instruction = StakeInstructions.deactivate(stake: stakeAccount, staker: wallet)

        #expect(instruction.programId == stakeProgramAddress)
        #expect(instruction.data == leU32(5))
        #expect(instruction.accounts == [
            role(stakeAccount, writable: true, signer: false),
            role(wallet, writable: false, signer: true),
        ])
    }

    @Test("withdraw matches the native Withdraw byte for byte")
    func withdrawMatchesNative() {
        let instruction = StakeInstructions.withdraw(
            stake: stakeAccount,
            recipient: wallet,
            withdrawer: wallet,
            lamports: 5_282_880
        )

        #expect(instruction.programId == stakeProgramAddress)
        #expect(instruction.data == leU32(4) + leU64(5_282_880))
        #expect(instruction.data.count == 12)
        #expect(instruction.accounts == [
            role(stakeAccount, writable: true, signer: false),
            role(wallet, writable: true, signer: false),
            role(wallet, writable: false, signer: true),
        ])
    }
}

// MARK: - Intent building

@Suite("Stake review intents")
struct StakeIntentBuildingTests {
    @Test("A delegate intent stakes the balance above the rent reserve for the vote account")
    func delegateIntentStakesTheStakeableBalance() throws {
        let balance: UInt64 = 2_282_880 + 3_000_000_000
        let position = makePosition(balance: balance)
        let intent = try StakeInstructions.makeIntent(for: .delegate, position: position, voter: voteAccount, currentRentExemptReserve: 2_282_880, minimumDelegation: 1_000_000_000)

        #expect(intent.action == .delegateStake)
        #expect(intent.amountLamports == 3_000_000_000)
        #expect(intent.source == wallet)
        #expect(intent.destination == stakeAccount)
        #expect(intent.voteAccount == voteAccount)
        #expect(intent.stakeAccount == nil)
    }

    @Test("A delegate intent without a vote account is rejected")
    func delegateIntentWithoutVoterIsRejected() {
        let position = makePosition(balance: 2_282_880 + 3_000_000_000)

        #expect(throws: StakeIntentError.missingVoteAccount) {
            try StakeInstructions.makeIntent(for: .delegate, position: position, voter: nil)
        }
    }

    @Test("A delegation below the native minimum is rejected before review")
    func belowMinimumDelegationIsRejected() {
        let position = makePosition(balance: 2_282_880 + 500_000_000)

        #expect(throws: StakeIntentError.belowMinimumDelegation(minimum: 1_000_000_000, offered: 500_000_000)) {
            try StakeInstructions.makeIntent(for: .delegate, position: position, voter: voteAccount, currentRentExemptReserve: 2_282_880, minimumDelegation: 1_000_000_000)
        }
    }

    @Test("A deactivate intent carries the staked amount for the staker")
    func deactivateIntentCarriesTheStakedAmount() throws {
        let delegation = StakeDelegation(
            voter: voteAccount,
            stakeLamports: 4_000_000_000,
            activationEpoch: 1,
            deactivationEpoch: nil
        )
        let position = makePosition(balance: 2_282_880 + 4_000_000_000, delegation: delegation)
        let intent = try StakeInstructions.makeIntent(for: .deactivate, position: position)

        #expect(intent.action == .deactivateStake)
        #expect(intent.amountLamports == 4_000_000_000)
        #expect(intent.source == wallet)
        #expect(intent.destination == stakeAccount)
        #expect(intent.voteAccount == nil)
    }

    @Test("A deactivate intent needs an existing delegation")
    func deactivateIntentWithoutDelegationIsRejected() {
        let position = makePosition(balance: 2_282_880)

        #expect(throws: StakeIntentError.missingDelegation) {
            try StakeInstructions.makeIntent(for: .deactivate, position: position)
        }
    }

    @Test("A withdraw intent moves the whole balance to the withdrawer's wallet")
    func withdrawIntentMovesTheWholeBalance() throws {
        let delegation = StakeDelegation(
            voter: voteAccount,
            stakeLamports: 4_000_000_000,
            activationEpoch: 1,
            deactivationEpoch: 5
        )
        // Fully deactivated at the observed epoch: every lamport may move.
        let cooled = StakePosition(
            address: stakeAccount,
            staker: wallet,
            withdrawer: wallet,
            lockup: nil,
            rentExemptReserveLamports: 2_282_880,
            balanceLamports: 6_282_880,
            delegation: delegation,
            observedEpoch: 6,
            observedSlot: nil
        )

        #expect(cooled.withdrawableLamports == 6_282_880)

        let intent = try StakeInstructions.makeIntent(for: .withdraw, position: cooled)

        #expect(intent.action == .withdrawStake)
        #expect(intent.amountLamports == 6_282_880)
        #expect(intent.source == wallet)
        #expect(intent.destination == wallet)
        #expect(intent.stakeAccount == stakeAccount)
        #expect(intent.voteAccount == nil)
    }

    @Test("A create intent stages a fresh transient signer and funds the native pair")
    func createIntentStagesATransientSigner() throws {
        let first = try StakeInstructions.makeCreateIntent(
            payer: wallet,
            fundingSOL: "3",
            rentReserve: 2_282_880,
            entropy: DeterministicEntropy(seed: 0x21)
        )
        let second = try StakeInstructions.makeCreateIntent(
            payer: wallet,
            fundingSOL: "3",
            rentReserve: 2_282_880,
            entropy: DeterministicEntropy(seed: 0x21)
        )
        let other = try StakeInstructions.makeCreateIntent(
            payer: wallet,
            fundingSOL: "3",
            rentReserve: 2_282_880,
            entropy: DeterministicEntropy(seed: 0x99)
        )

        #expect(first.intent.action == .createStake)
        #expect(first.intent.amountLamports == 3_000_000_000)
        #expect(first.intent.source == wallet)
        #expect(first.intent.destination == first.transientSigner.address)
        // The same entropy reproduces the same staged signer; different
        // entropy produces a different transient address.
        #expect(second.transientSigner.address == first.transientSigner.address)
        #expect(other.transientSigner.address != first.transientSigner.address)
    }

    @Test("Create funding below the rent-exempt reserve is rejected before review")
    func createFundingBelowRentReserveIsRejected() {
        #expect(throws: StakeIntentError.insufficientRentReserve(needed: 2_282_880, offered: 1_000_000)) {
            try StakeInstructions.makeCreateIntent(payer: wallet, fundingSOL: "0.001", rentReserve: 2_282_880, entropy: DeterministicEntropy(seed: 0x21))
        }
    }
}

// MARK: - Unwinding a pending create after relaunch

@Suite("Pending create unwind")
struct StakeUnwindTests {
    /// Local copies of the coordinator doubles (file-private doubles are not
    /// visible to sibling test files).
    private final class CountingWallet: WalletSigning, @unchecked Sendable {
        private let count = OSAllocatedUnfairLock(initialState: 0)

        func sign(_ message: ApprovedMessage) async throws -> Signature {
            count.withLock { $0 += 1 }
            return Signature(bytes: Data(repeating: 0x5A, count: 64))
        }

        func activeAddress() async throws -> WalletAddress? { wallet }

        var requestCount: Int {
            count.withLock { $0 }
        }
    }

    private final class FakeSender: TransactionSending, @unchecked Sendable {
        private struct State {
            var lastTransaction: Data?
            var status: SignatureStatus = .notFound
            var coverage: HistoryCoverage = .covered
            var height: UInt64 = 900
        }

        private let state = OSAllocatedUnfairLock(initialState: State())

        func setStatus(_ value: SignatureStatus) {
            state.withLock { $0.status = value }
        }

        func send(_ message: Data) async throws {
            state.withLock { $0.lastTransaction = message }
        }

        var lastTransaction: Data? {
            state.withLock { $0.lastTransaction }
        }

        func status(of signature: Signature) async throws -> SignatureStatus {
            state.withLock { $0.status }
        }

        func historyCoverage(for signature: Signature) async throws -> HistoryCoverage {
            state.withLock { $0.coverage }
        }

        func currentBlockHeight() async throws -> UInt64 {
            state.withLock { $0.height }
        }
    }

    private final class MemoryJournal: PendingTransactionStore, @unchecked Sendable {
        private let journal: OSAllocatedUnfairLock<[PendingTransactionRecord]> = OSAllocatedUnfairLock(initialState: [])

        func save(_ record: PendingTransactionRecord) throws {
            journal.withLock {
                $0.removeAll { $0.intent == record.intent }
                $0.append(record)
            }
        }

        func records() throws -> [PendingTransactionRecord] {
            journal.withLock { $0 }
        }

        func remove(_ record: PendingTransactionRecord) throws {
            journal.withLock { $0.removeAll { $0 == record } }
        }

        func record(for intent: TransactionIntent) throws -> PendingTransactionRecord? {
            journal.withLock { $0.first { $0.intent == intent } }
        }
    }

    private func makeQuote(_ intent: TransactionIntent) throws -> TransactionQuote {
        TransactionQuote(
            intent: intent,
            feeLamports: 5_000,
            balanceLamports: 5_000_000_000,
            recentBlockhash: otherBlockhash,
            lastValidBlockHeight: 1_000,
            messageData: try StakeMessageAssembler.assemble(intent: intent, recentBlockhash: otherBlockhash)
        )
    }

    @Test("A pending create unwinds after relaunch with only the withdrawer signature")
    func pendingCreateUnwindNeedsOnlyTheWithdrawer() async throws {
        let walletDouble = CountingWallet()
        let sender = FakeSender()
        let journal = MemoryJournal()
        let coordinator = TransactionCoordinator(sender: sender, wallet: walletDouble, store: journal)

        let staged = try StakeInstructions.makeCreateIntent(
            payer: wallet,
            fundingSOL: "2.5",
            rentReserve: 2_282_880,
            entropy: DeterministicEntropy(seed: 0x21)
        )
        let transientAddress = staged.transientSigner.address

        let quote = try makeQuote(staged.intent)
        let receipt = try await coordinator.approve(quote, transientSigner: staged.transientSigner)
        let wire = try #require(sender.lastTransaction)
        #expect(wire.first == 2)
        #expect(wire.dropFirst().prefix(64) == receipt.signature.bytes)
        #expect(wire.dropFirst(129) == quote.messageData)
        #expect(receipt.state == .pending)
        #expect(walletDouble.requestCount == 1)

        // The journal preserves the transient stake account address.
        let journaled = try #require(try journal.record(for: staged.intent))
        #expect(journaled.intent.destination == transientAddress)

        // Relaunch: a fresh coordinator over the same journal; the creation
        // confirmed on chain, so the account is observed as initialized.
        let relaunched = TransactionCoordinator(sender: sender, wallet: walletDouble, store: journal)
        sender.setStatus(.confirmed)
        await relaunched.reconcile()

        let observed = try #require(try StakeAccountDecoder.decode(
            address: transientAddress,
            data: initializedAccountData(),
            observedEpoch: 10,
            observedSlot: nil,
            lamports: 2_500_000_000
        ))
        #expect(observed.balanceLamports == 2_500_000_000)

        // Unwinding builds a full-balance withdrawal that requires only the
        // withdrawer: no transient signer material anywhere.
        let unwind = try StakeInstructions.makeIntent(for: .withdraw, position: observed)
        #expect(unwind.action == .withdrawStake)
        #expect(unwind.amountLamports == 2_500_000_000)
        #expect(unwind.destination == wallet)
        #expect(unwind.stakeAccount == transientAddress)

        let instruction = StakeInstructions.withdraw(
            stake: transientAddress,
            recipient: wallet,
            withdrawer: wallet,
            lamports: 2_500_000_000
        )
        let signers = instruction.accounts.filter { $0.signer }
        #expect(signers == [role(wallet, writable: false, signer: true)])
        #expect(instruction.accounts.contains { $0.address == transientAddress && $0.signer } == false)

        let message = try StakeMessageAssembler.assemble(intent: unwind, recentBlockhash: blockhash)
        #expect(message.first == 1) // exactly one required signature
        #expect(walletDouble.requestCount == 1) // no further signing happened
    }
}

// MARK: - Message assembly

@Suite("Native message assembly")
struct StakeMessageAssemblyTests {
    @Test("A delegate intent assembles a real Devnet message")
    func delegateAssemblesARealMessage() throws {
        let intent = TransactionIntent(
            action: .delegateStake,
            amountLamports: 3_000_000_000,
            source: wallet,
            destination: stakeAccount,
            voteAccount: voteAccount
        )
        let message = try StakeMessageAssembler.assemble(intent: intent, recentBlockhash: blockhash)
        let bytes = [UInt8](message)

        let blockhashBytes: [UInt8] = [
            1, 8, 15, 22, 29, 36, 43, 50, 57, 64, 71, 78, 85, 92, 99, 106,
            113, 120, 127, 134, 141, 148, 155, 162, 169, 176, 183, 190, 197, 204, 211, 218,
        ]

        var expected: [UInt8] = [1, 0, 2] // header: writable payer, readonly vote and program
        expected.append(4) // four account keys
        expected.append(contentsOf: walletBytes) // writable fee payer (staker)
        expected.append(contentsOf: stakeBytes) // writable (stake account)
        expected.append(contentsOf: voteBytes) // readonly (vote account)
        expected.append(contentsOf: stakeProgramBytes) // readonly (program)
        expected.append(contentsOf: blockhashBytes)
        expected.append(1) // one instruction
        expected.append(3) // program id index
        expected.append(3) // three accounts
        expected.append(contentsOf: [1, 2, 0])
        expected.append(4) // data length
        expected.append(contentsOf: [0x02, 0x00, 0x00, 0x00])

        #expect(bytes == expected)
    }

    @Test("A create intent assembles the create-and-initialize pair with two signers")
    func createAssemblesTheNativePair() throws {
        let staged = try StakeInstructions.makeCreateIntent(
            payer: wallet,
            fundingSOL: "3",
            rentReserve: 2_282_880,
            entropy: DeterministicEntropy(seed: 0x21)
        )
        let transientBytes: [UInt8] = [UInt8](staged.transientSigner.publicKey)
        let message = try StakeMessageAssembler.assemble(intent: staged.intent, recentBlockhash: blockhash)
        let bytes = [UInt8](message)

        let blockhashBytes: [UInt8] = [
            1, 8, 15, 22, 29, 36, 43, 50, 57, 64, 71, 78, 85, 92, 99, 106,
            113, 120, 127, 134, 141, 148, 155, 162, 169, 176, 183, 190, 197, 204, 211, 218,
        ]

        var expected: [UInt8] = [2, 0, 2] // header: payer and new account both sign
        expected.append(4)
        expected.append(contentsOf: walletBytes) // writable signer (payer)
        expected.append(contentsOf: transientBytes) // writable signer (new stake account)
        expected.append(contentsOf: systemProgramBytes) // readonly (system program)
        expected.append(contentsOf: stakeProgramBytes) // readonly (stake program)
        expected.append(contentsOf: blockhashBytes)
        expected.append(2) // two instructions

        // System CreateAccount: payer + new account, 52 bytes of data.
        expected.append(2) // program id index (system program)
        expected.append(2)
        expected.append(contentsOf: [0, 1])
        let createData = expectedCreateData(lamports: 3_000_000_000)
        expected.append(UInt8(createData.count))
        expected.append(contentsOf: createData)

        // Stake Initialize: the new account, 116 bytes of data.
        expected.append(3) // program id index (stake program)
        expected.append(1)
        expected.append(1)
        let initializeData = expectedInitializeData(staker: walletBytes, withdrawer: walletBytes)
        expected.append(UInt8(initializeData.count))
        expected.append(contentsOf: initializeData)

        #expect(bytes == expected)
    }

    @Test("A withdrawal to the owner's wallet folds the duplicated authority into one signer key")
    func withdrawToSelfAssemblesWithFoldedKeys() throws {
        let intent = TransactionIntent(
            action: .withdrawStake,
            amountLamports: 6_282_880,
            source: wallet,
            destination: wallet,
            stakeAccount: stakeAccount
        )
        let message = try StakeMessageAssembler.assemble(intent: intent, recentBlockhash: blockhash)
        let bytes = [UInt8](message)

        let blockhashBytes: [UInt8] = [
            1, 8, 15, 22, 29, 36, 43, 50, 57, 64, 71, 78, 85, 92, 99, 106,
            113, 120, 127, 134, 141, 148, 155, 162, 169, 176, 183, 190, 197, 204, 211, 218,
        ]

        var expected: [UInt8] = [1, 0, 1] // the wallet is a writable signer
        expected.append(3)
        expected.append(contentsOf: walletBytes) // writable signer (withdrawer and recipient)
        expected.append(contentsOf: stakeBytes) // writable (stake account)
        expected.append(contentsOf: stakeProgramBytes) // readonly (program)
        expected.append(contentsOf: blockhashBytes)
        expected.append(1)
        expected.append(2) // program id index
        expected.append(3)
        expected.append(contentsOf: [1, 0, 0]) // stake, recipient (=wallet), withdrawer (=wallet)
        expected.append(12)
        expected.append(contentsOf: leU32(4) + leU64(6_282_880))

        #expect(bytes == expected)
    }

    @Test("Incomplete intents are rejected before any bytes are produced")
    func incompleteIntentsAreRejected() {
        let withdrawWithoutStake = TransactionIntent(
            action: .withdrawStake,
            amountLamports: 6_282_880,
            source: wallet,
            destination: wallet
        )
        #expect(throws: QuoteError.incompleteIntent("A withdrawal needs its stake account.")) {
            try StakeMessageAssembler.assemble(intent: withdrawWithoutStake, recentBlockhash: blockhash)
        }

        let delegateWithoutVote = TransactionIntent(
            action: .delegateStake,
            amountLamports: 3_000_000_000,
            source: wallet,
            destination: stakeAccount
        )
        #expect(throws: QuoteError.incompleteIntent("A delegation needs a vote account.")) {
            try StakeMessageAssembler.assemble(intent: delegateWithoutVote, recentBlockhash: blockhash)
        }
    }

    @Test("Assembly is deterministic and binds exactly one blockhash")
    func assemblyIsDeterministicAndBlockhashBound() throws {
        let intent = TransactionIntent(
            action: .delegateStake,
            amountLamports: 3_000_000_000,
            source: wallet,
            destination: stakeAccount,
            voteAccount: voteAccount
        )
        let first = try StakeMessageAssembler.assemble(intent: intent, recentBlockhash: blockhash)
        let second = try StakeMessageAssembler.assemble(intent: intent, recentBlockhash: blockhash)
        let other = try StakeMessageAssembler.assemble(intent: intent, recentBlockhash: otherBlockhash)

        #expect(first == second)
        #expect(first != other)
    }
}
