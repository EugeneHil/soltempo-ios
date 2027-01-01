import Foundation
import SwiftUI
import Testing
import WalletCore
import os
@testable import SolTempo

/// Deterministic constants shared with WalletTests, cross-checked against the
/// offline Node reference verifier (`scripts/verify-recovery-vector.mjs`).
private let canonicalWords = [
    "abandon", "abandon", "abandon", "abandon", "abandon", "abandon",
    "abandon", "abandon", "abandon", "abandon", "abandon", "about",
]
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

    func lock() { state.withLock { $0.locked = true } }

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
        var backing = InMemorySigningKeyStore()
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

@Suite("Recovery view model custody flow")
@MainActor
struct RecoveryViewModelTests {
    /// The backup challenge carried by a `.backup` or `.confirm` phase, if any.
    private func backupChallenge(of phase: RecoveryViewModel.Phase) -> BackupChallenge? {
        if case .backup(let challenge) = phase { return challenge }
        if case .confirm(let challenge) = phase { return challenge }
        return nil
    }

    @Test("A zero balance is distinct from a network failure")
    func balanceIsDistinctFromFailure() async throws {
        let wallet = WalletActor(store: InMemorySigningKeyStore())
        let address = try await wallet.recover(words: canonicalWords)
        let model = RecoveryViewModel(wallet: wallet)
        await model.loadInitialState()
        await model.refreshBalance(for: address) { _ in 0 }
        #expect(model.balance == .available(0))
        await model.refreshBalance(for: address) { _ in throw DevnetRPCError.transportFailed("offline") }
        #expect(model.balance == .unavailable)
        await model.refreshBalance(for: address) { _ in 123_456_789 }
        #expect(model.balance == .available(123_456_789))
    }

    @Test("A cold start shows the installed wallet")
    func coldStartShowsActiveWallet() async throws {
        let store = InMemorySigningKeyStore()
        let wallet = WalletActor(store: store)
        let installed = try await wallet.recover(words: canonicalWords)
        let model = RecoveryViewModel(wallet: wallet)

        await model.loadInitialState()

        #expect(model.phase == .active(installed))
        #expect(model.errorMessage == nil)
    }

    @Test("A cold start on an empty store offers onboarding")
    func coldStartShowsEmptyOnboarding() async throws {
        let model = RecoveryViewModel(wallet: WalletActor(store: InMemorySigningKeyStore()))

        await model.loadInitialState()

        #expect(model.phase == .empty)
    }

    @Test("Confirmed removal clears the installed wallet and returns to onboarding")
    func confirmedRemovalReturnsToOnboarding() async throws {
        let wallet = WalletActor(store: InMemorySigningKeyStore())
        _ = try await wallet.recover(words: canonicalWords)
        let model = RecoveryViewModel(wallet: wallet)
        await model.loadInitialState()

        await model.removeWallet()

        #expect(model.phase == .empty)
        #expect(try await wallet.activeAddress() == nil)
    }

    @Test("A cold start with a locked store surfaces the locked phase")
    func coldStartWithLockedStoreSurfacesLockedPhase() async throws {
        let model = RecoveryViewModel(wallet: WalletActor(store: LockableStore()))

        await model.loadInitialState()

        #expect(model.phase == .locked)
        #expect(model.errorMessage != nil)
    }

    @Test("Creating a wallet shows backup words without installing the key")
    func createFlowShowsBackupWithoutInstalling() async throws {
        let store = InMemorySigningKeyStore()
        let wallet = WalletActor(store: store, entropySource: FixedEntropySource(bytes: alternateEntropy))
        let model = RecoveryViewModel(wallet: wallet)

        await model.startCreate()

        let challenge = try #require(backupChallenge(of: model.phase))
        #expect(challenge.words == alternateWords)
        #expect(challenge.address.value == alternateAddress)
        #expect(try await wallet.activeAddress() == nil)
    }

