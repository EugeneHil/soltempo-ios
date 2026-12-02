import CommonCrypto
import Foundation

/// PBKDF2 key derivation built on the platform's CommonCrypto implementation.
enum PBKDF2 {
    /// Derives `keyLength` bytes with PBKDF2-HMAC-SHA512 over the given rounds.
    /// The password crosses the C boundary as `char*`, the salt as `uint8_t*`,
    /// so both are handed over as explicit byte arrays.
    static func derive(password: String, salt: String, rounds: Int, keyLength: Int) throws -> Data {
        var derivedKey = [UInt8](repeating: 0, count: keyLength)
        let passwordBytes = password.utf8.map { Int8(bitPattern: $0) }
        let saltBytes = Array(salt.utf8)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            passwordBytes,
            passwordBytes.count,
            saltBytes,
            saltBytes.count,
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
