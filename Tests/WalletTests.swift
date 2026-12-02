import CryptoKit
import Foundation
import Security
import Testing
import WalletCore
import os

/// Deterministic constants cross-checked against the canonical BIP-39 English
/// wordlist and the offline Node reference verifier (`scripts/verify-recovery-vector.mjs`).
private let canonicalAddress = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
private let alternateEntropy = Data([
    0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
    0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f,
])
private let alternateWords = [
    "abandon", "amount", "liar", "amount", "expire", "adjust",
    "cage", "candy", "arch", "gather", "drum", "buyer",
]
private let alternateAddress = "Gr8Zs6CuR8trZ5eD8innhZKBU4p5DToXicfu2tPRsJXZ"
private let checksumCorruptedWords = [
    "abandon", "abandon", "abandon", "abandon", "abandon", "abandon",
    "abandon", "abandon", "abandon", "abandon", "abandon", "zoo",
]
/// Deterministic reference values produced by the offline Node oracle that
/// mirrors scripts/verify-recovery-vector.mjs: the canonical vector's Ed25519
/// private seed and its signature over the custody-check message ("soltempo").
private let canonicalOracleSeedHex = "37df573b3ac4ad5b522e064e25b63ea16bcbe79d449e81a0268d1047948bb445"
private let canonicalOracleSignatureHex = "98dd983c38187cadf4c0b0fed039ca2d1eb05eadb70dbfd73cf3b621bccdd42c36c3005be25dd770dac360562a9a723e17b32f9db1bda4ac888e7f89aa976305"

/// Hex-encodes data so failed comparisons show full byte values.
private func hex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

final class FixtureBundleMarker {}

/// Loads the public recovery vector from the test bundle.
private enum Fixtures {
    struct Vector {
        let words: [String]
        let address: String
    }

    static func recoveryVector() throws -> Vector {
        let bundle = Bundle(for: FixtureBundleMarker.self)
        let url = try #require(bundle.url(forResource: "recovery-v1", withExtension: "json"))
        let data = try Data(contentsOf: url)
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        return Vector(words: payload.mnemonic.split(separator: " ").map(String.init), address: payload.expectedAddress)
    }

    private struct Payload: Decodable {
        let mnemonic: String
        let expectedAddress: String
    }
}

/// Fixed entropy so wallet generation is deterministic in tests.
private struct FixedEntropySource: EntropySource {
    let bytes: Data

    func randomBytes(count: Int) throws -> Data {
        precondition(count == bytes.count, "The fixed entropy source supports one size")
        return bytes
    }
}

/// Store double that models a locked device and an explicit unlock.
private struct LockableStore: SigningKeyStore {
    private struct Slot: Sendable {
        var locked = true
        var key: SigningKey?
    }

    private let state = OSAllocatedUnfairLock(initialState: Slot())

    var isLocked: Bool {
        state.withLock { $0.locked }
    }

    func unlock() {
        state.withLock { $0.locked = false }
    }

    func add(_ key: SigningKey) throws {
        try state.withLock { slot in
            if slot.locked { throw WalletError.locked }
            guard slot.key == nil else { throw WalletError.slotOccupied }
            slot.key = key
        }
    }

    func load() throws -> SigningKey? {
        try state.withLock { slot in
            if slot.locked { throw WalletError.locked }
            return slot.key
        }
    }

    func remove() throws {
        try state.withLock { slot in
            if slot.locked { throw WalletError.locked }
            slot.key = nil
        }
    }
}

/// Store double whose write path fails once failures are armed.
private struct FlakyStore: SigningKeyStore {
    private struct Slot: Sendable {
        var armed = false
        var backing: InMemorySigningKeyStore = InMemorySigningKeyStore()
    }

    private let state = OSAllocatedUnfairLock(initialState: Slot())

    func armFailures() {
        state.withLock { $0.armed = true }
    }

    func add(_ key: SigningKey) throws {
        try state.withLock { slot in
            guard !slot.armed else { throw WalletError.storageFailed("simulated storage failure") }
            try slot.backing.add(key)
        }
    }

    func load() throws -> SigningKey? {
        try state.withLock { try $0.backing.load() }
    }

    func remove() throws {
        try state.withLock { try $0.backing.remove() }
    }
}

@Suite("Wallet custody and recovery")
struct WalletTests {
    private let message = ApprovedMessage(data: Data("soltempo".utf8), purpose: "custody check")

