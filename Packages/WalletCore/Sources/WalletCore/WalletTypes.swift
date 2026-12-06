import Foundation

/// A Solana address: base58 of the SHA-256 digest of an Ed25519 public key.
public struct WalletAddress: Sendable, Equatable, Hashable, Codable, CustomStringConvertible {
    public let value: String

    public init(_ value: String) {
        self.value = value
    }

    /// Decodes the address as a plain base58 string, the natural public
    /// contract for journals and fixtures.
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        value = try container.decode(String.self)
    }

    /// Encodes the address as a plain base58 string.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }

    public var description: String { value }
}

/// A detached Ed25519 signature over one approved message.
public struct Signature: Sendable, Equatable, Codable {
    public let bytes: Data

    public init(bytes: Data) {
        self.bytes = bytes
    }
}

/// A message the owner explicitly approved for signing after review.
public struct ApprovedMessage: Sendable, Equatable {
    public let data: Data
    public let purpose: String

    public init(data: Data, purpose: String) {
        self.data = data
        self.purpose = purpose
    }
}

/// Presented while a newly generated wallet waits for the owner to record and
/// confirm the backup phrase. Words are transient secrets: they never appear in
/// descriptions, logs or persisted state.
public struct BackupChallenge: Sendable, Equatable {
    /// The address the wallet will adopt once the backup is confirmed.
    public let address: WalletAddress
    /// The twelve words the owner must record offline.
    public let words: [String]
    let token: UUID

    public init(address: WalletAddress, words: [String], token: UUID) {
        self.address = address
        self.words = words
        self.token = token
    }

    public var description: String {
        "BackupChallenge(address: \(address.value))"
    }
}

/// Identifies a requested wallet removal until the owner confirms it.
public struct RemovalRequest: Sendable, Equatable {
    public let address: WalletAddress
    let token: UUID

    public init(address: WalletAddress, token: UUID) {
        self.address = address
        self.token = token
    }

    public var description: String {
        "RemovalRequest(address: \(address.value))"
    }
}

/// Accessibility and synchronization attributes of a stored Keychain item.
public struct KeychainItemAttributes: Sendable, Equatable {
    /// The `kSecAttrAccessible` value of the stored item.
    public let accessibility: String?
    /// Whether the item synchronizes with other devices or backups.
    public let synchronizable: Bool

    public init(accessibility: String?, synchronizable: Bool) {
        self.accessibility = accessibility
        self.synchronizable = synchronizable
    }
}

/// Errors surfaced by wallet custody. `Equatable` so tests can assert exact causes.
public enum WalletError: Error, Equatable {
    /// The mnemonic has the wrong length, an unknown word or a checksum failure.
    case invalidMnemonic
    /// The key slot already holds a wallet; the stored key is never modified.
    case slotOccupied
    /// The key slot is empty, so signing, reading or removal cannot proceed.
    case noWallet
    /// The store is inaccessible, typically because the device is locked.
    case locked
    /// A pending backup challenge is absent or does not match the confirmation.
    case noPendingBackup
    /// Removal was not requested, or the request does not match the confirmation.
    case noRemovalRequest
    /// The store failed in a way that is neither an occupied slot nor a lock.
    case storageFailed(String)
    /// Key derivation or entropy generation failed.
    case derivationFailed(String)
    /// Signing failed after a key was loaded.
    case signingFailed(String)
}
