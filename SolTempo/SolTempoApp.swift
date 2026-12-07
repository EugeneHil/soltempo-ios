import SwiftUI
import WalletCore

@main
struct SolTempoApp: App {
    @State private var walletModel: RecoveryViewModel
    @State private var flowModel: TransactionFlowModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let wallet = WalletActor(store: KeychainSigningKeyStore())
        _walletModel = State(initialValue: RecoveryViewModel(wallet: wallet))
        let rpc = DevnetRPC()
        let pendingStore = FilePendingTransactionStore()
        let quoter = TransactionQuoter(rpc: rpc, wallet: wallet)
        let coordinator = TransactionCoordinator(sender: rpc, wallet: wallet, store: pendingStore)
        _flowModel = State(initialValue: TransactionFlowModel(quoter: quoter, coordinator: coordinator))
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if case .active(let address) = walletModel.phase {
                    TabView {
                        NavigationStack { StakeView(flow: flowModel, walletAddress: address) }
                            .tabItem { Label("Stake", systemImage: "building.columns") }
                        NavigationStack { QuoteView(flow: flowModel, walletAddress: address) }
                            .tabItem { Label("Compose", systemImage: "square.and.pencil") }
                        WalletView(model: walletModel)
                            .tabItem { Label("Wallet", systemImage: "wallet.bifold") }
                    }
                } else {
                    WalletView(model: walletModel)
                }
            }
            .task { await flowModel.reconcile() }
            .onChange(of: activeWalletAddress) { flowModel.invalidateReview() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { await flowModel.reconcile() }
                }
            }
        }
    }

    private var activeWalletAddress: WalletAddress? {
        guard case .active(let address) = walletModel.phase else { return nil }
        return address
    }
}
