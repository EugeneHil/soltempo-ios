import Observation
import SwiftUI
import WalletCore

/// Drives the wallet custody screen: create, backup, confirm, recover and
/// locked states over an injected wallet service. The view model runs on the
/// main actor, keeps transient secrets only in memory and clears them on
/// cancellation. Red skeleton: the behavior lands with the green commit, and
/// `RecoveryViewModelTests` observes the expected failures against this shell.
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

    private(set) var phase: Phase = .empty
    private(set) var errorMessage: String?
    /// Transient recovery input; cleared on cancellation and completion.
    var recoveryInput: String = ""
    /// True while the app should hide secret-bearing UI in the app switcher.
    private(set) var obscuresSensitiveContent = false

    init(wallet: WalletActor) {
        self.wallet = wallet
    }

    func loadInitialState() async {}

    func startCreate() async {}

    func cancelBackup() {}

    func beginBackupConfirmation() {}

    func confirmBackup() async {}

    func startRecovery() {}

    func cancelRecovery() {}

    func submitRecoveryWords() async {}

    func retryAfterUnlock() async {}

    func handleScenePhase(_ phase: ScenePhase) {}
}
