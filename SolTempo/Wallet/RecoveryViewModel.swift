import Observation
import SwiftUI
import WalletCore

/// Drives the wallet custody screen: create, backup, confirm, recover and
/// locked states over an injected wallet service. The view model runs on the
/// main actor, keeps transient secrets only in memory and clears them on
/// cancellation. Custody failures preserve the active identity and surface an
/// actionable error; a locked store produces a recoverable locked state.
@MainActor
@Observable
final class RecoveryViewModel {
    /// Visible state of the wallet custody screen.
    enum Phase: Equatable, Sendable {
        /// No wallet is installed; onboarding actions are offered.
        case empty
        /// A freshly generated wallet waits for the owner to record its words.
        case backup(BackupChallenge)
        /// The owner is confirming the recorded backup.
        case confirm(BackupChallenge)
        /// The owner is typing twelve words to restore a wallet.
        case recovery
        /// The key store is locked; unlock the device and retry.
        case locked
        /// A wallet is installed and active.
        case active(WalletAddress)
    }

    private let wallet: WalletActor
    /// The phase to restore after an unlock when a flow was interrupted.
    private var phaseBeforeLock: Phase?

    enum Balance: Equatable {
        case loading
        case available(UInt64)
        case unavailable
    }

    private(set) var balance: Balance = .loading
    private var balanceRevision = 0
    private(set) var backupIndices: [Int] = []
    var backupAnswers: [String] = []
    private(set) var phase: Phase = .empty
    private(set) var errorMessage: String?
    /// Transient recovery input; cleared on cancellation and completion.
    var recoveryInput: String = ""
    /// True while the app should hide secret-bearing UI in the app switcher.
    private(set) var obscuresSensitiveContent = false

    init(wallet: WalletActor) {
        self.wallet = wallet
    }

    func refreshBalance(
        for address: WalletAddress,
        fetch: @Sendable (WalletAddress) async throws -> UInt64 = { try await DevnetRPC().balance(of: $0) }
    ) async {
        guard phase == .active(address) else { return }
        balanceRevision &+= 1
        let revision = balanceRevision
        balance = .loading
        let result: Balance
        do {
            result = .available(try await fetch(address))
        } catch {
            result = .unavailable
        }
        guard revision == balanceRevision, phase == .active(address), !Task.isCancelled else { return }
        balance = result
    }

    // MARK: Cold start

    /// Loads custody state from the store. Cold starts land here.
    func loadInitialState() async {
        errorMessage = nil
        do {
            phase = try await wallet.activeAddress().map(Phase.active) ?? .empty
            phaseBeforeLock = nil
        } catch {
            await applyCustodyError(error)
        }
    }

    // MARK: Create, backup and confirmation

    /// Starts creating a wallet on an empty slot. The key installs only after
    /// the backup confirmation; an occupied slot preserves the active wallet.
    func startCreate() async {
        errorMessage = nil
        do {
            phase = .backup(try await wallet.create())
        } catch {
            await applyCustodyError(error)
        }
    }

    /// Drops the pending backup challenge and returns to onboarding with
    /// cleared transient state, so onboarding can restart cleanly.
    func cancelBackup() async {
        clearBackupAnswers()
        if let challenge = pendingChallenge {
            await wallet.discardBackup(challenge)
        }
        phase = .empty
        errorMessage = nil
        recoveryInput = ""
    }

    /// Moves the recorded backup into its confirmation step.
    func beginBackupConfirmation() {
        guard case .backup(let challenge) = phase else { return }
        backupIndices = Array(challenge.words.indices.shuffled().prefix(3)).sorted()
        backupAnswers = Array(repeating: "", count: backupIndices.count)
        errorMessage = nil
        phase = .confirm(challenge)
    }

    /// Confirms the recorded backup and installs the pending key.
    func confirmBackup() async {
        guard case .confirm(let challenge) = phase, backupIndices.count == 3 else {
            errorMessage = RecoveryErrorText.expiredBackupSession
            return
        }
        let answers = backupAnswers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        backupAnswers = Array(repeating: "", count: backupIndices.count)
        guard answers == backupIndices.map({ challenge.words[$0] }) else {
            errorMessage = "The words do not match. Check your backup and try again."
            return
        }
        errorMessage = nil
        do {
            phase = .active(try await wallet.confirmBackup(challenge))
            clearBackupAnswers()
        } catch {
            await applyCustodyError(error)
        }
    }

