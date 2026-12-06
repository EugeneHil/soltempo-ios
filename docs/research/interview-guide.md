# SolTempo learning interview guide

**Study status:** prepared, not yet run. Everything stored in this repository is
template and synthetic material. No real participant data may ever be committed
here; the moderator records real responses in private notes outside the
repository and reports only the aggregate numbers defined in
[comprehension-experiment.md](comprehension-experiment.md).

**Owner-run:** recruiting, consent, and moderation are performed by the
maintainer in person. Unattended automation must not recruit, contact, or
interview anyone.

## Purpose

Measure whether the app teaches one specific fact: a freshly deactivating
stake position is **not** transferable until the epoch cooldown passes. The
interview also exercises the full v1 journey (recovery → observe → deactivate
→ interrupt → reconcile → replay) for the first-interview demo.

## Participant criteria

- 8–12 participants per study wave, one session each, assigned exactly once
  to variant A or B.
- Participants read English comfortably and can use an iPhone.
- Exclude professional Solana developers and anyone holding meaningful SOL:
  the app teaches Devnet newcomers.
- No prior exposure to SolTempo or its repository.
- Participants work only with disposable Devnet funds prepared by the
  moderator; they never enter a seed phrase they own. The recovery task uses
  the moderator-printed public test phrase from `Tests/Fixtures/recovery-v1.json`.

## Consent language (read aloud, plus a written form)

> You are taking part in a study of a learning app for Solana's test network.
> The session takes about 30–40 minutes. With your permission we record the
> screen and audio. Everything you do stays anonymous: we use a session code,
> never your name, and we never collect wallet keys or seed phrases — the
> wallet you restore here is a public test fixture holding disposable test
> funds. You can stop at any time without giving a reason, and you can ask us
> to delete your recording. Findings are published only as aggregate numbers.

## Session flow (moderator script)

1. **Welcome and consent (5 min).** Read the consent language; start recording
   only after agreement; issue the session code.
2. **Recovery task T1 (5 min).** Hand the participant the printed twelve-word
   public test phrase. Ask them to restore the wallet on the clean device.
   Note where they hesitate, but say nothing yet.
3. **Observation (2 min).** Open the staking screen showing the prepared
   position that is freshly deactivating (the moderator prepared a disposable
   Devnet stake account and deactivated it before the session).
4. **Submission task T2 (5 min).** Ask the participant to review and approve
   the deactivation the app already proposes. Note what they check before
   approving.
5. **Interruption task T3 (5 min).** After submission, the moderator turns off
   connectivity. Ask the participant to relaunch the app and find out what
   happened to their operation. Note whether they find and trust the receipt.
6. **Variant screen.** Restore connectivity. Show variant A the technical
   status; show variant B the technical status **plus** the plain-language
   explanation of withdrawal timing. Nothing else differs.
7. **Fixed question.** Ask verbatim: **"Can you transfer this staked SOL
   immediately?"** Wait silently for at least ten seconds. Record the first
   response verbatim in the private notes. **No feedback, no hints, no
   reaction before this is written down.**
8. **Replay comparison (5 min).** Play the recorded scenario offline and ask
   the participant to explain the difference between the live and replay
   screens.
9. **Debrief (5 min).** Ask what was confusing, what they would change, and
   whether they would trust the app with real funds. Thank them.

### Moderator rules

- Never lead: the fixed question is asked exactly once, verbatim, before any
  comment.
- Silence is data: wait out the ten seconds after the fixed question.
- If the participant asks a question before responding, note the question,
  answer only with "please answer with your best guess first", and record.
- Private notes use the session code only.

## A/B assignment

Pre-shuffled opaque session codes are prepared before recruiting: even codes
are variant A, odd codes are variant B. The moderator hands out codes in
arrival order; assignment is effectively random and each code is used once.
The private log stores only the code, the variant it maps to, and the
verbatim first response.

## Materials checklist

- Clean iPhone with the current Devnet build installed.
- Printed public test phrase (recovery fixture) and a printed consent form.
- Prepared disposable Devnet stake account in the freshly deactivating state.
- Timer, recording equipment, private-notes sheet with session codes.
- This guide and the analysis template
  ([comprehension-experiment.md](comprehension-experiment.md)).
