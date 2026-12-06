# SolTempo

SolTempo is an independent iOS portfolio project for native SOL staking on Solana Devnet. It follows one position from delegation through withdrawal and answers a practical question: when can the owner spend the SOL again?

## Interview demo

Restore a disposable wallet, sign deactivation of a prepared Devnet stake account on the device and open the transaction in Explorer. Interrupt the connection after submission, relaunch and reconcile the original signature. Explain why a confirmed deactivation can still leave SOL unavailable for withdrawal.

## Documentation

- [Architecture](docs/ARCHITECTURE.md) — layers, data flow, setup and verified limitations.
- [End-to-end release checklist](docs/e2e-checklist.md) — the owner-run live evidence list.
- [Learning research](docs/research/interview-guide.md) and the [comprehension experiment](docs/research/comprehension-experiment.md) — prepared interview materials; interviews are owner-run and the repository holds only synthetic records.
- Read [the design](docs/superpowers/specs/2026-12-01-soltempo-design.md) for the approved product scope and [the implementation plan](docs/superpowers/plans/2026-12-01-soltempo-v1.md) for milestones.
- Read [the handoff](docs/HANDOFF.md) for the current branch, verified behavior and first open task.
- Follow [the project rules](AGENTS.md) when working from Codex or Claude.

## Development

The first executable check verifies a public recovery vector. From the repository root, run:

```sh
node scripts/verify-recovery-vector.mjs
```

The public fixture is for compatibility testing. Use a freshly generated devnet-only wallet for the live demo.

Pull requests to `develop` and `main` run the offline verifier on Linux and, on a standard GitHub-hosted macOS runner, the full native suite with warnings as errors plus a coverage gate: the weighted executable-line coverage of Swift logic must reach 80 percent (`scripts/check-coverage.sh` over the `xcrun xccov` report; CI also proves the gate rejects a synthetic 79% report and accepts 80%). The iPhone simulator test loads the public fixture from the XCTest bundle and checks that the app's own resource bundle excludes it.
