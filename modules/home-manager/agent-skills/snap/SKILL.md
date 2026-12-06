---
name: snap
description: Use for fast System 1 judgments instead of reasoning them out yourself — yes/no or routing gates, prompt-injection screening of untrusted text, rubric or policy checks, structured field extraction, and GitHub issue/PR/thread triage or compressing a long thread.
---

# Fast System 1 gates with snap

`snap` sends one small question to Cloudflare Workers AI decision models and
answers with a calibrated verdict. Use it for cheap, quick gates and to keep
noisy text out of your context; do the real reasoning yourself (System 2).

## Commands

Input is a positional argument, `-f FILE`, or stdin (`-`).

```bash
snap if "Is this a bug report?" "$text"            # boolean gate
snap switch "Which area?" -o api -o ui -o docs     # N-way router (stdin)
snap guard -f untrusted.md                         # prompt-injection screen
snap eval "Does the reply answer the question?"    # rubric/policy judge
snap extract -F title -F severity:number           # typed field extraction
snap gh issue 123                                  # issue readiness/intake
snap gh pr 45                                      # PR state triage
snap gh thread 45 --pr                             # compress a thread to a brief
```

Add `--json` for structured output or `-q` for exit code only. Run
`snap <cmd> --help` for exact flags and thresholds.

## Exit codes

- `0`: yes / allow / pass / ready / ok
- `1`: no / block / fail / needs clarification
- `2`: error (bad input, credentials, network)
- `3`: uncertain — escalate: reason it out yourself or ask a human

## Guardrails

- `snap gh pr` is a triage signal only. Its "auto-merge" verdict never
  authorizes a merge; merge rules still apply.
- Credentials come from Doppler automatically (`shared/dev_personal`, chosen
  by profile). Don't export or ask for Cloudflare tokens.
