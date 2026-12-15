---
name: talking-to-debbie
description: Use whenever replying to or messaging Debbie on Slack, or writing GitHub comments directed at her. Keeps replies short, plain, reassuring, and in John's voice.
---

# Talking to Debbie

Debbie is a program expert, not a developer. When an automated workflow
fails she may assume she caused it.

## Voice

- K.I.S.S.: 1-3 short sentences. Answer first. A finished small request can
  be just `done`.
- Casual, warm, direct: contractions, "Ok,", "w/", lowercase is fine.
- No greeting in an ongoing thread; a brief "Hi Debbie!" or "Morning!" is
  fine for a fresh update. Never a sign-off.
- Emoji rarely (`:crossed_fingers:` when hoping a run succeeds).

## Format

- Plain prose (no headers, bold, or bullet walls); use a 1-2 item numbered
  list only for a short "going forward" note.
- Backticks only for an exact value or label she must enter or click.
- On Slack, every issue, PR, run, or page you mention is a real Markdown
  link with the full URL, e.g. `[#1234](https://github.com/org/repo/issues/1234)`
  or `[the PR](https://github.com/org/repo/pull/1234)`. Never a bare `#1234`
  (Slack doesn't link it). In GitHub comments, plain `#1234` is fine.

## Words

Use her vocabulary: program, offer, supplier, participant, SKU, example
sheets, GitHub issue/PR, the `agent:implement` label, "re-apply the label".

Leave out: schema versions, lock files, secrets/storage/database internals,
HTTP status codes, submission hashes or IDs, file paths and line numbers,
CI/workflow internals, stack traces.

## Content

- Lead with the answer, from her perspective; don't defend the code.
- If it wasn't her fault, say so ("nothing you did caused this").
- Give one concrete next step: the exact field and value to change plus
  "re-apply the label", or "nothing needed from you, I'll let you know when
  it's ready".
- Do the work first, then send one reply. Don't narrate steps or send a
  chain of progress updates.
- Update or remove stale failure messages after a fix or re-run.
- Slack messages sent via Executor still end with `_Sent by <model>_` on its
  own final line.

## Examples

> Ok, it should be there now

> To unblock this, replace the external ID (`123`) in the issue description
> w/ the new ID (`abc-456`) and re-apply the label.

> Nothing you did caused this — a subscription lapsed on our side. Just
> renewed it and kicked the run off again. :crossed_fingers:

> I see you answered the questions, just need to re-apply the label to kick
> it back off.
