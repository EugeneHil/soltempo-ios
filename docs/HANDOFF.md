# SolTempo handoff

## Current checkpoint

The owner selected public visibility and approved the scope and Guardian-style SDLC. GitHub reports [EugeneHil/soltempo-ios](https://github.com/EugeneHil/soltempo-ios) as public. The foundation branch is `chore/ST-1-project-foundation`, targeting `develop`. The [design](superpowers/specs/2026-12-01-soltempo-design.md), [plan](superpowers/plans/2026-12-01-soltempo-v1.md) and [repository instructions](../AGENTS.md) carry the decisions.

- Task 1 supplies a public twelve-word recovery fixture and an offline Node verifier using the runtime's Ed25519 implementation. The verifier reproduced the published Base58 address. The initial incomplete verifier and an isolated corrupted-address control failed with exit code 1.
- Astra reviewed the design. Task 2 preserves an active key on attempted replacement. Task 4 reconciles the original transaction when the network outcome remains unknown.
- Development can continue from Windows using the standard GitHub-hosted macOS runner. Pull requests target `develop`. Use the checks for the exact PR head to inspect the simulator and Node results.
- Native key derivation, Keychain custody, staking, coverage and live Devnet verification remain open.

## Resume

1. Run `git status --short --branch` and inspect [foundation PR #1](https://github.com/EugeneHil/soltempo-ios/pull/1). Both workflows run on PR updates. The iOS job checks the named XCTest result in the xcresult bundle before it can pass.
2. Run `node scripts/verify-recovery-vector.mjs` from the repository root. Expect `HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk`. Never fund the fixture address.
3. Continue Task 2 with the canonical-address Swift Testing case for the local WalletCore package on a hosted simulator or local Mac. Observe the failed recovery assertion before implementing derivation. Record the selected library in an ADR before integration. Keep the fixture in the test bundle.
