# SolTempo handoff

## Current checkpoint

Task 2 is complete (PR #3 merged) and the Task 3 quote path is implemented, CI-verified green, and merged toward `develop` through [PR #4](https://github.com/EugeneHil/soltempo-ios/pull/4). `develop` carries the foundation ([PR #1](https://github.com/EugeneHil/soltempo-ios/pull/1)), the custody slice ([PR #2](https://github.com/EugeneHil/soltempo-ios/pull/2)), the custody screen ([PR #3](https://github.com/EugeneHil/soltempo-ios/pull/3)) and the quote review path ([PR #4](https://github.com/EugeneHil/soltempo-ios/pull/4)). Work continues from Windows with the portable MinGit at `C:\Users\Administrator\Tools\mingit` (outside the repository) and the stored GCM credential for pushes and the merge API.

### Verified behavior (CI evidence)

- `node scripts/verify-recovery-vector.mjs` exits 0 with `HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk` (re-run before each push in this session).
- Custody screen: red run [#16](https://github.com/EugeneHil/soltempo-ios/actions/runs/47160181618) observed 13 `RecoveryViewModelTests` failing with 29 issues against the inert skeleton; green run [#19](https://github.com/EugeneHil/soltempo-ios/actions/runs/47169856797) passed 25/25. Cold starts land on active, empty or locked per store state; cancel clears transient input and discards the challenge; a locked store offers a recoverable locked phase whose retry restores the interrupted flow; occupied-slot and storage-failure attempts return to the active wallet with an actionable error; background and inactive scenes obscure sensitive content.
- Quote review path: red run [#21](https://github.com/EugeneHil/soltempo-ios/actions/runs/47180515761) observed all eight `TransactionQuoteTests` failing against the inert skeletons (`c72eee0`); green run [#22](https://github.com/EugeneHil/soltempo-ios/actions/runs/47187316381) passed 33/33 (`478b8fc`, Xcode 16.4 on `macos-15`, iOS 18.5 simulator).
- Verified quote behavior: a non-Devnet genesis is rejected before trusting any review state; SOL amounts with more than nine fractional digits and UInt64 lamport overflow are rejected at intent construction; a missing message fee, insufficient funds including fee, a failed simulation and an expired blockhash each disable approval with a precise error; a successful quote exposes the reviewed action, amount, fee, balance, source, destination, blockhash, validity height and message identity, prices exactly one message, and the signer receives zero requests in every scenario.
- Architecture notes: `TransactionIntent` parses decimal SOL exactly into integer lamports. `DevnetRPC` is the fixed JSON-RPC client over `https://api.devnet.solana.com` with confirmed commitment everywhere. `StakeMessageAssembler` produces a deterministic stand-in payload binding one intent to one blockhash — real stake instruction serialization replaces it with the native stake task. `TransactionQuoter` is an actor over the injected `DevnetRPCSending` and `WalletSigning` seams, so tests drive fake RPCs and count signing requests.

### Platform findings recorded for later tasks

1. **Addresses are base58 of the raw Ed25519 public key** (no SHA-256 step) — caught by CI at `1057cdc`'s parent, fixed in `1057cdc`.
2. **CryptoKit signs Ed25519 with a hedged (nonce-randomized) construction on current runtimes**: four valid signatures of one message by one key were observed across calls; every signature verifies against the public key while bytes differ. Signature checks therefore assert validity, not byte stability; the seed and address oracles stay byte-exact (`968e909`).
3. **Local SwiftPM packages emit arm64-only modules**, so Debug simulator builds need `ONLY_ACTIVE_ARCH = YES` (already set project-wide, `073e045`); `XCLocalSwiftPackageReference` belongs in `PBXProject.packageReferences`, not main-group children (`e1c9aee`). Old-style pbxproj files are not parseable by Python's plistlib even when valid — a lenient structural validator was used offline; semantic wiring is only provable in Xcode/CI.
4. **Hosted macOS runner capacity fluctuates on both pools**: `macos-26` saturates (`e7adf5b` switched the workflow to `macos-15`), and on 2026-12-03 `macos-15` also cancelled jobs after ~10–15 queued minutes. An API-driven rerun loop (rerun on `cancelled`, poll to completion) was the working mitigation; treat a cancelled run as capacity, not signal.
5. **Devnet genesis identity verified live on 2026-12-03**: `getGenesisHash` on `https://api.devnet.solana.com` returns `EtWTRABZaYq6iMfeYKouRu166VU2xqa1wcaWoxPkrZBG`; `DevnetRPC` pins it and `quote(_:)` rejects any other value.

### Branch history (all fast-forwards, no force-push)

Foundation and custody: `c42b9ff` … `968e909` … `7cc0e23` docs → PR #2 merged. Custody screen: `cdef35f` red tests + skeleton → `d10a878` os import → `558358a` red-phase alignment → `7695513` green implementation → `f534ac8` await fix → `d9bd359` docs → PR #3 merged (`e503211`). Quote review path: `a143918` red tests + skeletons → `c72eee0` sync-parse await fix → `478b8fc` green implementation → docs (this commit). ADR 0001 records the no-third-party-crypto decision.

## Blockers

None. Hosted macOS runner capacity fluctuates; the rerun loop is the standing mitigation.

## Resume

1. Finish Task 3's last checkbox: display the staking quote in SwiftUI with shared design tokens, enforce the owner's wallet as the withdrawal destination, and invalidate the approval when the operation is edited (a fresh quote is required). The `TransactionQuoteTests` preview with a fixture stake message and a fake RPC is already green; the display layer has no native test target yet.
2. Then proceed to Task 4 (`TransactionCoordinator` + `PendingTransactionStore`), writing `TransactionCoordinatorTests` first per the red-green discipline: double taps, a failed journal write, timeout after server acceptance, missing status within validity, and reconciliation branches after blockhash expiry.
3. Keep pushes and merges through reviewed PRs into `develop`; the stored GCM credential covers git push and the merge API used for PR #1–#4.