    @Test("Recovery derives the canonical address from the public vector")
    func recoversCanonicalAddress() throws {
        let vector = try Fixtures.recoveryVector()
        let key = try RecoveryDerivation.derive(words: vector.words)
        #expect(key.address.value == vector.address)
        #expect(key.address.value == canonicalAddress)
    }

    @Test("A checksum failure is rejected before the key slot is touched")
    func testChecksumFailureDoesNotInstallKey() async throws {
        let store = InMemorySigningKeyStore()
        let wallet = WalletActor(store: store)

        await #expect(throws: WalletError.invalidMnemonic) {
            try await wallet.recover(words: checksumCorruptedWords)
        }
        #expect(try store.load() == nil)
        #expect(store.addSuccessCount == 0)
    }

    @Test("A confirmed new wallet recovers to the same address in an empty store")
    func testNewWalletRecoversSameAddressInEmptyStore() async throws {
        let firstStore = InMemorySigningKeyStore()
        let firstWallet = WalletActor(store: firstStore, entropySource: FixedEntropySource(bytes: alternateEntropy))

        let challenge = try await firstWallet.create()
        #expect(challenge.words == alternateWords)
        #expect(challenge.address.value == alternateAddress)
        let installed = try await firstWallet.confirmBackup(challenge)
        #expect(installed.value == alternateAddress)

        let emptyStore = InMemorySigningKeyStore()
        let secondWallet = WalletActor(store: emptyStore)
        let recovered = try await secondWallet.recover(words: challenge.words)
        #expect(recovered.value == alternateAddress)
    }

    @Test("A locked store surfaces a locked state that can retry after unlock")
    func testLockedKeychainCanRetryAfterUnlock() async throws {
        let vector = try Fixtures.recoveryVector()
        let store = LockableStore()
        let wallet = WalletActor(store: store)

        await #expect(throws: WalletError.locked) {
            try await wallet.recover(words: vector.words)
        }
        #expect(store.isLocked)

        store.unlock()
        let address = try await wallet.recover(words: vector.words)
        #expect(address.value == canonicalAddress)
        let signature = try await wallet.sign(message)
        #expect(signature.bytes.count == 64)
    }

    @Test("Onboarding attempts preserve the active wallet")
    func activeWalletSurvivesOnboardingAttempts() async throws {
        let vector = try Fixtures.recoveryVector()
        let store = InMemorySigningKeyStore()
        let wallet = WalletActor(store: store)
        let installed = try await wallet.recover(words: vector.words)
        let stored = try #require(try store.load())
        #expect(stored.address == installed)
        #expect(hex(stored.rawRepresentation) == canonicalOracleSeedHex)

        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: stored.publicKey)
        let original = try await wallet.sign(message)
        #expect(publicKey.isValidSignature(original.bytes, for: message.data))
        #expect(hex(original.bytes) == canonicalOracleSignatureHex)

        await #expect(throws: WalletError.slotOccupied) {
            try await wallet.create()
        }
        await #expect(throws: WalletError.slotOccupied) {
            try await wallet.recover(words: vector.words)
        }
        await #expect(throws: WalletError.slotOccupied) {
            try await wallet.recover(words: alternateWords)
        }
        #expect(try await wallet.activeAddress() == installed)

        let repeated = try await wallet.sign(message)
        #expect(publicKey.isValidSignature(repeated.bytes, for: message.data))
        #expect(hex(repeated.bytes) == hex(original.bytes))
        #expect(hex(repeated.bytes) == canonicalOracleSignatureHex)
    }

    @Test("A simulated storage failure preserves the active key")
    func storageFailurePreservesActiveKey() async throws {
        let vector = try Fixtures.recoveryVector()
        let store = FlakyStore()
        let wallet = WalletActor(store: store)
        let installed = try await wallet.recover(words: vector.words)
        let stored = try #require(try store.load())
        #expect(stored.address == installed)
        #expect(hex(stored.rawRepresentation) == canonicalOracleSeedHex)

        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: stored.publicKey)
        let original = try await wallet.sign(message)
        #expect(publicKey.isValidSignature(original.bytes, for: message.data))

        store.armFailures()
        await #expect(throws: WalletError.storageFailed("simulated storage failure")) {
            try await wallet.recover(words: alternateWords)
        }
        #expect(try await wallet.activeAddress() == installed)

        let repeated = try await wallet.sign(message)
        #expect(publicKey.isValidSignature(repeated.bytes, for: message.data))
        #expect(hex(repeated.bytes) == hex(original.bytes))
        #expect(hex(repeated.bytes) == canonicalOracleSignatureHex)
    }

    @Test("Concurrent onboarding installs exactly one key")
    func concurrentOnboardingInstallsExactlyOneKey() async throws {
        let vector = try Fixtures.recoveryVector()
        let store = InMemorySigningKeyStore()
        let firstWallet = WalletActor(store: store)
        let secondWallet = WalletActor(store: store)

        let firstTask = Task<WalletAddress, Error> { try await firstWallet.recover(words: vector.words) }
        let secondTask = Task<WalletAddress, Error> { try await secondWallet.recover(words: vector.words) }
        let firstOutcome = await firstTask.result
        let secondOutcome = await secondTask.result
        let outcomes = [firstOutcome, secondOutcome]

        let successes = outcomes.compactMap { try? $0.get() }
        let failures = outcomes.compactMap { outcome -> WalletError? in
            if case .failure(let error as WalletError) = outcome { return error }
            return nil
        }
        #expect(successes.count == 1)
        #expect(successes.first?.value == canonicalAddress)
        #expect(failures == [.slotOccupied])
        #expect(store.addSuccessCount == 1)
        #expect(try await firstWallet.activeAddress() == successes.first)
    }

    @Test("Cancelling a backup leaves the slot empty and onboarding unblocked")
    func cancelledBackupLeavesSlotEmpty() async throws {
        let store = InMemorySigningKeyStore()
        let wallet = WalletActor(store: store, entropySource: FixedEntropySource(bytes: alternateEntropy))

        let challenge = try await wallet.create()
        #expect(try await wallet.activeAddress() == nil)
        await wallet.discardBackup(challenge)
        #expect(try await wallet.activeAddress() == nil)

        let restarted = try await wallet.create()
        let installed = try await wallet.confirmBackup(restarted)
        #expect(installed.value == alternateAddress)
    }

    @Test("A new wallet installs only after backup confirmation")
    func createInstallsOnlyAfterBackupConfirmation() async throws {
        let store = InMemorySigningKeyStore()
        let wallet = WalletActor(store: store, entropySource: FixedEntropySource(bytes: alternateEntropy))

        let firstChallenge = try await wallet.create()
        let secondChallenge = try await wallet.create()
        #expect(firstChallenge != secondChallenge)
        await wallet.discardBackup(firstChallenge)
        let installed = try await wallet.confirmBackup(secondChallenge)
        #expect(installed.value == alternateAddress)

        await #expect(throws: WalletError.noPendingBackup) {
            try await wallet.confirmBackup(secondChallenge)
        }
    }

    @Test("Removal retains the key until explicit confirmation")
    func removalRequiresExplicitConfirmation() async throws {
        let vector = try Fixtures.recoveryVector()
        let store = InMemorySigningKeyStore()
        let wallet = WalletActor(store: store)
        let installed = try await wallet.recover(words: vector.words)

        let request = try await wallet.requestRemoval()
        #expect(request.address == installed)
        #expect(try await wallet.activeAddress() == installed)
        _ = try await wallet.sign(message)

        try await wallet.confirmRemoval(request)
        #expect(try await wallet.activeAddress() == nil)
        await #expect(throws: WalletError.noWallet) {
            try await wallet.sign(message)
        }
        await #expect(throws: WalletError.noRemovalRequest) {
            try await wallet.confirmRemoval(request)
        }

        let recovered = try await wallet.recover(words: vector.words)
        #expect(recovered == installed)
    }

    @Test("The Keychain item is device-only and never synchronized")
    func keychainItemIsDeviceOnlyAndNotSynchronized() throws {
        let vector = try Fixtures.recoveryVector()
        let store = KeychainSigningKeyStore(service: "com.soltempo.app.tests", account: "wallet-tests")
        defer { try? store.remove() }
        try? store.remove()

        let key = try RecoveryDerivation.derive(words: vector.words)
        try store.add(key)

        let attributes = try #require(try store.storedItemAttributes)
        #expect(attributes.accessibility == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        #expect(attributes.synchronizable == false)
        #expect(try store.holdsSynchronizableItem == false)
        #expect(try store.load()?.address == key.address)
    }
}
