import SwiftUI
import WalletCore

@main
struct SolTempoApp: App {
    @State private var walletModel: RecoveryViewModel

    init() {
        let wallet = WalletActor(store: KeychainSigningKeyStore())
        _walletModel = State(initialValue: RecoveryViewModel(wallet: wallet))
    }

    var body: some Scene {
        WindowGroup {
            WalletView(model: walletModel)
        }
    }
}
