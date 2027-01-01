import Foundation
import Testing
import WalletCore
import os
@testable import SolTempo

// Public, non-secret fixtures: base58 of deterministic byte patterns.
private let wallet = WalletAddress("1thX6LZfHDZZKUs92febYZhYRcXddmzfzF2NvTkPNE")
private let stakeAccount = WalletAddress("3ARMH9zfVCnU2TKiphU4xcEyWdA45fc1sjKEtYMdf3gr")
private let voter = WalletAddress("5KporntzQkHiVMKxnFuUGcwPKhtVdhaFkneEkhnoZi1U")
private let recordedSignature = Signature(bytes: Data((0..<64).map { $0 }))

/// Bundle anchor for the replay fixture.
private final class ReplayBundleAnchor {}

// MARK: - Local doubles (file-private doubles are not visible to sibling files)

/// Signing double that counts requests and returns a stable signature.
private final class CountingWallet: WalletSigning, @unchecked Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)

    func sign(_ message: ApprovedMessage) async throws -> Signature {
        count.withLock { $0 += 1 }
        return recordedSignature
    }

    func activeAddress() async throws -> WalletAddress? { wallet }

    var requestCount: Int {
        count.withLock { $0 }
    }
}

enum ReplayTransportError: Error {
    case interruptedAfterSubmission
}

/// Sending double whose send is interrupted after the journal write, like a
/// dropped connection right after server acceptance.
private final class InterruptedSender: TransactionSending, @unchecked Sendable {
    private let sends = OSAllocatedUnfairLock(initialState: 0)

    func send(_ message: Data) async throws {
        sends.withLock { $0 += 1 }
        throw ReplayTransportError.interruptedAfterSubmission
    }

    func status(of signature: Signature) async throws -> SignatureStatus {
        .notFound
    }

    func historyCoverage(for signature: Signature) async throws -> HistoryCoverage {
        .unavailable
    }

    func currentBlockHeight() async throws -> UInt64 { 100 }

    var sendCount: Int {
        sends.withLock { $0 }
    }
}

/// In-memory journal double.
private final class MemoryJournal: PendingTransactionStore, @unchecked Sendable {
    private let journal: OSAllocatedUnfairLock<[PendingTransactionRecord]> = OSAllocatedUnfairLock(initialState: [])

    func save(_ record: PendingTransactionRecord) throws {
        journal.withLock {
            $0.removeAll { $0.intent.submissionKey == record.intent.submissionKey }
            $0.append(record)
        }
    }

    func records() throws -> [PendingTransactionRecord] {
        journal.withLock { $0 }
    }

    func remove(_ record: PendingTransactionRecord) throws {
        journal.withLock { $0.removeAll { $0 == record } }
    }
}

// MARK: - Fixture helpers

private func makeScript() throws -> ReplayScript {
    let bundle = Bundle(for: ReplayBundleAnchor.self)
    let url = try #require(bundle.url(forResource: "stake-replay-v1", withExtension: "json"))
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(ReplayScript.self, from: Data(contentsOf: url))
}

/// The recorded deactivate operation of the scenario.
private func makeDeactivateRecord(fee: UInt64?) -> PendingTransactionRecord {
    let intent = TransactionIntent(
        action: .deactivateStake,
        amountLamports: 4_000_000_000,
        source: wallet,
        destination: stakeAccount
    )
    return PendingTransactionRecord(
        intent: intent,
        signature: recordedSignature,
        recentBlockhash: "52Y2w7NXvFk4zUsVGXaq3ai8xBVNV8FX7aME2Vpz2tH",
        lastValidBlockHeight: 1_000,
        cluster: "devnet",
        feeLamports: fee
    )
}

private func drainSource(_ script: ReplayScript) -> [StakeSnapshot] {
    var source = ReplaySource(script: script)
    var snapshots: [StakeSnapshot] = []
    while !source.isFinished {
        snapshots.append(source.advance())
    }
    return snapshots
}

// MARK: - Playback

@Suite("Replay playback")
@MainActor
struct ReplayPlaybackTests {
    @Test("Playback yields the recorded steps in order with stable timestamps")
    func playbackIsDeterministicWithStableTimestamps() throws {
        let script = try makeScript()
        let first = drainSource(script)
        let second = drainSource(script)

        #expect(first == second)
        try #require(first.count == 7)
        #expect(first[0].epoch == 6)
        #expect(first[0].positions.first?.activation == .activating)
        #expect(first[1].epoch == 7)
        let activationEpochs = first.compactMap { $0.positions.first?.delegation?.activationEpoch }
        #expect(activationEpochs == [6, 6, 6, 6, 6, 6])
        for (previous, next) in zip(first, first.dropFirst()) {
            #expect(previous.timestamp < next.timestamp)
            #expect(previous.epoch <= next.epoch)
        }
        #expect(first[4].epoch == 8)
        #expect(first[0].timestamp == script.events[0].recordedAt)
        #expect(first[1].timestamp == script.events[1].recordedAt)
        #expect(first[2].timestamp == script.events[2].recordedAt)
        #expect(first[1].positions.first?.activation == .active)
        #expect(first[2].positions.first?.activation == .deactivating)
        #expect(first[4].positions.first?.activation == .inactive)
    }

