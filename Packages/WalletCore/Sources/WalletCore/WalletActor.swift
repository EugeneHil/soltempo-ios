import Foundation

/// Owns wallet custody: onboarding, backup confirmation, recovery, signing and
/// removal. The store is injected; key material stays transient in the actor and
/// reaches storage only through add-only insertion.
public actor WalletActor {
    private let store: SigningKeyStore
    private let entropySource: EntropySource
    private var pendingBackup: BackupChallenge?
    private var pendingKey: SigningKey?
    private var pendingRemoval: RemovalRequest?

    public init(store: SigningKeyStore, entropySource: EntropySource = SystemEntropySource()) {
        self.store = store
        self.entropySource = entropySource
    }

    // MARK: Onboarding

    /// Starts creating a wallet on an empty slot. The key is installed only after
    /// `confirmBackup(_:)` records the backup; cancelling simply drops the challenge.
    public func create() throws -> BackupChallenge {
        try guardEmptySlot()
        let generated = try RecoveryDerivation.generate(entropySource: entropySource)
        let challenge = BackupChallenge(address: generated.key.address, words: generated.words, token: UUID())
        pendingBackup = challenge
        pendingKey = generated.key
        return challenge
    }

    /// Confirms the recorded backup and installs the pending key through add-only
    /// insertion. An occupied slot fails without modifying the existing key.
    public func confirmBackup(_ challenge: BackupChallenge) throws -> WalletAddress {
        guard let key = pendingKey, pendingBackup == challenge else {
            throw WalletError.noPendingBackup
        }
        try store.add(key)
        pendingBackup = nil
        pendingKey = nil
        return key.address
    }

    /// Drops a backup challenge without installing its key, so onboarding can restart.
    public func discardBackup(_ challenge: BackupChallenge) {
        guard pendingBackup == challenge else { return }
        pendingBackup = nil
        pendingKey = nil
    }

    /// Recovers a wallet from its twelve English words. Invalid mnemonics are
    /// rejected before the store is touched, and add-only insertion preserves an
    /// existing wallet even when the same phrase is imported again.
    public func recover(words: [String]) throws -> WalletAddress {
        let key = try RecoveryDerivation.derive(words: words)
        try store.add(key)
        return key.address
    }

    // MARK: Signing

    /// Signs a locally approved message with the stored key.
    public func sign(_ message: ApprovedMessage) throws -> Signature {
        guard let key = try store.load() else {
            throw WalletError.noWallet
        }
        do {
            return try key.signature(for: message.data)
        } catch {
            throw WalletError.signingFailed("\(error)")
        }
    }

    // MARK: Reading

    /// The address of the stored key, or nil when no wallet is installed.
    public func activeAddress() throws -> WalletAddress? {
        guard let key = try store.load() else { return nil }
        return key.address
    }

    // MARK: Removal

    /// Requests removal. The key stays installed and signing until explicit confirmation.
    public func requestRemoval() throws -> RemovalRequest {
        guard let address = try activeAddress() else {
            throw WalletError.noWallet
        }
        let request = RemovalRequest(address: address, token: UUID())
        pendingRemoval = request
        return request
    }

    /// Confirms the requested removal and deletes the stored key.
    public func confirmRemoval(_ request: RemovalRequest) throws {
        guard let pending = pendingRemoval, pending == request else {
            throw WalletError.noRemovalRequest
        }
        pendingRemoval = nil
        try store.remove()
    }

    // MARK: Helpers

    /// Fails onboarding early when a key already occupies the slot.
    private func guardEmptySlot() throws {
        if try store.load() != nil {
            throw WalletError.slotOccupied
        }
    }
}
