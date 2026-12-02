import Foundation
import Security

/// Source of cryptographically secure entropy for wallet generation.
public protocol EntropySource: Sendable {
    func randomBytes(count: Int) throws -> Data
}

/// System entropy through SecRandomCopyBytes.
public struct SystemEntropySource: EntropySource {
    public init() {}

    public func randomBytes(count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else {
            throw WalletError.derivationFailed("SecRandomCopyBytes failed with status \(status)")
        }
        return Data(bytes)
    }
}
