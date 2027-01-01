import Foundation
import WalletCore

/// Failures while decoding serialized stake account data.
enum StakeDecodeError: Error, Equatable {
    case tooShort(Int)
    case unknownVariant(UInt32)
}

/// Decodes serialized native stake accounts into `StakePosition`s.
///
/// Wire layout (Solana stake program, bincode, little-endian):
/// - variant: u32 — 0 uninitialized, 1 initialized, 2 stake
/// - meta (variants 1 and 2): rent_exempt_reserve u64, authorized {
///   staker Pubkey, withdrawer Pubkey }, lockup { unix_timestamp i64,
///   epoch u64, custodian Pubkey }
/// - stake (variant 2): delegation { voter Pubkey, stake u64,
///   activation_epoch u64, deactivation_epoch u64, legacy rate f64 },
///   credits_observed u64, then stake flags u8
///
/// A `deactivation_epoch` of `UInt64.max` decodes to nil. Uninitialized
/// accounts decode to nil: they are not positions.
enum StakeAccountDecoder {
    /// The fixed-size meta section after the u32 variant: rent reserve 8,
    /// staker 32, withdrawer 32, lockup 48.
    private static let metaSize = 120
    static let stakerOffset = 12
    static let withdrawerOffset = 44

    /// Decodes one account observed at `observedEpoch`, or nil when the
    /// account is uninitialized. `lamports` is the account's observed
    /// balance, which the serialized state itself does not carry.
    static func decode(
        address: WalletAddress,
        data: Data,
        observedEpoch: UInt64,
        observedSlot: UInt64?,
        lamports: UInt64 = 0,
        observedUnixTime: Int64? = nil
    ) throws -> StakePosition? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else { throw StakeDecodeError.tooShort(bytes.count) }
        let variant = u32(bytes, 0)
        if variant == 0 { return nil }
        guard variant == 1 || variant == 2 else {
            throw StakeDecodeError.unknownVariant(variant)
        }
        let minimum = 4 + metaSize + (variant == 2 ? 73 : 0)
        guard bytes.count >= minimum else { throw StakeDecodeError.tooShort(bytes.count) }

        var offset = 4
        let rentExemptReserve = u64(bytes, offset)
        offset += 8
        let staker = WalletAddress(Base58.encode(Data(bytes[offset..<(offset + 32)])))
        offset += 32
        let withdrawer = WalletAddress(Base58.encode(Data(bytes[offset..<(offset + 32)])))
        offset += 32
        let lockupTimestamp = i64(bytes, offset)
        offset += 8
        let lockupEpoch = u64(bytes, offset)
        offset += 8
        let custodianBytes = Array(bytes[offset..<(offset + 32)])
        offset += 32

        // An all-zero lockup block means no lockup is configured.
        let lockupInForce = lockupTimestamp != 0
            || lockupEpoch != 0
            || custodianBytes.contains { $0 != 0 }
        let lockup = lockupInForce
            ? StakeLockup(unixTimestamp: lockupTimestamp, epoch: lockupEpoch, custodian: WalletAddress(Base58.encode(Data(custodianBytes))))
            : nil

        var delegation: StakeDelegation?
        if variant == 2 {
            let voter = WalletAddress(Base58.encode(Data(bytes[offset..<(offset + 32)])))
            offset += 32
            let stake = u64(bytes, offset)
            offset += 8
            let activationEpoch = u64(bytes, offset)
            offset += 8
            let deactivationRaw = u64(bytes, offset)
            delegation = StakeDelegation(
                voter: voter,
                stakeLamports: stake,
                activationEpoch: activationEpoch,
                deactivationEpoch: deactivationRaw == UInt64.max ? nil : deactivationRaw
            )
        }

        return StakePosition(
            address: address,
            staker: staker,
            withdrawer: withdrawer,
            lockup: lockup,
            rentExemptReserveLamports: rentExemptReserve,
            balanceLamports: lamports,
            delegation: delegation,
            observedEpoch: observedEpoch,
            observedSlot: observedSlot,
            observedUnixTime: observedUnixTime
        )
    }

    // MARK: Little-endian readers

    private static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
    }

    private static func u64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0..<8 {
            value |= UInt64(bytes[offset + index]) << (8 * index)
        }
        return value
    }

    private static func i64(_ bytes: [UInt8], _ offset: Int) -> Int64 {
        Int64(bitPattern: u64(bytes, offset))
    }
}