    // MARK: Recovery

    /// Opens the recovery form with cleared transient state.
    func startRecovery() {
        recoveryInput = ""
        errorMessage = nil
        phase = .recovery
    }

    /// Closes the recovery form and clears the typed words.
    func cancelRecovery() {
        recoveryInput = ""
        errorMessage = nil
        phase = .empty
    }

    /// Restores a wallet from the typed twelve English words. Failed attempts
    /// preserve the active wallet: when one is installed the view returns to
    /// it with an actionable error, otherwise the form stays open.
    func submitRecoveryWords() async {
        let words = recoveryInput.split(whereSeparator: \.isWhitespace).map(String.init)
        errorMessage = nil
        do {
            let address = try await wallet.recover(words: words)
            recoveryInput = ""
            phase = .active(address)
        } catch {
            await applyCustodyError(error)
        }
    }

    // MARK: Locked device

    /// Re-checks the store after the owner unlocks the device. An empty store
    /// restores the interrupted flow, or plain onboarding after a cold start.
    func retryAfterUnlock() async {
        do {
            let address = try await wallet.activeAddress()
            if let address {
                phase = .active(address)
            } else if case .confirm(let challenge) = phaseBeforeLock {
                phase = .confirm(challenge)
            } else if phaseBeforeLock == .recovery {
                phase = .recovery
            } else {
                phase = .empty
            }
            phaseBeforeLock = nil
            errorMessage = nil
        } catch {
            // Still locked: stay in the locked phase so the owner can retry.
            errorMessage = RecoveryErrorText.lockedDevice
        }
    }

    /// Called only after the owner confirms the destructive wallet action.
    func removeWallet() async {
        guard case .active = phase else { return }
        errorMessage = nil
        do {
            let request = try await wallet.requestRemoval()
            try await wallet.confirmRemoval(request)
            phase = .empty
            balance = .loading
            balanceRevision &+= 1
        } catch {
            await applyCustodyError(error)
        }
    }

    // MARK: Scene phase

    /// Obscures secret-bearing UI while the app is not active, so app-switcher
    /// snapshots never show words or recovery input.
    func handleScenePhase(_ phase: ScenePhase) {
        obscuresSensitiveContent = phase != .active
    }

    private func clearBackupAnswers() {
        backupIndices = []
        backupAnswers = []
    }

    // MARK: Helpers

    /// The backup challenge awaiting confirmation, if any.
    private var pendingChallenge: BackupChallenge? {
        if case .backup(let challenge) = phase { return challenge }
        if case .confirm(let challenge) = phase { return challenge }
        return nil
    }

    /// Maps a custody failure to user-visible state. A locked store switches
    /// to the recoverable locked phase; any other failure keeps the current
    /// identity — when a wallet is installed the view returns to it.
    private func applyCustodyError(_ error: Error) async {
        let custodyError = error as? WalletError ?? .storageFailed("\(error)")
        if case WalletError.locked = custodyError {
            phaseBeforeLock = phase
            phase = .locked
            errorMessage = RecoveryErrorText.lockedDevice
            return
        }
        if let address = try? await wallet.activeAddress() {
            phase = .active(address)
        }
        errorMessage = RecoveryErrorText.text(for: custodyError)
    }
}

/// Actionable custody error copy for the wallet screen.
private enum RecoveryErrorText {
    static let lockedDevice = "The device is locked. Unlock it and retry."
    static let walletAlreadyInstalled = "A wallet is already installed. Remove it first to onboard a different wallet."
    static let invalidWords = "These words do not form a valid backup phrase. Check spelling, order and word count."
    static let expiredBackupSession = "This backup session has expired. Start a new one."
    static let storageFailed = "Storage failed. Your wallet state is unchanged; try again."

    static func text(for error: WalletError) -> String {
        switch error {
        case .locked: lockedDevice
        case .slotOccupied: walletAlreadyInstalled
        case .invalidMnemonic: invalidWords
        case .noPendingBackup: expiredBackupSession
        case .storageFailed: storageFailed
        case .noWallet, .noRemovalRequest, .derivationFailed, .signingFailed:
            storageFailed
        }
    }
}