    @Test("Cancelling a backup clears transient state and onboarding can restart")
    func cancelBackupClearsTransientStateAndAllowsReopen() async throws {
        let store = InMemorySigningKeyStore()
        let wallet = WalletActor(store: store, entropySource: FixedEntropySource(bytes: alternateEntropy))
        let model = RecoveryViewModel(wallet: wallet)

        await model.startCreate()
        let first = try #require(backupChallenge(of: model.phase))
        #expect(try await wallet.activeAddress() == nil)

        await model.cancelBackup()
        #expect(model.phase == .empty)
        #expect(model.recoveryInput.isEmpty)
        #expect(model.errorMessage == nil)
        #expect(try await wallet.activeAddress() == nil)

        await model.startCreate()
        let second = try #require(backupChallenge(of: model.phase))
        #expect(second != first)

        model.beginBackupConfirmation()
        #expect(model.phase == .confirm(second))
        model.backupAnswers = model.backupIndices.map { second.words[$0] }
        await model.confirmBackup()
        #expect(model.phase == .active(WalletAddress(alternateAddress)))
        #expect(try await wallet.activeAddress()?.value == alternateAddress)
    }

    @Test("Cancelling during confirmation expires the session and installs nothing")
    func cancellingConfirmationDiscardsChallenge() async throws {
        let store = InMemorySigningKeyStore()
        let wallet = WalletActor(store: store, entropySource: FixedEntropySource(bytes: alternateEntropy))
        let model = RecoveryViewModel(wallet: wallet)

        await model.startCreate()
        let challenge = try #require(backupChallenge(of: model.phase))
        model.beginBackupConfirmation()
        #expect(model.phase == .confirm(challenge))
        model.backupAnswers = model.backupIndices.map { challenge.words[$0] }
        await model.cancelBackup()
        #expect(model.backupAnswers.isEmpty)
        #expect(model.backupIndices.isEmpty)
        #expect(model.phase == .empty)
        #expect(try await wallet.activeAddress() == nil)

        await model.confirmBackup()
        #expect(try await wallet.activeAddress() == nil)
        #expect(model.errorMessage != nil)
    }

    @Test("Confirming the backup installs the wallet and activates it")
    func confirmBackupInstallsAndActivates() async throws {
        let store = InMemorySigningKeyStore()
        let wallet = WalletActor(store: store, entropySource: FixedEntropySource(bytes: alternateEntropy))
        let model = RecoveryViewModel(wallet: wallet)

        await model.startCreate()
        let challenge = try #require(backupChallenge(of: model.phase))
        model.beginBackupConfirmation()
        #expect(Set(model.backupIndices).count == 3)
        model.backupAnswers = ["wrong", "wrong", "wrong"]
        await model.confirmBackup()
        #expect(model.phase == .confirm(challenge))
        #expect(try await wallet.activeAddress() == nil)
        #expect(model.errorMessage != nil)
        model.backupAnswers = model.backupIndices.map { challenge.words[$0] }
        await model.confirmBackup()
        #expect(model.backupAnswers.isEmpty)

        #expect(model.phase == .active(WalletAddress(alternateAddress)))
        #expect(model.errorMessage == nil)
        #expect(try await wallet.activeAddress()?.value == alternateAddress)
    }

    @Test("Unlocking a paused confirmation requires fresh answers")
    func unlockResumesConfirmation() async throws {
        let store = LockableStore()
        store.unlock()
        let wallet = WalletActor(store: store, entropySource: FixedEntropySource(bytes: alternateEntropy))
        let model = RecoveryViewModel(wallet: wallet)
        await model.startCreate()
        let challenge = try #require(backupChallenge(of: model.phase))
        model.beginBackupConfirmation()
        model.backupAnswers = model.backupIndices.map { challenge.words[$0] }
        store.lock()
        await model.confirmBackup()
        #expect(model.phase == .locked)
        #expect(model.backupAnswers.allSatisfy { $0.isEmpty })
        store.unlock()
        await model.retryAfterUnlock()
        #expect(model.phase == .confirm(challenge))
        #expect(try await wallet.activeAddress() == nil)
    }

    @Test("Recovery with valid words installs the wallet and clears input")
    func recoveryInstallsWalletFromValidWords() async throws {
        let store = InMemorySigningKeyStore()
        let wallet = WalletActor(store: store)
        let model = RecoveryViewModel(wallet: wallet)

        model.startRecovery()
        #expect(model.phase == .recovery)
        model.recoveryInput = "  \(canonicalWords.joined(separator: " "))  "
        await model.submitRecoveryWords()

        #expect(model.phase == .active(WalletAddress(canonicalAddress)))
        #expect(model.recoveryInput.isEmpty)
        #expect(model.errorMessage == nil)
        #expect(try await wallet.activeAddress()?.value == canonicalAddress)
    }

