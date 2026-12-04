# SolTempo handoff

## Current checkpoint

Tasks 2–4 are complete and merged (PRs #3–#5), and the submission display slice — the durable journal, the Devnet submission transport, the approval screen and launch/foreground reconciliation — is implemented, CI-verified green, and merged toward `develop` through [PR #6](https://github.com/EugeneHil/soltempo-ios/pull/6). `develop` carries PRs [#1](https://github.com/EugeneHil/soltempo-ios/pull/1)–[#5](https://github.com/EugeneHil/soltempo-ios/pull/5). Work continues from Windows with the portable MinGit at `C:\Users\Administrator\Tools\mingit` (outside the repository) and the stored GCM credential for pushes and the merge API.

### Verified behavior (CI evidence)

- `node scripts/verify-recovery-vector.mjs` exits 0 with `HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk` (re-run before each push in this session).
- Custody screen: red run [#16](https://github.com/EugeneHil/soltempo-ios/actions/runs/47160181618) → green run [#19](https://github.com/EugeneHil/soltempo-ios/actions/runs/47169856797), 25/25.
- Quote review path: red run [#21](https://github.com/EugeneHil/soltempo-ios/actions/runs/47180515761) → green run [#22](https://github.com/EugeneHil/soltempo-ios/actions/runs/47187316381), 33/33.
- Submission and reconciliation: red run [#23](https://github.com/EugeneHil/soltempo-ios/actions/runs/47384834459) → green run [#24](https://github.com/EugeneHil/soltempo-ios/actions/runs/47389610528), 43/43.
- Submission display: red run [#33](https://github.com/EugeneHil/soltempo-ios/actions/runs/47409144774) observed the three transport tests and four flow-model tests failing against the inert skeletons; green run [#34](https://github.com/EugeneHil/soltempo-ios/actions/runs/47412198416) passed 56/56 (`d88273c`, Xcode 16.4 on `macos-15`, iOS 18.5 simulator). Verified: the durable `FilePendingTransactionStore` round-trips records across fresh instances, removes only the target record, and reads missing or corrupted journals as empty; `DevnetRPC` posts base64 to `sendTransaction`, maps statuses to not-found/confirmed/failed, and probes coverage via `searchTransactionHistory`; `TransactionFlowModel` surfaces the pending receipt, blocks duplicates with an actionable error, closes journaled confirmations and keeps undecided records; `ApprovalView` presents every submission state on the shared tokens; `SolTempoApp` reconciles at task start and on foregrounding.
- **Process deviation recorded honestly**: the durable-store implementation slipped into a red-phase fix commit (`5074112`), so the store's six tests were never observed red; the transport and flow tests were observed red properly. Scope `git add` to the intended file when committing red-phase fixes.
- Architecture notes: `TransactionCoordinator` is an actor over the injected `TransactionSending`, `WalletSigning` and `PendingTransactionStore` seams; the plan's `reconcile(_ signature:)` shape was folded into a no-argument whole-journal `reconcile()`, and `approve` returns a `Receipt`. Closed receipts are in-memory; durable receipt history lands with Task 6. `StakeMessageAssembler` is still the deterministic stand-in payload — real stake instruction serialization arrives with Task 5. `WalletAddress`, `Signature`, `TransactionIntent` and `PendingTransactionRecord` are `Codable`; WalletCore's `Base58.encode` is public for the wire format.

### Platform findings recorded for later tasks

1. **Addresses are base58 of the raw Ed25519 public key** (no SHA-256 step) — caught by CI at `1057cdc`'s parent, fixed in `1057cdc`.
2. **CryptoKit signs Ed25519 with a hedged (nonce-randomized) construction on current runtimes**: four valid signatures of one message by one key were observed across calls; every signature verifies against the public key while bytes differ. Signature checks therefore assert validity, not byte stability; the seed and address oracles stay byte-exact (`968e909`).
3. **Local SwiftPM packages emit arm64-only modules**, so Debug simulator builds need `ONLY_ACTIVE_ARCH = YES` (already set project-wide, `073e045`); `XCLocalSwiftPackageReference` belongs in `PBXProject.packageReferences`, not main-group children (`e1c9aee`). Old-style pbxproj files are not parseable by Python's plistlib even when valid — a lenient structural validator was used offline; semantic wiring is only provable in Xcode/CI.
4. **Hosted macOS runner capacity fluctuates on both pools**: `macos-26` saturates (`e7adf5b` switched the workflow to `macos-15`), and on 2026-12-03/04 `macos-15` repeatedly cancelled jobs after ~10–15 queued minutes. An API-driven rerun loop (rerun on `cancelled`, poll to completion) was the working mitigation; treat a cancelled run as capacity, not signal.
5. **Devnet genesis identity verified live on 2026-12-03**: `getGenesisHash` on `https://api.devnet.solana.com` returns `EtWTRABZaYq6iMfeYKouRu166VU2xqa1wcaWoxPkrZBG`; `DevnetRPC` pins it and `quote(_:)` rejects any other value.
6. **Swift 6 grammar catches**: `try` cannot sit to the right of `||` (split the guard, `06395e3`); `await` on a call with no async operations is an error under warnings-as-errors, not a warning; an optional-chaining operator at the start of a continuation line parses as a ternary question mark (`5074112`); a file-private test double is invisible to sibling test files — each file carries its own copies; `@MainActor` suites make stored-property reads synchronous, so `await` on them becomes an error. Red-phase commits must match the skeleton's exact API shape before the green commit changes it, and red-phase fix commits must `git add` only the intended file.

### Branch history (all fast-forwards, no force-push)

Foundation and custody: `c42b9ff` … `7cc0e23` docs → PR #2 merged. Custody screen: `cdef35f` … `d9bd359` docs → PR #3 merged (`e503211`). Quote review path: `a143918` … `bcb9c47` docs → PR #4 merged (`dcf2303`). Submission core: `8cffb1e` … `ec067d2` docs → PR #5 merged (`8f456c0`). Submission display: `772dde3` red tests + skeletons → `5074112` init fix (store slipped green) → `fd416d9`/`a235ba9`/`69a95b9`/`db718f5` test fixes → `d88273c` green → docs (this commit). ADR 0001 records the no-third-party-crypto decision.

## Blockers

None. Hosted macOS runner capacity fluctuates; the rerun loop is the standing mitigation.

## Resume

1. Task 3 display remainder: the staking quote screen — present the reviewed action, amount, exact fee, balance and addresses (`ApprovalView` already renders a bound quote; the missing piece is the flow that produces a quote from an intent and enforces the owner's wallet as the withdrawal destination, with editing invalidating the approval). Native-testable core is already green.
2. Then proceed to Task 5 (`StakeAccounts`/`StakePolicy`/`StakeInstructions`), writing `StakePolicyTests` first per the red-green discipline: observations across inactive/activating/active/deactivating/withdrawable, varied staker, withdrawer, lockup, effective stake and epoch, with the exact reason for every disabled action.
3. Keep pushes and merges through reviewed PRs into `develop`; the stored GCM credential covers git push and the merge API used for PR #1–#6.
