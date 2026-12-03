# SolTempo handoff

## Current checkpoint

Task 2 is complete. The wallet custody screen is implemented, CI-verified green, and merged toward `develop` through [PR #3](https://github.com/EugeneHil/soltempo-ios/pull/3). `develop` carries the foundation ([PR #1](https://github.com/EugeneHil/soltempo-ios/pull/1)) and the custody slice ([PR #2](https://github.com/EugeneHil/soltempo-ios/pull/2)). Work continues from Windows with the portable MinGit at `C:\Users\Administrator\Tools\mingit` (outside the repository) and the stored GCM credential for pushes and the merge API.

### Verified behavior (CI evidence)

- `node scripts/verify-recovery-vector.mjs` exits 0 with `HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk` (re-run before each push in this session).
- Red run [#16](https://github.com/EugeneHil/soltempo-ios/actions/runs/47160181618) observed 13 `RecoveryViewModelTests` tests failing with 29 issues against the inert skeleton (`558358a`) for exactly the expected unimplemented behaviors, while the existing `WalletTests` and the fixture test stayed green.
- Green run [#19](https://github.com/EugeneHil/soltempo-ios/actions/runs/47169856797) passed 25/25 tests (`f534ac8`, Xcode 16.4 on `macos-15`, iOS 18.5 simulator): 13 `RecoveryViewModelTests` + 11 `WalletTests` + `RecoveryFixtureTests`.
- Verified custody-screen behavior: cold starts land on `.active`, `.empty` or `.locked` per store state; create shows backup words without installing; cancel clears transient input, discards the challenge and onboarding restarts; confirm installs and activates; recovery accepts the canonical twelve words and clears input; invalid words show an actionable error and leave the slot untouched; a locked store surfaces a recoverable locked phase whose retry restores the interrupted recovery flow (or onboarding after a cold start); occupied-slot and storage-failure attempts return to the active wallet with an error, preserving the installed identity; background and inactive scenes obscure sensitive content.
- `RecoveryViewModel` is a main-actor `@Observable` view model over the injected `WalletActor`. `WalletView` renders the phases with suggestion-free, non-copyable secret presentation (autocorrection and capitalization off, `.textSelection(.disabled)` on displayed words) and shields the scene in the app switcher. `DesignTokens` supplies shared UI values. `SolTempoApp` binds the real `KeychainSigningKeyStore`.

### Platform findings recorded for later tasks

1. **Addresses are base58 of the raw Ed25519 public key** (no SHA-256 step) — caught by CI at `1057cdc`'s parent, fixed in `1057cdc`.
2. **CryptoKit signs Ed25519 with a hedged (nonce-randomized) construction on current runtimes**: four valid signatures of one message by one key were observed across calls; every signature verifies against the public key while bytes differ. Signature checks therefore assert validity, not byte stability; the seed and address oracles stay byte-exact (`968e909`).
3. **Local SwiftPM packages emit arm64-only modules**, so Debug simulator builds need `ONLY_ACTIVE_ARCH = YES` (already set project-wide, `073e045`); `XCLocalSwiftPackageReference` belongs in `PBXProject.packageReferences`, not main-group children (`e1c9aee`). Old-style pbxproj files are not parseable by Python's plistlib even when valid — a lenient structural validator was used offline; semantic wiring is only provable in Xcode/CI.
4. **Hosted macOS runner capacity fluctuates on both pools**: `macos-26` saturates (`e7adf5b` switched the workflow to `macos-15`), and on 2026-12-03 `macos-15` also cancelled jobs after ~15 queued minutes. An API-driven rerun loop (rerun on `cancelled`, poll to completion) was the working mitigation; treat a cancelled run as capacity, not signal.
5. **Devnet genesis identity verified live on 2026-12-03**: `getGenesisHash` on `https://api.devnet.solana.com` returns `EtWTRABZaYq6iMfeYKouRu166VU2xqa1wcaWoxPkrZBG`. Pin this hash in `DevnetRPC` for Task 3.

### Branch history (all fast-forwards, no force-push)

`c42b9ff` red tests + package skeleton → `e1c9aee` package reference fix → `073e045` arch fix → `1f3fb54` require-macro fix → `5171205` green implementation → `4825e90` docs → `d210614` signature unwrap fix → `1057cdc` raw-key addresses → `097517c` oracle + isolated signing calls → `4b36cb9` hex diagnostics + seed oracle → `e7adf5b` runner switch → `968e909` validity-based signature checks → `7cc0e23` docs → PR #2 merged. Custody screen: `cdef35f` red tests + skeleton → `d10a878` os import → `558358a` red-phase alignment → `7695513` green implementation → `f534ac8` await fix → docs (this commit). ADR 0001 records the no-third-party-crypto decision.

## Blockers

None. Hosted macOS runner capacity fluctuates; the rerun loop is the standing mitigation.

## Resume

1. Task 3: write `TransactionQuoteTests` first per red-green discipline — non-Devnet genesis, more than nine decimals, lamport overflow, a missing fee, insufficient funds including fee, simulation rejection and an expired quote; assert the signer receives zero requests in each case. Push and observe red in CI.
2. Implement `DevnetRPC` (pinned endpoint `https://api.devnet.solana.com` and genesis `EtWTRABZaYq6iMfeYKouRu166VU2xqa1wcaWoxPkrZBG`, confirmed commitment) and `quote(_:)` on an injected service; then display the staking quote and enforce the owner's wallet as the withdrawal destination. Exercise a successful preview with a fixture stake message and a fake RPC.
3. Keep pushes and merges through reviewed PRs into `develop`; the stored GCM credential covers git push and the merge API used for PR #1–#3.
