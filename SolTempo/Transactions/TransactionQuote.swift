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
    let validator: ValidatorDetails?

    init(
        intent: TransactionIntent,
        feeLamports: UInt64,
        balanceLamports: UInt64,
        recentBlockhash: String,
        lastValidBlockHeight: UInt64,
        messageData: Data,
        validator: ValidatorDetails? = nil
    ) {
        self.intent = intent
        self.feeLamports = feeLamports
        self.balanceLamports = balanceLamports
        self.recentBlockhash = recentBlockhash
        self.lastValidBlockHeight = lastValidBlockHeight
        self.messageData = messageData
        self.validator = validator
    }

    /// True when the observed chain height crossed the validity bound.
    func isExpired(atHeight height: UInt64) -> Bool {
        height > lastValidBlockHeight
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

/// Assembles the Devnet message a quote binds to: the compact Solana message
/// layout — three-byte header, account keys ordered signers-first with
/// duplicated authorities folded into their most privileged role, the bound
/// blockhash, then the compiled native instructions. The wallet signs these
/// exact bytes, and the cluster prices and simulates them, so the format is
/// the live wire format, not a stand-in. Complete intents only: every
/// account an operation needs must decode before any bytes are produced.
enum StakeMessageAssembler {
    static func assemble(intent: TransactionIntent, recentBlockhash: String) throws -> Data {
        let instructions = try plan(for: intent)
        guard let blockhashBytes = Base58.decode(recentBlockhash), blockhashBytes.count == 32 else {
            throw QuoteError.incompleteIntent("The blockhash is not a 32-byte base58 value.")
        }
        // The wallet's address is embedded in create and initialize data, so
        // it must decode before any bytes are produced.
        guard Base58.decode(intent.source.value)?.count == 32 else {
            throw QuoteError.incompleteIntent("The wallet address is not a 32-byte base58 value.")
        }
        for instruction in instructions {
            if Base58.decode(instruction.programId.value)?.count != 32 {
                throw QuoteError.incompleteIntent("The program address is not valid base58.")
            }
            for account in instruction.accounts where Base58.decode(account.address.value)?.count != 32 {
                throw QuoteError.incompleteIntent("The address \(account.address.value) is not a 32-byte base58 value.")
            }
        }

        // Fold the instruction accounts and programs into one key list.
        // First occurrence fixes position; roles union across occurrences.
        var order: [WalletAddress] = []
        var roles: [WalletAddress: (writable: Bool, signer: Bool)] = [:]
        func fold(_ address: WalletAddress, writable isWritable: Bool, signer isSigner: Bool) {
            if let existing = roles[address] {
                roles[address] = (existing.writable || isWritable, existing.signer || isSigner)
            } else {
                order.append(address)
                roles[address] = (isWritable, isSigner)
            }
        }
        // The fee payer signs first and must be writable even when its
        // instruction role is read-only.
        fold(intent.source, writable: true, signer: true)
        for instruction in instructions {
            for account in instruction.accounts {
                fold(account.address, writable: account.writable, signer: account.signer)
            }
            fold(instruction.programId, writable: false, signer: false)
        }

        // Canonical key order: writable signers, readonly signers, writable
        // unsigned, readonly unsigned; insertion order within each bucket.
        let writableSigners = order.filter { roles[$0]?.signer == true && roles[$0]?.writable == true }
        let readonlySigners = order.filter { roles[$0]?.signer == true && roles[$0]?.writable != true }
        let writableOthers = order.filter { roles[$0]?.signer != true && roles[$0]?.writable == true }
        let readonlyOthers = order.filter { roles[$0]?.signer != true && roles[$0]?.writable != true }
        let keys = writableSigners + readonlySigners + writableOthers + readonlyOthers
        var indexByAddress: [WalletAddress: Int] = [:]
        for (position, key) in keys.enumerated() {
            indexByAddress[key] = position
        }

        var bytes: [UInt8] = [
            UInt8(readonlySigners.count + writableSigners.count), // numRequiredSignatures
            UInt8(readonlySigners.count), // numReadonlySignedAccounts
            UInt8(readonlyOthers.count), // numReadonlyUnsignedAccounts
        ]
        compactAppend(keys.count, into: &bytes)
        for key in keys {
            bytes.append(contentsOf: Base58.decode(key.value) ?? Data())
        }
        bytes.append(contentsOf: blockhashBytes)
        compactAppend(instructions.count, into: &bytes)
        for instruction in instructions {
            bytes.append(UInt8(indexByAddress[instruction.programId] ?? 0))
            compactAppend(instruction.accounts.count, into: &bytes)
            for account in instruction.accounts {
                bytes.append(UInt8(indexByAddress[account.address] ?? 0))
            }
            compactAppend(instruction.data.count, into: &bytes)
            bytes.append(contentsOf: instruction.data)
        }
        return Data(bytes)
    }

    /// The native instructions one intent binds to.
    private static func plan(for intent: TransactionIntent) throws -> [StakeInstruction] {
        switch intent.action {
        case .createStake:
            return [
                StakeInstructions.createAccount(
                    payer: intent.source,
                    newAccount: intent.destination,
                    lamports: intent.amountLamports
                ),
                StakeInstructions.initialize(
                    newAccount: intent.destination,
                    staker: intent.source,
                    withdrawer: intent.source
                ),
            ]
        case .delegateStake:
            guard let vote = intent.voteAccount else {
                throw QuoteError.incompleteIntent("A delegation needs a vote account.")
            }
            return [StakeInstructions.delegate(stake: intent.destination, vote: vote, staker: intent.source)]
        case .deactivateStake:
            return [StakeInstructions.deactivate(stake: intent.destination, staker: intent.source)]
        case .withdrawStake:
            guard let stake = intent.stakeAccount else {
                throw QuoteError.incompleteIntent("A withdrawal needs its stake account.")
            }
            return [StakeInstructions.withdraw(
                stake: stake,
                recipient: intent.destination,
                withdrawer: intent.source,
                lamports: intent.amountLamports
            )]
        }
    }

    /// Appends one compact-u16 length (little-endian base-128 varint).
    private static func compactAppend(_ value: Int, into bytes: inout [UInt8]) {
        var remaining = value
        while true {
            var byte = UInt8(remaining & 0x7F)
            remaining >>= 7
            if remaining > 0 { byte |= 0x80 }
            bytes.append(byte)
            if remaining == 0 { break }
        }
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
    func quote(_ intent: TransactionIntent, requiresFullWithdrawal: Bool = false) async throws -> TransactionQuote {
        let genesis = try await rpc.genesisHash()
        guard genesis == DevnetRPC.devnetGenesisHash else {
            throw QuoteError.clusterMismatch(observed: genesis)
        }
        let balance = try await rpc.balance(of: intent.source)
        let blockhash = try await rpc.latestBlockhash()
        let message = try StakeMessageAssembler.assemble(intent: intent, recentBlockhash: blockhash.blockhash)
        guard let fee = try await rpc.feeForMessage(message) else {
            throw QuoteError.feeUnavailable
        }
        let funding = intent.action == .createStake ? intent.amountLamports : 0
        let overflow = funding.addingReportingOverflow(fee)
        let required = overflow.overflow ? UInt64.max : overflow.partialValue
        guard !overflow.overflow, balance >= required else {
            throw QuoteError.insufficientFunds(needed: required, available: balance)
        }
        let check: StakeSimulationCheck?
        switch intent.action {
        case .delegateStake, .deactivateStake:
            check = .stakeAmount(intent.destination, intent.amountLamports)
        case .withdrawStake where requiresFullWithdrawal:
            guard let account = intent.stakeAccount else {
                throw QuoteError.incompleteIntent("A full withdrawal needs its stake account.")
            }
            check = .fullWithdrawal(account)
        case .createStake, .withdrawStake:
            check = nil
        }
        let simulation = try await rpc.simulate(message, checking: check)
        if simulation.failed {
            throw QuoteError.simulationFailed(simulation.errorMessage ?? "simulation failed")
        }
        let validator: ValidatorDetails?
        if intent.action == .delegateStake, let vote = intent.voteAccount {
            validator = try await rpc.validatorDetails(for: vote)
        } else {
            validator = nil
        }
        let height = try await rpc.currentBlockHeight()
        guard height <= blockhash.lastValidBlockHeight else {
            throw QuoteError.expiredBlockhash
        }
        return TransactionQuote(
            intent: intent,
            feeLamports: fee,
            balanceLamports: balance,
            recentBlockhash: blockhash.blockhash,
            lastValidBlockHeight: blockhash.lastValidBlockHeight,
            messageData: message,
            validator: validator
        )
    }
}
