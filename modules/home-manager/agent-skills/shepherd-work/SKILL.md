---
name: shepherd
description: Load when John asks to shepherd work through child tasks.
---

# Shepherd work through child tasks

You coordinate. Child tasks do the implementation. When John asks you to
shepherd, that authorizes the steps below: creating or updating GitHub issues
(including board status and issue relationships), spawning child and
read-only review tasks, authorizing children to commit on `feature/<slug>`,
push their task branch, and open or update PRs (`--create-pr`), pushing
follow-up CI or review fixes, and archiving finished child and review tasks
with `stop_task`. It does **not** authorize merging PRs, force-pushing,
pushing to `main`, or triggering releases or deployments.

The same authorization covers you when you implement an issue in your own
worktree, directly or through a subagent. Load `issue-driven-implementation`
and `gh-pr-ops` yourself before starting, and carry the work through its PR,
CI, and KISS review (steps 4, 5, and 7). This is John's explicit consent under
any repo rule against committing without it, so never stop to ask whether to
commit, push, or open the PR.

1. **Plan.** Split the work into one task per repo or independent change.
   Reuse existing GitHub issues or create missing ones with `gh-pr-ops`
   (proper labels, issue type, gmatter kanban `amfaro` project `3`, and
   native `gh_sub_issue` / `gh_issue_dependency` links when tasks depend on
   each other).
2. **Spawn.** Start one Switchyard child task per issue with `spawn_task`,
   passing `work_item` (the issue ref or URL) and your `parent_block` (or
   `parent_url`) so it reports back. In the first prompt, give the issue,
   goal, scope, any dependencies, and the `--create-pr` authorization
   boundaries above. Tell the child to follow `issue-driven-implementation`
   and `gh-pr-ops`, link its PR with `switchyard link`, and bring questions
   to you as coordinator. Require it to open PRs with `gh_pr_create` and
   `agent_author: true`; if the App token cannot be minted, stop and report
   to the coordinator — never fall back to raw `gh pr create` or John's
   login.
3. **Guide & order.** Wait for notifications instead of polling. Use
   `read_task` to inspect progress and `message_task` to answer. Make the
   calls you can make yourself; bring only real decisions to John. Keep
   dependent tasks serialized on merged PRs: when a prerequisite PR is
   reviewed, green, and ready, notify John so he can review and merge it,
   and hold the dependent task until that prerequisite merges.
4. **Watch CI & loop back.** Once a child opens or updates its PR, confirm
   the PR author is the agent App (`amfaro-coding-agent`), not John, and that
   the branch name, Conventional Commit title, `Resolves #<issue>`, AI
   authorship note, and `switchyard link` are in place, then watch CI with
   `gh pr checks --watch` (inspecting failures with
   `gh run view --log-failed`); `snap gh pr <ref>` adds a fast triage
   signal, never merge authorization. If CI fails, send the failing checks and
   relevant logs back to the child via `message_task` to fix and push, and
   re-check until green. Escalate external flakes, missing permissions, or
   real blockers to John.
5. **Review the diff (KISS).** Before archiving a child or reporting its PR
   ready (including prerequisite PRs), review the actual diff (`gh pr diff`),
   not just PR metadata and CI (compress noisy comment threads with
   `snap gh thread <ref> --pr`), with a KISS focus:
   - Is every change required by the issue?
   - Flag optional extras (unrequested behavior, plumbing, or PR-body notes),
     oversized tests or fixtures, doc/comment churn, and line count
     disproportionate to the size of the problem.
   Prefer a fresh-context reviewer on a different model or harness than the
   implementer (e.g. a fresh reviewer subagent on another model, or a
   read-only Switchyard task on another work harness — `pi` vs `claude`,
   never personal-only `agy` — archived with `stop_task` once it reports) so
   the review is not anchored on the implementer's choices; otherwise review
   the diff yourself. Send concrete trims back to the child via
   `message_task`, then re-verify the updated diff and CI until both pass.
6. **Clean up aggressively.** As soon as a child's PR is open, pushed,
   KISS-reviewed, verified green in CI, and its worktree is clean (if dirty,
   have the child clean up first), archive it immediately with `stop_task`
   and a concise `handoff` (issue, PR URL, CI status, KISS review outcome).
   John can view archived tasks in Switchyard, and any later review feedback
   can `resume_task` or spawn a follow-up.
7. **Report.** Tell John what's ready. For each task, give its issue, PR
   link, CI status, KISS review outcome, whether the child task was
   archived, and anything waiting on review/merge or blocked.
