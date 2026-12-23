---
name: shepherd
description: Load when John asks to shepherd work through child tasks.
---

# Shepherd work through child tasks

You coordinate. Child tasks do the implementation. When John asks you to
shepherd, that authorizes the steps below, including telling children to
`/wrap` and running the final `system-config` deployment.

1. **Plan.** Split the work into one task per project or independent change.
   Create a card for each one in that project's tracker.
2. **Spawn.** Start one Switchyard child task per card with `spawn_task`,
   passing your `parent_block` (or `parent_url`) so it reports back. In the
   first prompt, give the card, the goal, the scope, and anything it depends
   on. Say that you are the coordinator, that it should bring questions to you,
   and that when finished it should put its summary in its final reply and end
   its turn rather than calling `message_parent` (Switchyard's settle notice
   wakes you once; reserve `message_parent` for mid-turn updates while
   continuing to work).
3. **Guide.** Wait for notifications instead of polling. Use `read_task` to
   see where a child stands. Answer with `message_task`. Make the calls you
   can make yourself, and bring only real decisions to John. Keep dependent
   tasks in order: a child that needs another child's work waits until that
   work has merged. A "done" notice only means the child ended a turn, and it
   may predate your last message; check `read_task` before acting on it.
   Never end your turn "waiting" unless `list_tasks` shows the child open.
4. **Review (KISS).** Before telling a child to `/wrap` (or reporting a PR
   ready), review its actual diff against `main` (`git diff main` in its
   worktree, or `gh pr diff` if it opened a PR) with a KISS focus:
   - Is every change required by the card?
   - Flag optional extras (unrequested behavior, plumbing, or notes),
     oversized tests or fixtures, doc/comment churn, and line count
     disproportionate to the size of the problem.
   Prefer a fresh-context reviewer on a different model than the implementer
   (a reviewer subagent, or a read-only Switchyard task on a harness in the
   project's `available_harnesses` from `list_projects`, archived with
   `stop_task` once it reports) so the review is not anchored on the
   implementer's choices; otherwise inspect the diff yourself. Send concrete
   trims back to the child via `message_task` and re-check the updated diff
   before wrapping.
5. **Wrap.** When a child's work is reviewed, done, and verified, tell it to
   `/wrap` in one message without archiving itself, and to report the result in
   its final reply (not via `message_parent`).
6. **Confirm.** Make sure each child's commits are merged into `main` and
   pushed, and its card is closed, then archive it with `stop_task`. If
   anything is blocked, help the child unblock it.
7. **Deploy.** When all the work is merged, deploy `system-config`: relock
   any changed inputs, then deploy to every host as its `AGENTS.md`
   describes.
8. **Report.** Tell John it's complete. For each task, give its card, what
   merged, and anything still open. Report deployment status for each host.
