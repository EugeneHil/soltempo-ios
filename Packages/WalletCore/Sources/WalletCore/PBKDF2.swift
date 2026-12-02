import CommonCrypto
import Foundation

/// PBKDF2 key derivation built on the platform's CommonCrypto implementation.
enum PBKDF2 {
    /// Derives `keyLength` bytes with PBKDF2-HMAC-SHA512 over the given rounds.
    static func derive(password: String, salt: String, rounds: Int, keyLength: Int) throws -> Data {
        var derivedKey = [UInt8](repeating: 0, count: keyLength)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            password,
            password.lengthOfBytes(using: .utf8),
            salt,
            salt.lengthOfBytes(using: .utf8),
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512),
            UInt32(rounds),
            &derivedKey,
            keyLength
        )
        guard status == kCCSuccess else {
            throw WalletError.derivationFailed("CCKeyDerivationPBKDF failed with status \(status)")
        }
        return Data(derivedKey)
    }
}
