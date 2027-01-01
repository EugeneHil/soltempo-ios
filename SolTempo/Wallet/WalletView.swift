import SwiftUI
import WalletCore

/// The wallet custody screen bound to `RecoveryViewModel`. Backup words are
/// shown without selection and recovery input rejects suggestions and
/// automatic capitalization; the whole scene is shielded while the app is not
/// active so app-switcher snapshots never contain secrets.
struct WalletView: View {
    @State private var model: RecoveryViewModel
    @State private var confirmsRemoval = false
    let onReplay: () -> Void
    @Environment(\.scenePhase) private var scenePhase

    init(model: RecoveryViewModel, onReplay: @escaping () -> Void) {
        self.onReplay = onReplay
        _model = State(initialValue: model)
    }

    var body: some View {
        NavigationStack {
            content
                .padding(DesignTokens.padding)
                .navigationTitle("Wallet")
        }
        .task { await model.loadInitialState() }
        .onChange(of: scenePhase) { _, newPhase in
            model.handleScenePhase(newPhase)
        }
        .overlay {
            if model.obscuresSensitiveContent {
                PrivacyShield()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: DesignTokens.spacing) {
            switch model.phase {
            case .empty: onboardingMenu
            case .backup(let challenge): backupWords(challenge)
            case .confirm(let challenge): backupConfirmation(challenge)
            case .recovery: recoveryForm
            case .locked: lockedState
            case .active(let address): activeWallet(address)
            }
            switch model.phase {
            case .empty, .active:
                Button("Offline replay", action: onReplay)
            default:
                EmptyView()
            }
            if let errorMessage = model.errorMessage {
                Text(errorMessage)
                    .font(DesignTokens.captionFont)
                    .foregroundStyle(DesignTokens.errorColor)
            }
        }
    }

    // MARK: Onboarding

    private var onboardingMenu: some View {
        VStack(alignment: .leading, spacing: DesignTokens.spacing) {
            Text("Solana Devnet wallet")
                .font(DesignTokens.sectionTitleFont)
            Text("Create a wallet or restore one from its twelve-word backup phrase. Devnet test SOL only.")
                .font(DesignTokens.bodyFont)
            Button("Create a wallet") { Task { await model.startCreate() } }
                .buttonStyle(.borderedProminent)
            Button("Recover from backup phrase") { model.startRecovery() }
        }
    }

    // MARK: Backup recording and confirmation

    private func backupWords(_ challenge: BackupChallenge) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.spacing) {
            Text("Record your backup phrase")
                .font(DesignTokens.sectionTitleFont)
            Text("Write these twelve words down offline. They are the only way to restore this wallet. Never share or photograph them.")
                .font(DesignTokens.bodyFont)
            Text(challenge.words.joined(separator: " "))
                .font(DesignTokens.monospacedValueFont)
                .textSelection(.disabled)
            Button("I saved my words") { model.beginBackupConfirmation() }
                .buttonStyle(.borderedProminent)
            Button("Cancel") { Task { await model.cancelBackup() } }
        }
    }

    private func backupConfirmation(_ challenge: BackupChallenge) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.spacing) {
            Text("Confirm your backup")
                .font(DesignTokens.sectionTitleFont)
            Text("Confirming installs the wallet \(challenge.address.value) on this device.")
                .font(DesignTokens.bodyFont)
            ForEach(model.backupIndices.indices, id: \.self) { index in
                SecureField("Word \(model.backupIndices[index] + 1)", text: Binding(
                    get: { model.backupAnswers.indices.contains(index) ? model.backupAnswers[index] : "" },
                    set: { value in
                        if model.backupAnswers.indices.contains(index) { model.backupAnswers[index] = value }
                    }
                ))
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Button("Confirm backup") { Task { await model.confirmBackup() } }
                .disabled(model.backupAnswers.contains { $0.isEmpty })
                .buttonStyle(.borderedProminent)
            Button("Cancel") { Task { await model.cancelBackup() } }
        }
    }

    // MARK: Recovery

    private var recoveryForm: some View {
        VStack(alignment: .leading, spacing: DesignTokens.spacing) {
            Text("Restore from backup phrase")
                .font(DesignTokens.sectionTitleFont)
            Text("Type the twelve English words of your backup phrase, separated by spaces.")
                .font(DesignTokens.bodyFont)
            SecureField("twelve words", text: $model.recoveryInput)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Restore wallet") { Task { await model.submitRecoveryWords() } }
                .buttonStyle(.borderedProminent)
                .disabled(model.recoveryInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel") { model.cancelRecovery() }
        }
    }

    // MARK: Locked device

    private var lockedState: some View {
        VStack(alignment: .leading, spacing: DesignTokens.spacing) {
            Text("Device locked")
                .font(DesignTokens.sectionTitleFont)
            Text("The wallet storage is locked. Unlock your device and retry.")
                .font(DesignTokens.bodyFont)
            Button("Retry") { Task { await model.retryAfterUnlock() } }
                .buttonStyle(.borderedProminent)
        }
    }

    // MARK: Active wallet

    private func activeWallet(_ address: WalletAddress) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.spacing) {
            Text("Your wallet")
                .font(DesignTokens.sectionTitleFont)
            Text("Public address (Solana Devnet). Fund it with disposable test SOL:")
                .font(DesignTokens.bodyFont)
            Text(address.value)
                .font(DesignTokens.monospacedValueFont)
                .textSelection(.enabled)
            switch model.balance {
            case .loading:
                ProgressView("Checking Devnet balance")
            case .available(let amount):
                Text("Spendable balance: \(decimalSOL(amount)) SOL")
            case .unavailable:
                Text("Devnet balance unavailable. Try refreshing.")
                    .foregroundStyle(DesignTokens.errorColor)
            }
            Button("Refresh balance") { Task { await model.refreshBalance(for: address) } }
            Button("Remove wallet", role: .destructive) {
                confirmsRemoval = true
            }
            .alert("Remove this wallet from the device?", isPresented: $confirmsRemoval) {
                Button("Cancel", role: .cancel) {}
                Button("Remove wallet", role: .destructive) {
                    Task { await model.removeWallet() }
                }
            } message: {
                Text("You will need your backup phrase to recover this wallet.")
            }
        }
        .task(id: address) { await model.refreshBalance(for: address) }
    }
}

/// Full-screen shield that replaces secret-bearing content in snapshots while
/// the app is backgrounded or inactive.
private struct PrivacyShield: View {
    var body: some View {
        ZStack {
            DesignTokens.shieldColor.ignoresSafeArea()
            Text("SolTempo")
                .font(DesignTokens.sectionTitleFont)
                .foregroundStyle(.primary)
        }
    }
}
