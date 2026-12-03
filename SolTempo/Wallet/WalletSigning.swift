import Foundation
import WalletCore

/// The signing surface transaction services depend on. It keeps the signer out
/// of their concrete types and lets tests count signing requests; quoting and
/// reconciliation must never sign without explicit approval.
protocol WalletSigning: Sendable {
    /// Signs an approved message with the stored key.
    func sign(_ message: ApprovedMessage) async throws -> Signature
    /// The active wallet address, or nil when no wallet is installed.
    func activeAddress() async throws -> WalletAddress?
}

extension WalletActor: WalletSigning {}
