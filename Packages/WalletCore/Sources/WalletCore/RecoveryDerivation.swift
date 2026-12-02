import CryptoKit
import Foundation

/// Derives the Solana signing identity from a BIP-39 mnemonic per the recovery
/// contract: BIP-39 seed derivation followed by SLIP-0010 Ed25519 at m/44'/501'/0'/0'.
public enum RecoveryDerivation {
    /// Hardened path segments of the Solana default account: m/44'/501'/0'/0'.
    private static let derivationPath: [UInt32] = [44, 501, 0, 0]
    private static let ed25519SeedHMACKey = Data("ed25519 seed".utf8)

    /// Validates the mnemonic and derives its signing key.
    public static func derive(words: [String]) throws -> SigningKey {
        try Mnemonic.validate(words: words)
        let seed = try Mnemonic.seed(validatedWords: words)
        return try SigningKey(rawRepresentation: privateKeySeed(from: seed))
    }

    /// Generates a fresh mnemonic from the injected entropy source and derives its key.
    public static func generate(entropySource: EntropySource = SystemEntropySource()) throws -> (words: [String], key: SigningKey) {
        let words = try Mnemonic.generate(entropySource: entropySource)
        let seed = try Mnemonic.seed(validatedWords: words)
        let key = try SigningKey(rawRepresentation: privateKeySeed(from: seed))
        return (words, key)
    }

    /// SLIP-0010 Ed25519 private key for the fully hardened derivation path.
    /// Master node: HMAC-SHA512 with the literal key "ed25519 seed"; each hardened
    /// child mixes 0x00, the parent key and the parent chain code into the next HMAC.
    private static func privateKeySeed(from seed: Data) -> Data {
        var node = HMAC<SHA512>.authenticationCode(for: seed, using: SymmetricKey(data: ed25519SeedHMACKey))
        for segment in derivationPath {
            var data = Data(capacity: 37)
            data.append(0)
            data.append(contentsOf: node.prefix(32))
            let index = segment | 0x8000_0000
            withUnsafeBytes(of: index.bigEndian) { buffer in
                data.append(contentsOf: buffer)
            }
            node = HMAC<SHA512>.authenticationCode(for: data, using: SymmetricKey(data: Data(node.suffix(32))))
        }
        return Data(node.prefix(32))
    }
}
