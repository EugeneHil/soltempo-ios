# SolTempo handoff

## Current checkpoint

Work resumed from Windows with no git binary installed; a portable MinGit 2.56.1.2 was set up under `C:\Users\Administrator\Tools\mingit` (outside the repository). The local checkout of `chore/ST-1-project-foundation` was one commit ahead of origin (`c2b59ef` docs checkpoint); no stored GitHub credentials exist for the current Windows user, so pushes need the owner.

- PR #1 (`chore/ST-1-project-foundation` → `develop`) was green at head `dfd97bc`: both `verify` and `xctest` check runs reported success.
- The offline verifier was re-run locally: `node scripts/verify-recovery-vector.mjs` exits 0 and prints `HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk`.
- The canonical BIP-39 English wordlist was downloaded from `bitcoin/bips` into `Packages/WalletCore/Sources/WalletCore/Resources/bip39-english.txt` (2048 unique entries; SHA-256 `2f5eed53a4727b4bf8880d8f3f199efc90e58503646d9ff8eff3a2ed3b24dbda`; the published vector's checksum validates against it).
- Task 2 custody slice was implemented on the new local branch `feature/ST-2-wallet-custody` (base `c2b59ef`), following red-green commits:
  - Red `c42b9ff` — `test:` WalletTests (Swift Testing) plus WalletCore package skeleton whose behavior entry points throw `notImplemented`, ADR 0001, and the `SolTempo.xcodeproj` wiring (local package reference, product dependency on both targets, `Tests/WalletTests.swift` in the test Sources phase). pbxproj was structurally validated offline (balanced delimiters, no dangling object references). The red state was reviewed so it fails on assertions rather than compile errors.
  - Green (this commit) — BIP-39 validation/seed, SLIP-0010 Ed25519 at `m/44'/501'/0'/0'`, base58 address, CryptoKit Ed25519 signing, add-only Keychain store (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, no synchronization), the `WalletActor` custody API and the full implementations behind the red tests.
- ADR 0001 (`docs/adr/0001-wallet-core-crypto-primitives.md`) records the decision to use OS crypto primitives without a third-party dependency; deterministic second vector (entropy `00…0f` → words `abandon amount liar amount expire adjust cage candy arch gather drum buyer` → address `Gr8Zs6CuR8trZ5eD8innhZKBU4p5DToXicfu2tPRsJXZ`) anchors generation and checksum handling in tests, cross-checked against a Node mirror of the derivation chain.

## Blockers

1. Nothing is verified in CI yet: Windows cannot run Swift. The red/green behavior of `WalletTests` is only structurally staged.
2. Pushing requires owner credentials (Git Credential Manager has no stored GitHub account for this Windows user) and explicit owner approval for publishing commits.

## Resume

1. Push `feature/ST-2-wallet-custody` to `origin` and open a PR against `develop` (or push the red commit `c42b9ff` first to observe the expected failures on the hosted macOS runner, per the plan's red-green requirement, before pushing the green commit `db333d3`).
2. After CI runs, check `xcodebuild test` results for the named Swift Testing cases (`recoversCanonicalAddress()`, `testChecksumFailureDoesNotInstallKey()`, `testNewWalletRecoversSameAddressInEmptyStore()`, `testLockedKeychainCanRetryAfterUnlock()`) and the existing `RecoveryFixtureTests` isolation check; tick the plan checkboxes only for verified steps.
3. Continue Task 2 with the next unchecked items: inject the wallet service into `RecoveryViewModel` with create, backup, confirm, recover and locked states, then run `WalletTests` plus the fixture verifier in CI, inspect production bundle resources and commit the green slice with the recorded toolchain and simulator identity.
