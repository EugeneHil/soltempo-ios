# SolTempo handoff

## Current checkpoint

Task 2's wallet custody slice is implemented, CI-verified green, and merged toward `develop` through [PR #2](https://github.com/EugeneHil/soltempo-ios/pull/2). `develop` already carries the foundation ([PR #1](https://github.com/EugeneHil/soltempo-ios/pull/1) merged as `0ad3318`). Work happened from Windows: a portable MinGit 2.56.1.2 lives at `C:\Users\Administrator\Tools\mingit` (outside the repository), and GitHub authentication for `EugeneHil` was established once through the Git Credential Manager device flow and is stored for future pushes.

### Verified behavior (CI evidence)

- `node scripts/verify-recovery-vector.mjs` exits 0 with `HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk` (re-run locally before and after the session).
- `WalletTests` (Swift Testing, 11 tests) and `RecoveryFixtureTests` all pass on the hosted runner: [job green at `968e909`](https://github.com/EugeneHil/soltempo-ios/actions/runs/46970074121/job/143781907618), together with the Node fixture verifier. Toolchain: **Xcode 16.4 on `macos-15`, iPhone simulator, iOS 18.5 runtime**, destination `0C95D7BB-B55C-4EE0-ACB9-8616BB736183`.
- Verified custody semantics: canonical recovery to the published address, checksum rejection before any store access, empty-store recovery of a generated wallet, locked-store retry after unlock, onboarding preservation against create/same-phrase/other-phrase attempts, storage-failure preservation, concurrent onboarding installing exactly one key, backup confirmation gating, two-step removal, and real Keychain accessibility (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`) with synchronization off.
- Offline oracle cross-check: the stored private seed (`37df573b…445`) and the derived address (`HAgk14…pqk`) are byte-identical to the Node reference.

### Platform findings recorded for later tasks

1. **Addresses are base58 of the raw Ed25519 public key** (no SHA-256 step) — caught by CI at `1057cdc`'s parent, fixed in `1057cdc`.
2. **CryptoKit signs Ed25519 with a hedged (nonce-randomized) construction on current runtimes**: four valid signatures of one message by one key were observed across calls; every signature verifies against the public key while bytes differ. Signature checks therefore assert validity, not byte stability; the seed and address oracles stay byte-exact (`968e909`).
3. **Local SwiftPM packages emit arm64-only modules**, so Debug simulator builds need `ONLY_ACTIVE_ARCH = YES` (already set project-wide, `073e045`); `XCLocalSwiftPackageReference` belongs in `PBXProject.packageReferences`, not main-group children (`e1c9aee`). Old-style pbxproj files are not parseable by Python's plistlib even when valid — a lenient structural validator was used offline; semantic wiring is only provable in Xcode/CI.
4. **`macos-26` runners saturate** and jobs get cancelled after ~15 queued minutes; the workflow now runs on `macos-15` (`e7adf5b`), which downloads the matching iOS runtime on demand and finishes in ~5 minutes.

### Branch history (all fast-forwards, no force-push)

`c42b9ff` red tests + package skeleton → `e1c9aee` package reference fix → `073e045` arch fix → `1f3fb54` require-macro fix → `5171205` green implementation → `4825e90` docs → `d210614` signature unwrap fix → `1057cdc` raw-key addresses → `097517c` oracle + isolated signing calls → `4b36cb9` hex diagnostics + seed oracle → `e7adf5b` runner switch → `968e909` validity-based signature checks → docs (this commit). ADR 0001 records the no-third-party-crypto decision.

## Blockers

None for the custody slice. GitHub Actions capacity for hosted macOS runners fluctuates; reruns and the `macos-15` pool are the working mitigations.

## Resume

1. Inject the wallet service into `RecoveryViewModel` (Task 2, the one unchecked item): create, backup, confirm, recover and locked states; disable text suggestions and copy of secret words, clear transient input on cancellation, obscure background snapshots; cover cancel/reopen, device lock/unlock and a cold start.
2. Then proceed to Task 3 (`DevnetRPC` + `TransactionQuote`), writing `TransactionQuoteTests` first per the red-green discipline. Reuse the CI checklist: push, watch the xctest job, inspect failures with the job-log diagnostics used this session.
3. Keep pushes and merges through reviewed PRs into `develop`; the stored GCM credential covers both git push and the merge API used for PR #1 and #2.