    @Test("Invalid recovery words show an error and leave the slot empty")
    func invalidRecoveryWordsShowErrorAndPreserveEmptySlot() async throws {
        let store = InMemorySigningKeyStore()
        let wallet = WalletActor(store: store)
        let model = RecoveryViewModel(wallet: wallet)

        model.startRecovery()
        model.recoveryInput = checksumCorruptedWords.joined(separator: " ")
        await model.submitRecoveryWords()

        #expect(model.phase == .recovery)
        #expect(model.errorMessage != nil)
        #expect(try await wallet.activeAddress() == nil)
        #expect(store.addSuccessCount == 0)
    }

    @Test("A locked device during recovery surfaces a locked state and retries after unlock")
    func lockedRecoveryRetriesAfterUnlock() async throws {
        let store = LockableStore()
        let wallet = WalletActor(store: store)
        let model = RecoveryViewModel(wallet: wallet)
        let input = canonicalWords.joined(separator: " ")

        model.startRecovery()
        model.recoveryInput = input
        await model.submitRecoveryWords()
        #expect(model.phase == .locked)
        #expect(model.errorMessage != nil)
        #expect(store.isLocked)

        store.unlock()
        await model.retryAfterUnlock()
        #expect(model.phase == .recovery)
        #expect(model.recoveryInput == input)

        await model.submitRecoveryWords()
        #expect(model.phase == .active(WalletAddress(canonicalAddress)))
        #expect(try await wallet.activeAddress()?.value == canonicalAddress)
    }

    @Test("A locked cold start stays locked until unlock, then offers onboarding")
    func lockedColdStartRetriesToEmpty() async throws {
        let store = LockableStore()
        let wallet = WalletActor(store: store)
        let model = RecoveryViewModel(wallet: wallet)

        await model.loadInitialState()
        #expect(model.phase == .locked)

        store.unlock()
        await model.retryAfterUnlock()
        #expect(model.phase == .empty)
        #expect(model.errorMessage == nil)
    }

    @Test("Onboarding attempts with an active wallet preserve identity and show an error")
    func onboardingAttemptsWithActiveWalletPreserveIdentity() async throws {
        let store = InMemorySigningKeyStore()
        let wallet = WalletActor(store: store)
        _ = try await wallet.recover(words: canonicalWords)
        let model = RecoveryViewModel(wallet: wallet)
        await model.loadInitialState()
        #expect(model.phase == .active(WalletAddress(canonicalAddress)))

        await model.startCreate()
        #expect(model.phase == .active(WalletAddress(canonicalAddress)))
        #expect(model.errorMessage != nil)

        model.startRecovery()
        model.recoveryInput = alternateWords.joined(separator: " ")
        await model.submitRecoveryWords()
        #expect(model.phase == .active(WalletAddress(canonicalAddress)))
        #expect(model.errorMessage != nil)
        #expect(try await wallet.activeAddress()?.value == canonicalAddress)
    }

    @Test("A storage failure during recovery preserves the active wallet and shows an error")
    func storageFailureDuringRecoveryPreservesIdentity() async throws {
        let store = FlakyStore()
        let wallet = WalletActor(store: store)
        _ = try await wallet.recover(words: canonicalWords)
        let model = RecoveryViewModel(wallet: wallet)
        await model.loadInitialState()
        #expect(model.phase == .active(WalletAddress(canonicalAddress)))

        store.armFailures()
        model.startRecovery()
        model.recoveryInput = alternateWords.joined(separator: " ")
        await model.submitRecoveryWords()

        #expect(model.phase == .active(WalletAddress(canonicalAddress)))
        #expect(model.errorMessage != nil)
        #expect(try await wallet.activeAddress()?.value == canonicalAddress)
    }

    @Test("Background and inactive scenes obscure sensitive content; active reveals it")
    func scenePhaseControlsSensitiveContentObscuring() {
        let model = RecoveryViewModel(wallet: WalletActor(store: InMemorySigningKeyStore()))

        model.handleScenePhase(.background)
        #expect(model.obscuresSensitiveContent)

        model.handleScenePhase(.inactive)
        #expect(model.obscuresSensitiveContent)

        model.handleScenePhase(.active)
        #expect(!model.obscuresSensitiveContent)
    }
}
