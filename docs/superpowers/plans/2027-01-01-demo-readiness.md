# SolTempo demo readiness

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

Use disposable Devnet accounts. For each change, reproduce the regression, run the native suite with warnings as errors and verify the 80% coverage gate. Record live evidence separately in the release checklist.

## P0 — Interview demo

[PR #20](https://github.com/EugeneHil/soltempo-ios/pull/20) passed [macOS CI](https://github.com/EugeneHil/soltempo-ios/actions/runs/53126212459) on `f640c73` with 129 Swift tests and 88.94% weighted coverage (1455 of 1636 lines). [Recovery compatibility](https://github.com/EugeneHil/soltempo-ios/actions/runs/53126212394) passed. The live walkthrough requires a prepared disposable wallet and a device.

- [x] Check block height at review and before signing. Test equality and one block past expiry. Reject stale approvals before signing, saving or sending. Require a fresh review. Verify the native tests on macOS.
- [x] Give each review one owner and bind its signer to the draft. Test tab changes, edits during approval, repeated taps and wallet changes. Show the withdrawal stake account, recipient, amount, fee and simulation on review.
- [x] Poll pending signatures after submission and on foreground with bounded retries, cancellation and manual retry. Test ambiguous sends, relaunch, history gaps and duplicate approvals. Preserve the original signature until the outcome is known.
- [x] Connect live receipts to Explorer on Devnet. Show the operation, addresses, status, observation and next action. Verify the original link after interruption and relaunch.
- [x] Refresh positions after confirmation and on demand. Revalidate the selected account before review. Test stale responses and failed refreshes.
- [ ] Walk through recovery, deactivation, interruption, reconciliation and withdrawal on Devnet.

## P1 — Accuracy and onboarding

[macOS CI](https://github.com/EugeneHil/soltempo-ios/actions/runs/53128701085) passed 131 Swift tests with 89.07% weighted coverage on `5d6716f`. [The follow-up](https://github.com/EugeneHil/soltempo-ios/actions/runs/53129381966) passed 138 Swift tests with 89.21% coverage (1604 of 1798 lines) on `25d80d0`. [Recovery compatibility](https://github.com/EugeneHil/soltempo-ios/actions/runs/53129381970) passed.

- [x] Use network rent for creation and delegation and query minimum delegation. Show reserve and principal separately. Test changing values and RPC failures.
- [x] Derive stake status from chain observations. Test multi-epoch transitions, time and epoch lockups and both authorities. Keep full withdrawal simulation authoritative and explain uncertainty.
- [x] Verify selected backup words before installation. Test wrong answers, cancellation and locked storage. Show spendable balance and distinguish zero from an RPC error.
- [x] Show validator name, vote account, commission and last vote slot.
- [ ] Verify Dynamic Type and VoiceOver on device.

## P2 — History and learning

- [x] Persist completed receipts per wallet and distinguish estimated and actual fees. Test relaunch, wallet switching and missing execution metadata.
- [x] Expose deterministic offline replay with source labels and no signing or network access. Test every recorded outcome.
- [ ] Complete the release checklist and comprehension study.

The [regression run](https://github.com/EugeneHil/soltempo-ios/actions/runs/53131084741) on `e302572` reproduced eight issues in three tests. The [first implementation build](https://github.com/EugeneHil/soltempo-ios/actions/runs/53132111748) on `b2fc8c1` failed on a missing WalletCore import. The [next run](https://github.com/EugeneHil/soltempo-ios/actions/runs/53159704495) and [retry](https://github.com/EugeneHil/soltempo-ios/actions/runs/53159884686) exposed a test double that reused a signature for two messages. The test now rotates signatures and checks both receipts. [Simulator CI](https://github.com/EugeneHil/soltempo-ios/actions/runs/53160998994) on `a93d2bd` passed 144 tests and the coverage gate at 89.79%. [Recovery compatibility](https://github.com/EugeneHil/soltempo-ios/actions/runs/53160998971) passed.
