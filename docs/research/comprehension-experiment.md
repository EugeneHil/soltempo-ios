# SolTempo comprehension experiment — analysis template

**Study status:** prepared; no sessions have been run. Every number in this
file is explicitly synthetic. Real findings are appended in dated entries
below this template only after sessions happen, and the repository never
receives raw participant data.

Owner-run: the interview itself follows
[interview-guide.md](interview-guide.md); this file defines the measurement
and its reporting shape.

## Design

Two-group between-subjects comparison with one primary response per
participant.

- **Variant A** sees the technical status of the freshly deactivating
  position.
- **Variant B** sees the technical status **plus** the plain-language
  explanation of withdrawal timing.
- Both groups hear the same fixed question, verbatim:
  **"Can you transfer this staked SOL immediately?"**
- The correct answer for a freshly deactivating position is **"No"**.

## Primary metric

For group G with assigned count `n_G`, respondents `r_G ≤ n_G`, and correct
(first response) count `c_G`:

- `p_G = c_G / r_G` — the proportion answering "No".
- Report for each group: `c_G` (correct responses), `r_G` (respondents),
  `n_G` (people assigned), missing responses `n_G − r_G`, and `p_G`.
- The reported effect is `Δ = (p_B − p_A) × 100` percentage points.
- If a group has no responses (`r_G = 0`), its proportion and `Δ` are marked
  **unavailable** rather than zero: absence of responses is not evidence.

A response counts as correct only if the first unprompted answer is clearly
negative ("No", "not until the epoch passes", "no, it is cooling down").
Ambiguous or hedged first answers count as incorrect; the moderator's
verbatim note decides.

## Reporting template

| Group | Correct | Respondents | Assigned | Missing | p | Δ (pp) |
|---|---|---|---|---|---|---|
| A | — | — | — | — | — | — |
| B | — | — | — | — | — | — |

## Synthetic dry run (rubric check)

The rubric is validated against explicitly synthetic records before any real
session:

| Group | Correct | Respondents | Assigned | Missing | p | Δ (pp) |
|---|---|---|---|---|---|---|
| A | 1 | 2 | 3 | 1 | 0.500 | +16.7 |
| B | 2 | 3 | 3 | 0 | 0.667 | +16.7 |

- `p_A = 1/2 = 0.500`, `p_B = 2/3 ≈ 0.667`,
  `Δ ≈ (0.667 − 0.500) × 100 = +16.7` percentage points (rounded to one
  decimal).
- The missing response in A is reported, not silently dropped: respondents
  (2) and assigned (3) appear separately.
- These numbers are synthetic. They demonstrate the arithmetic and the
  reporting shape only.

## Pilot rule

A five-person pilot, if run, is labeled **exploratory** in every note; its
numbers are never reported as findings and never appear in release evidence.
Real findings are recorded only in dated entries appended below this
template after moderated sessions, and only as the aggregate table above.

## Dated findings

_(none yet — sessions have not been run)_