    @Test("Advancing past the last recorded step holds the final snapshot")
    func advancingPastTheEndHoldsTheFinalSnapshot() throws {
        let script = try makeScript()
        var source = ReplaySource(script: script)
        var snapshots: [StakeSnapshot] = []
        while !source.isFinished {
            snapshots.append(source.advance())
        }
        try #require(snapshots.count == 7)
        #expect(source.advance() == snapshots[6])
    }

    @Test("The replay model advances through the fixture and renders scenario receipts")
    func replayModelAdvancesThroughTheFixture() throws {
        let script = try makeScript()
        let model = ReplayModel(
            makeSource: { ReplaySource(script: script) },
            recordedRecords: [makeDeactivateRecord(fee: 5_000)]
        )
        model.begin()
        model.advance()
        model.advance()

        #expect(model.snapshot == StakeSnapshot(
            epoch: script.events[1].epoch,
            positions: script.events[1].positions,
            timestamp: script.events[1].recordedAt
        ))
        model.advance()
        #expect(model.snapshot == StakeSnapshot(
            epoch: script.events[2].epoch,
            positions: script.events[2].positions,
            timestamp: script.events[2].recordedAt
        ))
        #expect(model.receipts.count == 1)
        #expect(model.receipts.first?.source == .replay)
        #expect(model.receipts.first?.status == .confirmed)
        #expect(model.receipts.first?.nextAction == .waitUntilEpoch(8))
    }

    @Test("A mode switch clears fixture state and leaves the live journal untouched")
    func modeSwitchClearsFixtureStateAndKeepsTheLiveJournal() async throws {
        // An interrupted live submission: journaled, sent, outcome unknown.
        let walletDouble = CountingWallet()
        let sender = InterruptedSender()
        let store = MemoryJournal()
        let coordinator = TransactionCoordinator(sender: sender, wallet: walletDouble, store: store)
        let intent = TransactionIntent(
            action: .deactivateStake,
            amountLamports: 4_000_000_000,
            source: wallet,
            destination: stakeAccount
        )
        let quote = TransactionQuote(
            intent: intent,
            feeLamports: 5_000,
            balanceLamports: 5_000_000_000,
            recentBlockhash: "8wqBEaP8DYyD5jNvZrW7vMUP7Ph3Yp55XF1HQYRjNCz",
            lastValidBlockHeight: 1_000,
            messageData: (try? StakeMessageAssembler.assemble(intent: intent, recentBlockhash: "8wqBEaP8DYyD5jNvZrW7vMUP7Ph3Yp55XF1HQYRjNCz")) ?? Data()
        )
        let liveReceipt = try await coordinator.approve(quote)
        #expect(liveReceipt.state == .pending)
        #expect(walletDouble.requestCount == 1)

        // The learner switches to replay; fixture state clears.
        let script = try makeScript()
        let model = ReplayModel(
            makeSource: { ReplaySource(script: script) },
            recordedRecords: [makeDeactivateRecord(fee: 5_000)]
        )
        model.begin()
        model.advance()
        #expect(model.snapshot != nil)
        model.clear()
        #expect(model.snapshot == nil)
        #expect(model.receipts.isEmpty)

        // The interrupted live transaction keeps its original receipt and
        // signature; playback made zero signing and zero submission calls.
        let journaled = try #require(try store.record(for: intent))
        #expect(journaled.signature == recordedSignature)
        let reopened = try #require(try await coordinator.receipt(for: intent))
        #expect(reopened.signature == recordedSignature)
        #expect(reopened.state == .pending)
        #expect(walletDouble.requestCount == 1)
        #expect(sender.sendCount == 1)
    }
}

// MARK: - SolReceipt

@Suite("Sol receipt derivation")
struct SolReceiptTests {
    @Test("A deactivating observation explains the cooldown and the next eligible epoch")
    func deactivatingObservationExplainsTheCooldown() throws {
        let script = try makeScript()
        let snapshots = drainSource(script)
        try #require(snapshots.count == 7)
        let receipt = SolReceipt(record: makeDeactivateRecord(fee: 5_000), observation: snapshots[2])

        #expect(receipt.status == .confirmed)
        #expect(receipt.nextAction == .waitUntilEpoch(8))
        #expect(receipt.amountLamports == 4_000_000_000)
        #expect(receipt.feeLamports == 5_000)
        #expect(receipt.stakeAccount == stakeAccount)
        #expect(receipt.wallet == wallet)
        #expect(receipt.destination == stakeAccount)
        #expect(receipt.epoch == 7)
        #expect(receipt.signature == recordedSignature)
        #expect(receipt.source == .live)
        let url = try #require(receipt.explorerURL)
        let expected = try #require(URL(string: "\(DesignTokens.devnetExplorerTransactionURL)\(Base58.encode(recordedSignature.bytes))?cluster=devnet"))
        #expect(url == expected)
    }

