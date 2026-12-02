import Foundation
import os

/// Add-only storage for the derived signing key. The slot holds at most one key,
/// and insertion never modifies or reveals an existing item.
public protocol SigningKeyStore: Sendable {
    /// Installs the key only when the slot is empty. An occupied slot throws
    /// `WalletError.slotOccupied` and leaves the stored key untouched.
    func add(_ key: SigningKey) throws
    /// Returns the stored key, or nil when the slot is empty.
    /// An inaccessible store throws `WalletError.locked`.
    func load() throws -> SigningKey?
    /// Removes the stored key. Removing an empty slot is a no-op.
    func remove() throws
}

/// Thread-safe in-memory store. Tests use it as the injected reference for the
/// add-only semantics the Keychain adapter must reproduce.
public struct InMemorySigningKeyStore: SigningKeyStore {
    private struct Slot: Sendable {
        var key: SigningKey?
        var addAttempts = 0
        var addSuccesses = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: Slot())

    public init() {}

    public func add(_ key: SigningKey) throws {
        try state.withLock { slot in
            slot.addAttempts += 1
            guard slot.key == nil else { throw WalletError.slotOccupied }
            slot.key = key
            slot.addSuccesses += 1
        }
    }

    public func load() throws -> SigningKey? {
        state.withLock { $0.key }
    }

    public func remove() throws {
        state.withLock { $0.key = nil }
    }

    /// Successful add operations so far. Concurrent onboarding must yield exactly one.
    public var addSuccessCount: Int {
        state.withLock { $0.addSuccesses }
    }
}
