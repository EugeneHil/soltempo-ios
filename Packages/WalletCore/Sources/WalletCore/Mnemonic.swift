import CryptoKit
import Foundation

/// BIP-39 mnemonic handling: English wordlist membership, checksum validation,
/// generation from entropy and seed derivation.
public enum Mnemonic {
    /// The recovery contract uses twelve English words with 128 bits of entropy.
    public static let requiredWordCount = 12

    private static let wordlist: [String] = loadWordlist()

    private static func loadWordlist() -> [String] {
        guard let url = Bundle.module.url(forResource: "bip39-english", withExtension: "txt"),
              let raw = try? String(contentsOf: url, encoding: .utf8) else {
            preconditionFailure("WalletCore is missing the packaged BIP-39 English wordlist")
        }
        return raw.split(whereSeparator: \.isNewline).map(String.init)
    }

    /// Validates a twelve-word English BIP-39 mnemonic, including its checksum.
    public static func validate(words: [String]) throws {
        guard words.count == requiredWordCount else { throw WalletError.invalidMnemonic }

        var bits = ""
        bits.reserveCapacity(requiredWordCount * 11)
        for word in words {
            guard let index = wordlist.firstIndex(of: normalized(word)) else {
                throw WalletError.invalidMnemonic
            }
            bits += paddedBinary(index, width: 11)
        }

        let checksumBitCount = requiredWordCount * 11 % 32
        let entropyBitCount = requiredWordCount * 11 - checksumBitCount
        let entropy = bytes(fromBits: String(bits.prefix(entropyBitCount)))
        let digestBits = bitString(of: SHA256.hash(data: entropy))
        guard digestBits.prefix(checksumBitCount) == bits.suffix(checksumBitCount) else {
            throw WalletError.invalidMnemonic
        }
    }

    /// Generates a twelve-word mnemonic from the injected entropy source.
    public static func generate(entropySource: EntropySource = SystemEntropySource()) throws -> [String] {
        let entropy = try entropySource.randomBytes(count: 16)
        return generate(entropy: entropy)
    }

    /// Maps 128 bits of entropy to its twelve-word mnemonic with the BIP-39 checksum.
    public static func generate(entropy: Data) -> [String] {
        precondition(entropy.count == 16, "BIP-39 twelve-word mnemonics need 128 bits of entropy")
        var bits = ""
        bits.reserveCapacity(132)
        for byte in entropy {
            bits += paddedBinary(Int(byte), width: 8)
        }
        let digestBits = bitString(of: SHA256.hash(data: entropy))
        bits += String(digestBits.prefix(4))

        var words: [String] = []
        words.reserveCapacity(requiredWordCount)
        for offset in stride(from: 0, to: bits.count, by: 11) {
            let start = bits.index(bits.startIndex, offsetBy: offset)
            let end = bits.index(start, offsetBy: 11)
            guard let index = Int(bits[start..<end], radix: 2), wordlist.indices.contains(index) else {
                preconditionFailure("BIP-39 bit slicing produced an invalid word index")
            }
            words.append(wordlist[index])
        }
        return words
    }

    /// BIP-39 seed derivation: PBKDF2-HMAC-SHA512 with the "mnemonic" salt prefix.
    /// The caller must validate the words first.
    static func seed(validatedWords: [String], passphrase: String = "") throws -> Data {
        try PBKDF2.derive(
            password: validatedWords.joined(separator: " "),
            salt: "mnemonic" + passphrase,
            rounds: 2048,
            keyLength: 64
        )
    }

    private static func normalized(_ word: String) -> String {
        word.lowercased()
    }

    private static func paddedBinary(_ value: Int, width: Int) -> String {
        let raw = String(value, radix: 2)
        guard raw.count < width else { return raw }
        return String(repeating: "0", count: width - raw.count) + raw
    }

    private static func bitString(of digest: SHA256.Digest) -> String {
        digest.map { paddedBinary(Int($0), width: 8) }.joined()
    }

    private static func bytes(fromBits bits: String) -> Data {
        precondition(bits.count % 8 == 0, "Bit slices must align to bytes")
        var bytes = [UInt8]()
        bytes.reserveCapacity(bits.count / 8)
        let characters = Array(bits)
        for offset in stride(from: 0, to: characters.count, by: 8) {
            var byte: UInt8 = 0
            for bit in characters[offset..<offset + 8] {
                byte = byte << 1 | (bit == "1" ? 1 : 0)
            }
            bytes.append(byte)
        }
        return Data(bytes)
    }
}
