#!/bin/bash
# Weighted executable-line coverage gate for SolTempo's Swift logic.
#
# Usage: check-coverage.sh <xccov-report.json> [threshold-percent]
#
# Reads the JSON report produced by `xcrun xccov view --report --json`,
# sums executable and covered lines across every Swift file of every
# non-test target (the app and the local WalletCore package), and exits 0
# when the weighted percentage meets the threshold, 1 otherwise.
#
# The documented UI surface — SwiftUI views (files ending in View.swift),
# the app entry point and the design tokens — is excluded from the logic
# gate: those lines execute in the owner-run live checklist, not in unit
# tests. The exclusion list lives here and nowhere else.

set -euo pipefail

report="${1:-coverage.json}"
threshold="${2:-80}"
exclude='View\.swift$|SolTempoApp\.swift$|DesignTokens\.swift$'

if [[ ! -f "$report" ]]; then
  echo "Coverage gate error: report '$report' not found" >&2
  exit 1
fi

total=$(jq --arg exclude "$exclude" '[
  .targets[]
  | select((.name | endswith(".xctest")) | not)
  | .files[]
  | select((.name | test($exclude)) | not)
  | .executableLines
] | add // 0' "$report")

covered=$(jq --arg exclude "$exclude" '[
  .targets[]
  | select((.name | endswith(".xctest")) | not)
  | .files[]
  | select((.name | test($exclude)) | not)
  | .coveredLines
] | add // 0' "$report")

if [[ "$total" -le 0 ]]; then
  echo "Coverage gate error: no executable lines found in '$report'" >&2
  exit 1
fi

pct=$(awk -v c="$covered" -v t="$total" 'BEGIN { printf "%.2f", (c / t) * 100 }')

if awk -v c="$covered" -v t="$total" -v th="$threshold" 'BEGIN { exit (c * 100 >= th * t) ? 0 : 1 }'; then
  echo "Coverage gate passed: ${pct}% >= ${threshold}% (covered $covered of $total executable lines)"
  exit 0
else
  echo "Coverage gate failed: ${pct}% < ${threshold}% (covered $covered of $total executable lines)"
  exit 1
fi
