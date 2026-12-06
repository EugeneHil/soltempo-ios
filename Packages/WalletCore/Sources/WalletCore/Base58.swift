import Foundation

/// Base58 (Bitcoin alphabet) encoding as used for Solana addresses.
public enum Base58 {
    private static let alphabet = Array("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz")

    public static func encode(_ data: Data) -> String {
        var bytes = [UInt8](data)
        var leadingZeros = 0
        while leadingZeros < bytes.count, bytes[leadingZeros] == 0 {
            leadingZeros += 1
        }

        // Repeated division of the big-endian number by 58, collecting remainders.
        var encoded: [UInt8] = []
        var start = leadingZeros
        while start < bytes.count {
            var remainder: UInt16 = 0
            for index in start..<bytes.count {
                let digit = UInt16(bytes[index]) + remainder * 256
                bytes[index] = UInt8(digit / 58)
                remainder = digit % 58
            }
            while start < bytes.count, bytes[start] == 0 {
                start += 1
            }
            encoded.append(UInt8(remainder))
        }

        let leadingOnes = Array(repeating: alphabet[0], count: leadingZeros)
        return String(leadingOnes + encoded.reversed().map { alphabet[Int($0)] })
    }

    /// Decodes base58 (Bitcoin alphabet) text, or nil on any non-alphabet
    /// character. The inverse of `encode`.
    public static func decode(_ text: String) -> Data? {
        var bytes: [UInt8] = []
        var index = text.startIndex
        var leadingZeros = 0
        while index < text.endIndex, text[index] == "1" {
            leadingZeros += 1
            index = text.index(after: index)
        }
        while index < text.endIndex {
            guard let digit = alphabet.firstIndex(of: text[index]) else { return nil }
            var carry = digit
            for position in 0..<bytes.count {
                carry += Int(bytes[position]) * 58
                bytes[position] = UInt8(carry & 0xFF)
                carry >>= 8
            }
            while carry > 0 {
                bytes.append(UInt8(carry & 0xFF))
                carry >>= 8
            }
            index = text.index(after: index)
        }
        return Data(repeating: 0, count: leadingZeros) + Data(bytes.reversed())
    }
}
