# SolTempo end-to-end release checklist (owner-run)

Every item below touches real Devnet wallets, human verification or live
interviews. They are the acceptance evidence for a release and are performed
by the maintainer; the unattended automation records this list instead of
executing it. Record dated observations per item in the release PR and keep
them separate from automated CI evidence.

## Prerequisites

- [x] Signed submission and simulation transaction envelopes passed
      [macOS CI](https://github.com/EugeneHil/soltempo-ios/actions/runs/47851791982)
      on `2a5b5b0`.
- [ ] Confirm that withdrawal availability reflects the chain's lockup
      timestamp and effective stake. Confirm the amount shown in manual quotes
      matches the amount the instruction applies to.
- [ ] A fresh disposable Devnet wallet is prepared; faucet SOL covers fees and
      one stake account.
- [ ] A second, fully withdrawable stake account is prepared in advance for
      the hiring-interview demo.

## Custody

- [ ] Recover the disposable wallet into an empty key slot from the printed
      phrase; the derived address matches the funded account.
- [ ] Cold start, background snapshot shielding, and locked-device retry are
      observed on the device.

## Native stake lifecycle (all four operations on disposable accounts)

- [ ] **Create** — fund a fresh stake account above its rent-exempt reserve;
      the journal preserves the transient account address.
- [ ] **Delegate** — delegate to a chosen Devnet vote account; the position
      turns activating and then active.
- [ ] **Deactivate** — request deactivation; the position cools down through
      the epoch and the receipt explains the wait.
- [ ] **Withdraw** — after the cooldown, withdraw the whole balance to the
      owner's wallet; the account disappears from the listing.

## Submission resilience

- [ ] Interrupt connectivity right after submission; relaunch; the original
      receipt and signature reopen with no second signature.
- [ ] After blockhash expiry, reconciliation resolves the outcome (confirmed,
      or verified non-inclusion permitting a fresh quote).

## Replay and receipts

- [ ] Replay the recorded scenario offline; the data-source labels distinguish
      live and replay; no RPC or signing happens during replay.
- [ ] The SolReceipt explains the cooldown with its next eligible epoch and
      the withdrawal availability after it.

## Accessibility

- [ ] VoiceOver reads every status, the live/replay labels, and the
      unavailable-withdrawal explanation.
- [ ] Dynamic Type keeps every status legible at the largest accessibility
      sizes.

## Interviews and comprehension

- [ ] Moderator dry run of the session flow from
      [research/interview-guide.md](research/interview-guide.md) on the demo
      account.
- [ ] Real sessions conducted per the guide; findings recorded only in dated
      entries of
      [research/comprehension-experiment.md](research/comprehension-experiment.md).

## Release

- [ ] Both live receipts (deactivation and withdrawal) verified in Explorer.
- [ ] Dated observations and any RPC or epoch waits recorded separately from
      automated evidence.
- [ ] An independent review of custody, authority checks, submission recovery
      and the coverage gate is obtained before release.
- [ ] The release is published through a reviewed PR from `develop` to `main`
      and tagged `vX.Y.Z` when the acceptance evidence is complete.
