# SolTempo architecture

SolTempo is a public iOS learning app for Solana Devnet: it walks a learner
from wallet recovery through a verifiable native staking withdrawal, and
explains the result offline. Devnet only; no production funds, hardware
wallets or App Store distribution in v1.

## Layers

- **WalletCore** (local SwiftPM package, no third-party crypto — ADR 0001):
  BIP39 recovery derivation to SLIP-0010 Ed25519 at `m/44'/501'/0'/0'`,
  Ed25519 signing (`SigningKey`), base58 encode/decode, the Keychain-backed
  key store and `WalletActor` custody (create, backup confirmation, recover,
  sign, removal).
- **SolTempo app** (Swift 6, SwiftUI, Swift Concurrency only, warnings as
  errors):
  - `Wallet/` — `RecoveryViewModel` drives custody states (create, backup,
    recover, locked); `WalletSigning` is the seam other services depend on.
  - `Network/` — `DevnetRPC`: the pinned endpoint with the pinned Devnet
    genesis, confirmed-commitment JSON-RPC; conforms to the
    `TransactionSending` and `StakeAccountFetching` seams.
  - `Transactions/` — `TransactionIntent` (the reviewed operation with all
    stake accounts), `TransactionQuoter` (genesis pin, balance, blockhash,
    exact fee, simulation over real message bytes), `StakeMessageAssembler`
    (the compact Solana message layout the wallet signs), the
    `TransactionCoordinator` actor (reserve → sign → journal atomically →
    send; bounded polling after submission and on foreground),
    `FilePendingTransactionStore`, and the `TransactionFlowModel` +
    `QuoteView`/`ApprovalView` review UI.
  - `Stake/` — native wire types and the stake account decoder, `StakePolicy`
    (authority, lockup and activation gates with exact reasons),
    `StakeAccounts` listing, `StakeInstructions` (native instruction
    serialization per the live BPF stake program plus per-operation review
    intents and the staged transient signer for creations), and the
    `StakeViewModel`/`StakeView` staking screen.
  - `Learning/` — `ReplaySource`/`ReplayModel` (deterministic offline fixture
    playback), `SolReceipt` (status, amount, journaled fee, addresses, epoch,
    signature and the next eligible action derived from the follow-up
    observation), `ReceiptView`, and the shared `DesignTokens` used by both
    the live and replay flows.
- **Tests** — Swift Testing suites plus one XCTest packaging check, public
  fixtures (`Tests/Fixtures/`), file-local doubles, no third-party
  dependencies anywhere.

## Data flow

Creation and delegation read the current rent reserve. Delegation also checks the network minimum and shows the current validator's commission, last vote slot and published name when available. Review binds the exact message, simulation and fee. Approval checks block height, wallet and review revision before signing, then journals the signature before submission. The active scene polls pending signatures for up to 30 attempts with a two-second interval. Manual refresh restarts polling.

A delegation's epoch fields mark requests. The live screen treats effective stake as unknown when the account bytes cannot establish it. Full withdrawal requires a successful simulation draining the account. Time lockups use the block time of a confirmed slot. Replay fixtures carry their recorded activation state explicitly.

Backup confirmation requires three randomly selected word positions. Wallet balance distinguishes zero from an unavailable RPC response.

The live screen shows submission receipts with Devnet Explorer links. The learning model derives `SolReceipt` from a journaled record and a follow-up stake observation. Recorded playback uses fixture data.

## Setup

Xcode 16.4, iOS 18.5 simulator on a macOS 15 runner. Open `SolTempo.xcodeproj`
— one app scheme (`SolTempo`) and one test target; `WalletCore` is a local
package referenced by both targets. The offline bootstrap check is
`node scripts/verify-recovery-vector.mjs`. CI (PRs to `develop` and `main`)
runs the verifier, the warnings-as-errors build with the full native suite,
exports the `xccov` report and gates the weighted executable-line coverage
of Swift logic at 80 percent (`scripts/check-coverage.sh`; the synthetic
self-check proves a 79% report is rejected and an 80% report is accepted).
The documented UI surface is excluded from the logic gate and exercised by
the live checklist instead.

## Learning experiment

[research/interview-guide.md](research/interview-guide.md) and
[research/comprehension-experiment.md](research/comprehension-experiment.md)
hold the prepared interview materials and the analysis template. Interviews
are owner-run; the repository holds templates and synthetic records only —
real findings land in dated entries as aggregate numbers.

## Verified limitations

- The signed-transaction submission and simulation envelopes passed macOS
  CI on `2a5b5b0`. The live walkthrough remains pending.
- Quoting prices real Devnet messages, but every live operation awaits owner
  execution; CI exercises public vectors, fakes and offline fixtures only.
- Devnet can prune transaction history. A null result keeps the original
  submission unresolved and blocks replacement.
- Devnet-only; no localization, no App Store distribution, no hardware
  wallets in v1.
