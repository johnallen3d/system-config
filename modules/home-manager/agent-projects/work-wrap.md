## Work completion lifecycle

Follow work instructions (`## Authorization`, `## Slack posts`, `attribution-instructions.md`)
and `agent-kit` skills (`conventional-commits`, `authoring-commits`, `gh-pr-ops`).

**Hard boundaries:** NEVER merge into `main` (`git merge` or `gh pr merge`), push to `main`,
force-push, amend/squash/reset/stash, deploy/release, touch Fizzy, auto-create a GitHub
issue or PR from scratch, or manually delete the task worktree (only `switchyard stop_task`
removes it when archiving).

1. **Inspect live state and classify.** Check `git status`, canonical worktree/branch
   (`git worktree list --porcelain`, `git rev-parse --path-format=absolute --git-dir --git-common-dir`),
   commits ahead of `main`, live PR state (`gh pr view` — `OPEN`, `MERGED`, `CLOSED`, or
   none), `switchyard link`, and this session's spawned child tasks (`list_tasks` entries
   whose `parent_task` is this task). Note any trailing instructions in `Arguments`.
2. **Execute the matching path.**
   - **Code-change path** (uncommitted changes or unpushed/unmerged commits):
     - Require an existing GitHub issue and `OPEN` PR for this branch. If either is missing,
       if the PR is `CLOSED` (unmerged), or if the PR is `MERGED` with uncommitted changes or
       unpushed commits remaining, emit `WRAP BLOCKED` (never discard changes or push to a
       closed/merged PR).
     - For intentional uncommitted changes or unpushed commits on the open PR: run the
       smallest relevant validation, verify attribution and commit scoped changes
       (`Resolves #<issue>`, safe `-F` commit; no empty commits), run a normal `git push` to
       the existing open PR's head branch (never pushing a branch with no PR), and update the
       PR description if the diff materially changed.
     - Confirm `switchyard link` includes both the issue and PR while the branch exists.
     - Wait for CI (`gh pr checks --watch`). No checks configured is not a blocker; any
       failing check emits `WRAP BLOCKED`.
   - **Already-merged PR or no-code / ops / coordinator path:**
     - Do not create an issue or PR; unexpected uncommitted changes emit `WRAP BLOCKED`.
     - Execute and verify the live outcome of any requested trailing/operational actions.
3. **Clean up, hand off, and archive.**
   - Stop task-owned local dev servers (`mise run tear-down` where applicable) and remove
     stray temp files. Never manually delete the task worktree.
   - For this session's spawned child tasks only (`parent_task` = this task): archive
     finished, clean children via `switchyard stop_task` with a concise `handoff`; if any is
     still running, dirty, or has failing CI, emit `WRAP BLOCKED`.
   - Follow `## Authorization`: wrap never archives on its own; if John asked to archive this
     session and wrap is not blocked, call `switchyard stop_task` with a concise `handoff`
     (issue, PR URL, CI status, children archived, follow-ups) in the final turn (never
     archive when `WRAP BLOCKED`). Otherwise report that summary directly.

### Blocked outcome

If a required step fails or hits a boundary, lead with this fenced box before any summary —
never lead with "done", "fixed", "completed", or "ready to push":

```text
+------------------------------------+
|     WRAP BLOCKED - NOT COMPLETE     |
+------------------------------------+
```

- **Blocker:** failed/stopped step and exact reason (concrete paths, refs, checks, or tasks).
- **Not finished:** required stages still pending or skipped.
- **Impact:** what John still cannot rely on.
- **Next action:** smallest safe unblock step (one targeted question if John must decide).
- **Resume:** rerun `/wrap` here after unblocking; wrap has not auto-resumed and this
  session stays unarchived.

Then briefly list what succeeded, commit/PR state, and the retained branch/worktree.