    @Test("A cooled observation marks the withdrawal available")
    func cooledObservationMarksWithdrawalAvailable() throws {
        let script = try makeScript()
        let snapshots = drainSource(script)
        try #require(snapshots.count == 7)
        let receipt = SolReceipt(record: makeDeactivateRecord(fee: 5_000), observation: snapshots[4])

        #expect(receipt.status == .confirmed)
        #expect(receipt.nextAction == .withdrawAvailable)
        #expect(receipt.epoch == 8)
    }

    @Test("Without an observation the receipt stays pending and explains it")
    func missingObservationStaysPending() {
        let receipt = SolReceipt(record: makeDeactivateRecord(fee: 5_000), observation: nil)

        #expect(receipt.status == .pending)
        #expect(receipt.nextAction == .none)
        #expect(receipt.epoch == nil)
        #expect(receipt.stakeAccount == stakeAccount)
    }

    @Test("A withdrawal receipt closes once the account is gone")
    func withdrawalReceiptClosesWhenTheAccountIsGone() {
        let intent = TransactionIntent(
            action: .withdrawStake,
            amountLamports: 4_002_282_880,
            source: wallet,
            destination: wallet,
            stakeAccount: stakeAccount
        )
        let record = PendingTransactionRecord(
            intent: intent,
            signature: recordedSignature,
            recentBlockhash: "8wqBEaP8DYyD5jNvZrW7vMUP7Ph3Yp55XF1HQYRjNCz",
            lastValidBlockHeight: 1_000,
            cluster: "devnet",
            feeLamports: 5_000
        )
        let observation = StakeSnapshot(epoch: 8, positions: [], timestamp: Date(timeIntervalSince1970: 0))
        let receipt = SolReceipt(record: record, observation: observation)

        #expect(receipt.status == .confirmed)
        #expect(receipt.nextAction == .none)
        #expect(receipt.stakeAccount == stakeAccount)
        #expect(receipt.destination == wallet)
    }

    @Test("Replay receipts carry no explorer link and label themselves replay")
    func replayReceiptsCarryNoExplorerLink() {
        let receipt = SolReceipt(record: makeDeactivateRecord(fee: 5_000), observation: nil, source: .replay)

        #expect(receipt.source == .replay)
        #expect(receipt.explorerURL == nil)
    }

    @Test("Data-source labels come from the shared tokens")
    func dataSourceLabelsComeFromSharedTokens() {
        #expect(DesignTokens.liveSourceLabel == "Live · Devnet")
        #expect(DesignTokens.replaySourceLabel == "Replay · recorded")
        #expect(DesignTokens.devnetExplorerTransactionURL == "https://explorer.solana.com/tx/")
    }
}

extension ReplayPlaybackTests {
    @Test("The app scenario reproduces every outcome and restarts offline")
    func appScenario() throws {
        let model = try ReplayModel.scenario(url: #require(Bundle(for: ReplayBundleAnchor.self)
            .url(forResource: "stake-replay-v1", withExtension: "json")))
        model.begin()
        model.advance()
        #expect(model.receipts.first?.intent.action == .delegateStake)
        #expect(model.receipts.first?.status == .confirmed)
        model.advance()
        #expect(model.receipts.first?.status == .pending)
        model.advance()
        #expect(model.receipts.first?.nextAction == .waitUntilEpoch(8))
        model.advance()
        #expect(model.receipts.first?.status == .failed)
        model.advance()
        #expect(model.receipts.first?.nextAction == .withdrawAvailable)
        model.advance()
        #expect(model.receipts.first?.status == .interrupted)
        let signature = model.receipts.first?.signature
        model.advance()
        #expect(model.receipts.first?.status == .confirmed)
        #expect(model.receipts.first?.intent.action == .withdrawStake)
        #expect(model.receipts.first?.signature == signature)
        #expect(model.isFinished)
        #expect(model.receipts.first?.source == .replay)
        #expect(model.receipts.first?.explorerURL == nil)
        model.begin()
        model.advance()
        #expect(model.receipts.first?.intent.action == .delegateStake)
        #expect(model.receipts.first?.status == .confirmed)
        model.advance()
        #expect(model.receipts.first?.status == .pending)
    }
}
