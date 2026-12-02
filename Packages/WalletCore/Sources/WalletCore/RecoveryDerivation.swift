import Foundation

/// Derives the Solana signing identity from a BIP-39 mnemonic per the recovery
/// contract: BIP-39 seed derivation followed by SLIP-0010 Ed25519 at m/44'/501'/0'/0'.
public enum RecoveryDerivation {
    /// Validates the mnemonic and derives its signing key.
    public static func derive(words: [String]) throws -> SigningKey {
        throw WalletError.notImplemented("RecoveryDerivation.derive")
    }

    /// Generates a fresh mnemonic from the injected entropy source and derives its key.
    public static func generate(entropySource: EntropySource = SystemEntropySource()) throws -> (words: [String], key: SigningKey) {
        throw WalletError.notImplemented("RecoveryDerivation.generate")
    }
}
