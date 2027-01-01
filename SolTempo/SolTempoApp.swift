import SwiftUI
import WalletCore

@main
struct SolTempoApp: App {
    @State private var walletModel: RecoveryViewModel
    @State private var flowModel: TransactionFlowModel
    @State private var replaying = false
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
                if replaying {
                    NavigationStack {
                        OfflineReplayView()
                            .toolbar {
                                Button("Exit replay") { replaying = false }
                            }
                    }
                } else if case .active(let address) = walletModel.phase {
                    TabView(selection: Binding(get: { flowModel.tab }, set: { flowModel.selectTab($0) })) {
                        NavigationStack { StakeView(flow: flowModel, walletAddress: address) }
                            .tag(TransactionFlowModel.Tab.stake)
                            .tabItem { Label("Stake", systemImage: "building.columns") }
                        NavigationStack { QuoteView(flow: flowModel, walletAddress: address) }
                            .tag(TransactionFlowModel.Tab.compose)
                            .tabItem { Label("Compose", systemImage: "square.and.pencil") }
                        WalletView(model: walletModel) { replaying = true }
                            .tag(TransactionFlowModel.Tab.wallet)
                            .tabItem { Label("Wallet", systemImage: "wallet.bifold") }
                    }
                } else {
                    WalletView(model: walletModel) { replaying = true }
                }
            }
            .task(id: scenePhase == .active && !replaying ? flowModel.pollRevision : nil) {
                guard scenePhase == .active, !replaying else { return }
                await flowModel.poll()
            }
            .onChange(of: activeWalletAddress) { flowModel.invalidateReview() }
        }
    }

    private var activeWalletAddress: WalletAddress? {
        guard case .active(let address) = walletModel.phase else { return nil }
        return address
    }
}
