import Foundation
import Security

/// Keychain-backed single-slot store. The item is device-only: accessible when
/// the device is unlocked, excluded from device synchronization.
public struct KeychainSigningKeyStore: SigningKeyStore {
    public init(service: String = "com.soltempo.app.wallet", account: String = "signing-key") {}

    public func add(_ key: SigningKey) throws {
        throw WalletError.notImplemented("KeychainSigningKeyStore.add")
    }

    public func load() throws -> SigningKey? {
        throw WalletError.notImplemented("KeychainSigningKeyStore.load")
    }

    public func remove() throws {
        throw WalletError.notImplemented("KeychainSigningKeyStore.remove")
    }

    /// Accessibility and synchronization attributes of the stored item,
    /// or nil when the slot is empty.
    public var storedItemAttributes: KeychainItemAttributes? {
        get throws {
            throw WalletError.notImplemented("KeychainSigningKeyStore.storedItemAttributes")
        }
    }

    /// True when the slot holds an item that synchronizes with other devices.
    public var holdsSynchronizableItem: Bool {
        get throws {
            throw WalletError.notImplemented("KeychainSigningKeyStore.holdsSynchronizableItem")
        }
    }
}
