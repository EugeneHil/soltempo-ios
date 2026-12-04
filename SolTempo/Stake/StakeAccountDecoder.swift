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
/// - meta (variants 1 and 2): rent_exempt_reserve u64, lockup { unix_timestamp
///   i64, epoch u64, custodian Pubkey }, authorized { staker Pubkey,
///   withdrawer Pubkey }
/// - stake (variant 2): flags u8, delegation { voter Pubkey, stake u64,
///   activation_epoch u64, deactivation_epoch u64 }, credits_observed u64
///
/// A `deactivation_epoch` of `UInt64.max` decodes to nil. Uninitialized
/// accounts decode to nil: they are not positions. Red skeleton: the decode
/// lands with the green commit.
enum StakeAccountDecoder {
    /// Decodes one account observed at `observedEpoch`, or nil when the
    /// account is uninitialized.
    static func decode(
        address: WalletAddress,
        data: Data,
        observedEpoch: UInt64,
        observedSlot: UInt64?
    ) throws -> StakePosition? {
        throw StakeDecodeError.tooShort(data.count)
    }
}
