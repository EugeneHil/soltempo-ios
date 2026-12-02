# ADR 0001 — Offline recovery compatibility check

Accepted on 2026-12-01 for test tooling.

The first onboarding test needs an expected address independent of the iOS implementation. Keep the public BIP39 example, explicit derivation path and published expected address together in a JSON fixture. Recompute the public key with Node's built-in crypto module and compare its Base58 form. The tool only accepts the checked-in public example. It has no package installation step. Production derivation will require its own dependency decision and tests.

Run the check locally with Node and on a GitHub-hosted Ubuntu runner for PRs to develop or main. Use the runner's installed Node. Use GitHub's official checkout action pinned to the reviewed v6 revision with read-only repository access. This keeps the fixture check independent of both Xcode and a working Solana endpoint. Actual hosted checks will first run when the repository has a PR.
