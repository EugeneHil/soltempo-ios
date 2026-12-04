# SolTempo handoff

## Current checkpoint

Task 2 is complete (PR #3 merged), the Task 3 quote path is complete (PR #4 merged), and the Task 4 submission core is implemented, CI-verified green, and merged toward `develop` through [PR #5](https://github.com/EugeneHil/soltempo-ios/pull/5). `develop` carries PRs [#1](https://github.com/EugeneHil/soltempo-ios/pull/1)–[#4](https://github.com/EugeneHil/soltempo-ios/pull/4). Work continues from Windows with the portable MinGit at `C:\Users\Administrator\Tools\mingit` (outside the repository) and the stored GCM credential for pushes and the merge API.

### Verified behavior (CI evidence)

- `node scripts/verify-recovery-vector.mjs` exits 0 with `HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk` (re-run before each push in this session).
- Custody screen: red run [#16](https://github.com/EugeneHil/soltempo-ios/actions/runs/47160181618) observed 13 `RecoveryViewModelTests` failing against the inert skeleton; green run [#19](https://github.com/EugeneHil/soltempo-ios/actions/runs/47169856797) passed 25/25.
- Quote review path: red run [#21](https://github.com/EugeneHil/soltempo-ios/actions/runs/47180515761) observed all eight `TransactionQuoteTests` failing against the inert skeletons; green run [#22](https://github.com/EugeneHil/soltempo-ios/actions/runs/47187316381) passed 33/33. A non-Devnet genesis, over-precise or overflowing amounts, a missing fee, insufficient funds including fee, failed simulation and expired blockhashes each disable approval; the signer receives zero requests.
- Submission and reconciliation: red run [#23](https://github.com/EugeneHil/soltempo-ios/actions/runs/47384834459) observed all ten `TransactionCoordinatorTests` failing against the inert coordinator; green run [#24](https://github.com/EugeneHil/soltempo-ios/actions/runs/47389610528) passed 43/43 (`06395e3`, Xcode 16.4 on `macos-15`, iOS 18.5 simulator). Verified: a double tap reserves the intent and signs exactly once; a failed journal write aborts before any send; a timeout after server acceptance keeps the record and a relaunched coordinator completes the receipt without resubmitting; a missing status within validity stays pending; expiry with unavailable history blocks duplicates and reopens the original receipt with the original signature; restored history completes the receipt; verified non-inclusion and definitive failures close the record and permit a new explicit approval; a bare null from incomplete history keeps the intent blocked across relaunches; reconcile processes every journaled record.
- Architecture notes: `TransactionCoordinator` is an actor over the injected `TransactionSending`, `WalletSigning` and `PendingTransactionStore` seams. The intent is reserved in an in-memory set before the first suspension; the plan's `reconcile(_ signature:)` shape was folded into a no-argument whole-journal `reconcile()`, and `approve` returns a `Receipt` (intent + signature + state) instead of a bare signature. Closed receipts are in-memory; durable receipt history lands with Task 6. `StakeMessageAssembler` is still the deterministic stand-in payload — real stake instruction serialization arrives with Task 5.

### Remaining Task 4 gap before the checkbox closes

The third Task 4 checkbox also asks for presenting the states in UI. `ApprovalView` is not built yet, and two live-path prerequisites are missing: `DevnetRPC` does not conform to `TransactionSending` (needs `sendTransaction`, `getSignatureStatuses`, history-coverage and height plumbing), and there is no concrete durable `PendingTransactionStore` (tests use an in-memory double). The native-testable core is green; the display slice completes the checkbox.

### Platform findings recorded for later tasks

1. **Addresses are base58 of the raw Ed25519 public key** (no SHA-256 step) — caught by CI at `1057cdc`'s parent, fixed in `1057cdc`.
2. **CryptoKit signs Ed25519 with a hedged (nonce-randomized) construction on current runtimes**: four valid signatures of one message by one key were observed across calls; every signature verifies against the public key while bytes differ. Signature checks therefore assert validity, not byte stability; the seed and address oracles stay byte-exact (`968e909`).
3. **Local SwiftPM packages emit arm64-only modules**, so Debug simulator builds need `ONLY_ACTIVE_ARCH = YES` (already set project-wide, `073e045`); `XCLocalSwiftPackageReference` belongs in `PBXProject.packageReferences`, not main-group children (`e1c9aee`). Old-style pbxproj files are not parseable by Python's plistlib even when valid — a lenient structural validator was used offline; semantic wiring is only provable in Xcode/CI.
4. **Hosted macOS runner capacity fluctuates on both pools**: `macos-26` saturates (`e7adf5b` switched the workflow to `macos-15`), and on 2026-12-03/04 `macos-15` repeatedly cancelled jobs after ~10–15 queued minutes. An API-driven rerun loop (rerun on `cancelled`, poll to completion) was the working mitigation; treat a cancelled run as capacity, not signal.
5. **Devnet genesis identity verified live on 2026-12-03**: `getGenesisHash` on `https://api.devnet.solana.com` returns `EtWTRABZaYq6iMfeYKouRu166VU2xqa1wcaWoxPkrZBG`; `DevnetRPC` pins it and `quote(_:)` rejects any other value.
6. **Swift 6 grammar catches**: `try` cannot sit to the right of `||` (split the guard, `06395e3`), and `await` on a call with no async operations is an error under warnings-as-errors, not a warning — red-phase commits must match the skeleton's exact API shape before the green commit changes it.

### Branch history (all fast-forwards, no force-push)

Foundation and custody: `c42b9ff` … `968e909` … `7cc0e23` docs → PR #2 merged. Custody screen: `cdef35f` … `f534ac8` → `d9bd359` docs → PR #3 merged (`e503211`). Quote review path: `a143918` red → `c72eee0` await fix → `478b8fc` green → `bcb9c47` docs → PR #4 merged (`dcf2303`). Submission core: `8cffb1e` red tests + skeletons → `2363d86` green implementation → `06395e3` try-operator fix → docs (this commit). ADR 0001 records the no-third-party-crypto decision.

## Blockers

None. Hosted macOS runner capacity fluctuates; the rerun loop is the standing mitigation.

## Resume

1. Close the Task 4 display checkbox: build `ApprovalView` over the coordinator and quoter with shared design tokens (pending, confirmed, failed, expired-verified-non-inclusion, unresolved-history presentation; editing an operation invalidates the approval), conform `DevnetRPC` to `TransactionSending` (send, statuses, history coverage, height), and add a concrete durable `PendingTransactionStore`. Wire reconcile into launch and foreground.
2. Then proceed to Task 5 (`StakeAccounts`/`StakePolicy`/`StakeInstructions`), writing `StakePolicyTests` first per the red-green discipline.
3. Keep pushes and merges through reviewed PRs into `develop`; the stored GCM credential covers git push and the merge API used for PR #1–#5.
