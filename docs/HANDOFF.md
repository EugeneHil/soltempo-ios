# SolTempo handoff

## Current checkpoint

Tasks 2–4 are complete and merged (PRs #3–#6), and the Task 3 display remainder — the quote review flow and the staking screen — is implemented, CI-verified green, and merged toward `develop` through [PR #7](https://github.com/EugeneHil/soltempo-ios/pull/7). Tasks 2, 3 and 4 of the plan are fully checked. Work continues from Windows with the portable MinGit at `C:\Users\Administrator\Tools\mingit` (outside the repository) and the stored GCM credential for pushes and the merge API.

### Verified behavior (CI evidence)

- `node scripts/verify-recovery-vector.mjs` exits 0 with `HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk` (re-run before each push in this session).
- Custody screen: red run [#16](https://github.com/EugeneHil/soltempo-ios/actions/runs/47160181618) → green run [#19](https://github.com/EugeneHil/soltempo-ios/actions/runs/47169856797), 25/25.
- Quote review path: red run [#21](https://github.com/EugeneHil/soltempo-ios/actions/runs/47180515761) → green run [#22](https://github.com/EugeneHil/soltempo-ios/actions/runs/47187316381), 33/33.
- Submission and reconciliation: red run [#23](https://github.com/EugeneHil/soltempo-ios/actions/runs/47384834459) → green run [#24](https://github.com/EugeneHil/soltempo-ios/actions/runs/47389610528), 43/43.
- Submission display: red run [#33](https://github.com/EugeneHil/soltempo-ios/actions/runs/47409144774) → green run [#34](https://github.com/EugeneHil/soltempo-ios/actions/runs/47412198416), 56/56.
- Quote review flow and screen: red run [#35](https://github.com/EugeneHil/soltempo-ios/actions/runs/47414362018) observed the four review-flow tests failing against the inert review entry point; green run [#36](https://github.com/EugeneHil/soltempo-ios/actions/runs/47416504783) passed 60/60 (`2dc23a6`, Xcode 16.4 on `macos-15`, iOS 18.5 simulator). Verified: withdrawal intents targeting a foreign wallet are rejected before any network access (zero RPC calls); Devnet quote failures surface as actionable copy without a draft; the draft binds to `ApprovalView`; approving a stale draft is rejected while the fresh draft approves and journals.
- **Process deviation recorded honestly**: the durable-store implementation slipped into a red-phase fix commit (`5074112`), so the store's six tests were never observed red; every other slice observed red properly. Scope `git add` to the intended file when committing red-phase fixes.
- Architecture notes: `TransactionCoordinator` is an actor over the injected `TransactionSending`, `WalletSigning` and `PendingTransactionStore` seams; the plan's `reconcile(_ signature:)` shape was folded into a no-argument whole-journal `reconcile()`, and `approve` returns a `Receipt`. `TransactionFlowModel` owns review (destination policy + quote errors) and approval (stale-draft guard); `TransactionQuoter.activeAddress()` forwards custody for the policy check. Closed receipts are in-memory; durable receipt history lands with Task 6. `StakeMessageAssembler` is still the deterministic stand-in payload — real stake instruction serialization arrives with Task 5. `WalletAddress`, `Signature`, `TransactionIntent` and `PendingTransactionRecord` are `Codable`; WalletCore's `Base58.encode` is public for the wire format.

### Platform findings recorded for later tasks

1. **Addresses are base58 of the raw Ed25519 public key** (no SHA-256 step) — caught by CI at `1057cdc`'s parent, fixed in `1057cdc`.
2. **CryptoKit signs Ed25519 with a hedged (nonce-randomized) construction on current runtimes**: four valid signatures of one message by one key were observed across calls; every signature verifies against the public key while bytes differ. Signature checks therefore assert validity, not byte stability; the seed and address oracles stay byte-exact (`968e909`).
3. **Local SwiftPM packages emit arm64-only modules**, so Debug simulator builds need `ONLY_ACTIVE_ARCH = YES` (already set project-wide, `073e045`); `XCLocalSwiftPackageReference` belongs in `PBXProject.packageReferences`, not main-group children (`e1c9aee`). Old-style pbxproj files are not parseable by Python's plistlib even when valid — a lenient structural validator was used offline; semantic wiring is only provable in Xcode/CI.
4. **Hosted macOS runner capacity fluctuates on both pools**: `macos-26` saturates (`e7adf5b` switched the workflow to `macos-15`), and on 2026-12-03/04 `macos-15` repeatedly cancelled jobs after ~10–15 queued minutes. An API-driven rerun loop (rerun on `cancelled`, poll to completion) was the working mitigation; treat a cancelled run as capacity, not signal.
5. **Devnet genesis identity verified live on 2026-12-03**: `getGenesisHash` on `https://api.devnet.solana.com` returns `EtWTRABZaYq6iMfeYKouRu166VU2xqa1wcaWoxPkrZBG`; `DevnetRPC` pins it and `quote(_:)` rejects any other value.
6. **Swift 6 grammar catches**: `try` cannot sit to the right of `||` (split the guard, `06395e3`); `await` on a call with no async operations is an error under warnings-as-errors, not a warning; an optional-chaining operator at the start of a continuation line parses as a ternary question mark (`5074112`); a file-private test double is invisible to sibling test files — each file carries its own copies; `@MainActor` suites make stored-property reads synchronous, so `await` on them becomes an error. Red-phase commits must match the skeleton's exact API shape before the green commit changes it, and red-phase fix commits must `git add` only the intended file.

### Branch history (all fast-forwards, no force-push)

Foundation and custody: `c42b9ff` … `7cc0e23` docs → PR #2 merged. Custody screen: `cdef35f` … `d9bd359` docs → PR #3 merged (`e503211`). Quote review path: `a143918` … `bcb9c47` docs → PR #4 merged (`dcf2303`). Submission core: `8cffb1e` … `ec067d2` docs → PR #5 merged (`8f456c0`). Submission display: `772dde3` … `d88273c` green → `e328358` docs → PR #6 merged (`7b366de`). Quote screen: `b2e8afd` red tests → `2dc23a6` green → docs (this commit). ADR 0001 records the no-third-party-crypto decision.

## Blockers

None. Hosted macOS runner capacity fluctuates; the rerun loop is the standing mitigation.

## Resume

1. Task 5, first slice: write `StakePolicyTests` per the red-green discipline — observations across inactive/activating/active/deactivating/withdrawable with varied staker, withdrawer, account owner, lockup, effective stake and epoch, asserting the exact reason for every disabled action and independent authority checks. Observe red, then implement `StakeAccounts.list(for:)` and `StakePolicy.actions(for:wallet:)` over the `DevnetRPC` seam.
2. Task 5, second slice: `StakeInstructionTests` (create/initialize, delegate, deactivate, full withdrawal against independently generated public examples, insufficient rent reserve, below-minimum delegation, unwinding a pending create) and `StakeInstructions.makeIntent(for:position:)`; the real serialization replaces the stand-in `StakeMessageAssembler` — update the quote tests consciously if the message format changes.
3. Live Devnet operations (funding, delegation, withdrawal on real accounts) remain owner-run per the unattended-run constraints. Keep pushes and merges through reviewed PRs into `develop`; the stored GCM credential covers git push and the merge API used for PR #1–#7.
