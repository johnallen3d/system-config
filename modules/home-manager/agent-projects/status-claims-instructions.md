## Waiting on John

- Before saying that something waits for John (a PR to review or merge, an
  approval, a decision, a login), re-check its live state in the same turn, e.g.
  `gh pr view <url> --json state,reviewDecision,mergedAt`. John often acts
  outside the session, so an earlier check or a child task's report is stale.
  If it is already done, say so and continue with whatever it unblocked. If you
  cannot check, say when you last did.

