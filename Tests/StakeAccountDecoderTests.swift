import Foundation
import Testing
import WalletCore
@testable import SolTempo

/// Deterministic 32-byte pubkey fixtures; addresses are their base58 forms.
enum StakeFixture {
    static let stakerBytes: [UInt8] = (0..<32).map { $0 }
    static let withdrawerBytes: [UInt8] = (32..<64).map { $0 }
    static let custodianBytes: [UInt8] = (64..<96).map { $0 }
    static let voterBytes: [UInt8] = (96..<128).map { $0 }

    static var staker: WalletAddress { WalletAddress(Base58.encode(Data(stakerBytes))) }
    static var withdrawer: WalletAddress { WalletAddress(Base58.encode(Data(withdrawerBytes))) }
    static var custodian: WalletAddress { WalletAddress(Base58.encode(Data(custodianBytes))) }
    static var voter: WalletAddress { WalletAddress(Base58.encode(Data(voterBytes))) }

    private static func u32(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    private static func u64(_ value: UInt64) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    private static func i64(_ value: Int64) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    private static func pubkey(_ bytes: [UInt8]) -> Data {
        Data(bytes)
    }

    /// The meta section shared by the initialized and stake variants.
    private static func meta(
        rentExemptReserve: UInt64,
        lockup: StakeLockup?
    ) -> Data {
        var data = u64(rentExemptReserve)
        data.append(pubkey(stakerBytes))
        data.append(pubkey(withdrawerBytes))
        if let lockup {
            data.append(i64(lockup.unixTimestamp))
            data.append(u64(lockup.epoch))
            data.append(pubkey(custodianBytes))
        } else {
            data.append(i64(0))
            data.append(u64(0))
            data.append(pubkey([UInt8](repeating: 0, count: 32)))
        }
        return data
    }

    /// Serialized `StakeStateV2::Initialized` account.
    static func initialized(
        rentExemptReserve: UInt64 = 2_282_880,
        lockup: StakeLockup? = nil
    ) -> Data {
        var data = u32(1)
        data.append(meta(rentExemptReserve: rentExemptReserve, lockup: lockup))
        return data
    }

    /// Serialized `StakeStateV2::Stake` account.
    static func delegated(
        rentExemptReserve: UInt64 = 2_282_880,
        lockup: StakeLockup? = nil,
        stakeLamports: UInt64,
        activationEpoch: UInt64,
        deactivationEpoch: UInt64? = nil
    ) -> Data {
        var data = u32(2)
        data.append(meta(rentExemptReserve: rentExemptReserve, lockup: lockup))
        data.append(pubkey(voterBytes))
        data.append(u64(stakeLamports))
        data.append(u64(activationEpoch))
        data.append(u64(deactivationEpoch ?? UInt64.max))
        data.append(u64(0)) // reserved warmup/cooldown rate
        data.append(u64(0)) // credits observed
        data.append(UInt8(0)) // stake flags
        return data
    }

    /// Serialized uninitialized account.
    static func uninitialized() -> Data {
        u32(0)
    }

    /// Serialized data with a variant the decoder must reject.
    static func unknownVariant(_ variant: UInt32) -> Data {
        var data = u32(variant)
        data.append(Data(repeating: 0, count: 120))
        return data
    }
}

@Suite("Stake account decoding")
struct StakeAccountDecoderTests {
    @Test("An initialized account decodes without a delegation")
    func decodesAnInitializedAccount() throws {
        let data = StakeFixture.initialized(rentExemptReserve: 2_282_880)
        let position = try StakeAccountDecoder.decode(
            address: WalletAddress("Init111111111111111111111111111111111111"),
            data: data,
            observedEpoch: 10,
            observedSlot: 500
        )

        let decoded = try #require(position)
        #expect(decoded.address.value == "Init111111111111111111111111111111111111")
        #expect(decoded.staker == StakeFixture.staker)
        #expect(decoded.withdrawer == StakeFixture.withdrawer)
        #expect(decoded.lockup == nil)
        #expect(decoded.rentExemptReserveLamports == 2_282_880)
        #expect(decoded.delegation == nil)
        #expect(decoded.observedEpoch == 10)
        #expect(decoded.observedSlot == 500)
        #expect(decoded.activation == .inactive)
        #expect(decoded.effectiveStakeLamports == 0)
    }

    @Test("An active delegation decodes with its voter, stake and nil deactivation")
    func decodesAnActiveDelegation() throws {
        let data = StakeFixture.delegated(
            stakeLamports: 3_000_000_000,
            activationEpoch: 10
        )
        let position = try StakeAccountDecoder.decode(
            address: WalletAddress("Stk1111111111111111111111111111111111111"),
            data: data,
            observedEpoch: 12,
            observedSlot: nil
        )

        let decoded = try #require(position)
        let delegation = try #require(decoded.delegation)
        #expect(delegation.voter == StakeFixture.voter)
        #expect(delegation.stakeLamports == 3_000_000_000)
        #expect(delegation.activationEpoch == 10)
        #expect(delegation.deactivationEpoch == nil)
        #expect(decoded.activation == .active)
        #expect(decoded.effectiveStakeLamports == 3_000_000_000)
    }

    @Test("A deactivating delegation stays locked; a passed cooldown unlocks")
    func distinguishesDeactivatingFromInactive() throws {
        let data = StakeFixture.delegated(
            stakeLamports: 4_000_000_000,
            activationEpoch: 1,
            deactivationEpoch: 5
        )

        let cooling = try #require(try StakeAccountDecoder.decode(
            address: WalletAddress("Stk1111111111111111111111111111111111111"),
            data: data,
            observedEpoch: 5,
            observedSlot: nil
        ))
        #expect(cooling.activation == .deactivating)
        #expect(cooling.effectiveStakeLamports == 4_000_000_000)

        let cooled = try #require(try StakeAccountDecoder.decode(
            address: WalletAddress("Stk1111111111111111111111111111111111111"),
            data: data,
            observedEpoch: 6,
            observedSlot: nil
        ))
        #expect(cooled.activation == .inactive)
        #expect(cooled.effectiveStakeLamports == 0)
    }

    @Test("Uninitialized accounts decode to nil")
    func uninitializedAccountsDecodeToNil() throws {
        let position = try StakeAccountDecoder.decode(
            address: WalletAddress("Zero111111111111111111111111111111111111"),
            data: StakeFixture.uninitialized(),
            observedEpoch: 10,
            observedSlot: nil
        )
        #expect(position == nil)
    }

    @Test("Malformed accounts throw precise decode errors")
    func malformedAccountsThrow() throws {
        #expect(throws: StakeDecodeError.tooShort(2)) {
            try StakeAccountDecoder.decode(
                address: WalletAddress("Bad1111111111111111111111111111111111111"),
                data: Data([0x02, 0x00]),
                observedEpoch: 10,
                observedSlot: nil
            )
        }
        #expect(throws: StakeDecodeError.unknownVariant(9)) {
            try StakeAccountDecoder.decode(
                address: WalletAddress("Bad1111111111111111111111111111111111111"),
                data: StakeFixture.unknownVariant(9),
                observedEpoch: 10,
                observedSlot: nil
            )
        }
    }
}
