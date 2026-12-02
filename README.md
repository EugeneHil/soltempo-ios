# SolTempo

SolTempo is an independent iOS portfolio project for native SOL staking on Solana Devnet. It follows one position from delegation through withdrawal and answers a practical question: when can the owner spend the SOL again?

## Interview demo

The planned demo restores a dedicated test wallet on an iPhone, signs a staking transaction on the device, and opens its signature in Solana Explorer. A second stake account prepared in advance lets the presenter demonstrate withdrawal without waiting for an epoch transition. The app will distinguish an estimated time from a withdrawal the network currently permits.

## Development

- Read [the design](docs/superpowers/specs/2026-12-01-soltempo-design.md) for the approved product scope and [the implementation plan](docs/superpowers/plans/2026-12-01-soltempo-v1.md) for milestones.
- Read [the handoff](docs/HANDOFF.md) for the current branch, verified behavior and first open task.
- Follow [the project rules](AGENTS.md) when working from Codex or Claude.

The first executable check verifies a public recovery vector. From the repository root, run:

```sh
node scripts/verify-recovery-vector.mjs
```

The public fixture is for compatibility testing. Use a freshly generated devnet-only wallet for the live demo.

Pull requests to `develop` and `main` run the offline verifier on Linux and XCTest on a standard GitHub-hosted macOS runner. The iPhone simulator test loads the public fixture from the XCTest bundle and checks that the app's own resource bundle excludes it. Wallet recovery and signing are tracked separately in the implementation plan.
