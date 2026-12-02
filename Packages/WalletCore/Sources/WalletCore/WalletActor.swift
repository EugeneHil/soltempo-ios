import Foundation

/// Owns wallet custody: onboarding, backup confirmation, recovery, signing and
/// removal. The store is injected; key material stays transient in the actor.
public actor WalletActor {
    public init(store: SigningKeyStore, entropySource: EntropySource = SystemEntropySource()) {}

    /// Starts creating a wallet on an empty slot. The key is installed only after
    /// `confirmBackup(_:)`; cancelling simply drops the challenge.
    public func create() throws -> BackupChallenge {
        throw WalletError.notImplemented("WalletActor.create")
    }

    /// Confirms the recorded backup and installs the pending key add-only.
    public func confirmBackup(_ challenge: BackupChallenge) throws -> WalletAddress {
        throw WalletError.notImplemented("WalletActor.confirmBackup")
    }

    /// Drops a backup challenge without installing its key.
    public func discardBackup(_ challenge: BackupChallenge) {}

    /// Recovers a wallet from its twelve English words.
    public func recover(words: [String]) throws -> WalletAddress {
        throw WalletError.notImplemented("WalletActor.recover")
    }

    /// Signs a locally approved message with the stored key.
    public func sign(_ message: ApprovedMessage) throws -> Signature {
        throw WalletError.notImplemented("WalletActor.sign")
    }

    /// The address of the stored key, or nil when no wallet is installed.
    public func activeAddress() throws -> WalletAddress? {
        throw WalletError.notImplemented("WalletActor.activeAddress")
    }

    /// Requests removal; the key remains installed until explicit confirmation.
    public func requestRemoval() throws -> RemovalRequest {
        throw WalletError.notImplemented("WalletActor.requestRemoval")
    }

    /// Confirms the requested removal and deletes the stored key.
    public func confirmRemoval(_ request: RemovalRequest) throws {
        throw WalletError.notImplemented("WalletActor.confirmRemoval")
    }
}
