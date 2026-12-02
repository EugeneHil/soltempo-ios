import Foundation
import Security

/// Keychain-backed single-slot store. The item is device-only: accessible when
/// the device is unlocked, excluded from device synchronization. Installation is
/// add-only, so an occupied slot fails without modifying the existing item.
public struct KeychainSigningKeyStore: SigningKeyStore {
    private let service: String
    private let account: String

    public init(service: String = "com.soltempo.app.wallet", account: String = "signing-key") {
        self.service = service
        self.account = account
    }

    public func add(_ key: SigningKey) throws {
        var query = baseQuery
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        query[kSecValueData as String] = key.rawRepresentation
        let status = SecItemAdd(query as CFDictionary, nil)
        switch status {
        case errSecSuccess:
            return
        case errSecDuplicateItem:
            throw WalletError.slotOccupied
        case errSecInteractionNotAllowed:
            throw WalletError.locked
        default:
            throw WalletError.storageFailed("SecItemAdd status \(status)")
        }
    }

    public func load() throws -> SigningKey? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else {
                throw WalletError.storageFailed("Keychain returned no data for the signing key")
            }
            return try SigningKey(rawRepresentation: data)
        case errSecItemNotFound:
            return nil
        case errSecInteractionNotAllowed:
            throw WalletError.locked
        default:
            throw WalletError.storageFailed("SecItemCopyMatching status \(status)")
        }
    }

    public func remove() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        switch status {
        case errSecSuccess, errSecItemNotFound:
            return
        case errSecInteractionNotAllowed:
            throw WalletError.locked
        default:
            throw WalletError.storageFailed("SecItemDelete status \(status)")
        }
    }

    /// Accessibility and synchronization attributes of the stored item,
    /// or nil when the slot is empty.
    public var storedItemAttributes: KeychainItemAttributes? {
        get throws {
            var query = baseQuery
            query[kSecReturnAttributes as String] = true
            query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            switch status {
            case errSecSuccess:
                guard let attributes = item as? [String: Any] else {
                    throw WalletError.storageFailed("Keychain returned no attributes for the signing key")
                }
                return KeychainItemAttributes(
                    accessibility: attributes[kSecAttrAccessible as String] as? String,
                    synchronizable: attributes[kSecAttrSynchronizable as String] as? Bool ?? false
                )
            case errSecItemNotFound:
                return nil
            case errSecInteractionNotAllowed:
                throw WalletError.locked
            default:
                throw WalletError.storageFailed("SecItemCopyMatching status \(status)")
            }
        }
    }

    /// True when the slot holds an item that synchronizes with other devices.
    public var holdsSynchronizableItem: Bool {
        get throws {
            var query = baseQuery
            query[kSecAttrSynchronizable as String] = true
            let status = SecItemCopyMatching(query as CFDictionary, nil)
            switch status {
            case errSecSuccess:
                return true
            case errSecItemNotFound:
                return false
            case errSecInteractionNotAllowed:
                throw WalletError.locked
            default:
                throw WalletError.storageFailed("SecItemCopyMatching status \(status)")
            }
        }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
