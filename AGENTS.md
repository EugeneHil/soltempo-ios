# SolTempo repository instructions

SolTempo is an iOS project for Solana devnet. Keep the GitHub repository public and keep development, tests, and demos on devnet.

## Collaboration

- Use Russian in chats with the maintainer. Use English in the repository, including code, comments, documentation, commit messages, and PR titles and descriptions.
- Resume from [docs/HANDOFF.md](docs/HANDOFF.md). Update it with verified progress, the next concrete step, and any blocker at a handoff. Keep the active plan's checkboxes current.
- Suggest `/clear` or context compaction around 30–40% context usage, or earlier at a natural boundary when more work remains. First commit the work, update the plan checkboxes, and record enough context in the handoff for a fresh session to resume.

## Development workflow

- Apply the relevant Superpowers skills. Brainstorm and plan before implementing features, isolate changes in a worktree when needed, follow test-driven development, request review, and verify before reporting completion. Use systematic debugging for failures.
- Use `gpt-6.2-astra` for brainstorming, planning, review, and other complex tasks, including cryptography. Use `gpt-6.2-sol` for routine implementation and simple tasks.
- For behavior changes, write a failing test, confirm that it fails for the expected reason, implement the smallest change that passes, and refactor with the tests green. Maintain at least 80% line coverage. Run the available build, lint, test, and coverage checks before opening a PR and record the results.
- Use Swift Concurrency exclusively for asynchronous application code, including async/await, actors, and AsyncStream. Adapt callback-based APIs at the boundary. Keep warnings as errors.
- Add an ADR in `docs/adr/` before introducing a dependency. Consult current documentation with Context7 when the task depends on an external tool or library, using the project's version when known.
- Use shared design tokens for UI values. Extend the token definitions when a new shared value is needed.

## Branches and releases

- Use `feature/ST-<number>-<slug>`, `fix/ST-<number>-<slug>`, `chore/ST-<number>-<slug>`, or `spike/ST-<number>-<slug>`. Open work PRs against `develop`.
- Use Conventional Commits. Do not commit or push directly to `develop` or `main`, bypass checks with `--no-verify`, or force-push.
- Release through a PR from `develop` to `main`, then tag the release commit on `main` with `vX.Y.Z`.

## Secrets

- Keep credentials, API tokens, signing keys, wallet private keys, seed phrases, and mnemonics out of the repository, logs, screenshots, and PRs. This includes devnet wallets.
- Avoid reading or editing local secret files. Commit example configuration only with placeholders. Clearly identified public test vectors are allowed in fixtures.
