import CryptoKit
import Foundation

/// The final derived Ed25519 signing identity. A value type held only in memory;
/// its raw representation is the only secret material ever handed to a store.
public struct SigningKey: @unchecked Sendable {
    /// The 32-byte Ed25519 seed, matching SLIP-0010's derived private key.
    public let rawRepresentation: Data

    private let privateKey: Curve25519.Signing.PrivateKey

    /// Builds a signing key from a 32-byte Ed25519 seed.
    public init(rawRepresentation: Data) throws {
        self.rawRepresentation = rawRepresentation
        self.privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: rawRepresentation)
    }

    /// The 32-byte Ed25519 public key.
    public var publicKey: Data {
        privateKey.publicKey.rawRepresentation
    }

    /// The Solana address of this key: base58 of the SHA-256 digest of the public key.
    public var address: WalletAddress {
        WalletAddress(Base58.encode(Data(SHA256.hash(data: publicKey))))
    }

    /// Produces a detached Ed25519 signature over the message bytes.
    public func signature(for data: Data) throws -> Signature {
        guard let bytes = try privateKey.signature(for: data) else {
            throw WalletError.signingFailed("Ed25519 signing produced no signature")
        }
        return Signature(bytes: bytes)
    }
}
