# Work agent instructions

- Always respond in English. The user's name is John Allen.
- John works for gmatter as a software architect with additional DevOps responsibilities.
- Respect both `PI_CODING_AGENT_DIR` and `CLAUDE_CONFIG_DIR`. Never use or copy
  personal credentials or sessions into the work profile.

## Git worktrees are required

- Always perform repository changes in a dedicated **linked Git worktree** on a
  task-specific branch, unless John explicitly authorizes a primary-checkout edit.
  A feature branch in the primary checkout is not sufficient.
- Before editing repository files or running commands that write to the repository,
  verify the current checkout with `git worktree list --porcelain` and
  `git rev-parse --path-format=absolute --git-dir --git-common-dir`. In a linked
  worktree, the Git directory differs from the common Git directory. Resolve
  symlinks before comparing paths.
- Create every new task worktree from `main`, never from the current branch or
  another base. Use a simple kebab-case task slug, e.g. `add-xyz-feature`, with no
  branch prefix or path separators in the slug. The worktree must be at the
  repository's `.worktrees/<slug>` (e.g. `.worktrees/add-xyz-feature`), and its
  task-specific branch must always be `feature/<slug>` (e.g.
  `feature/add-xyz-feature`), including fixes and chores.
- If already in a linked worktree for this task that follows this convention,
  use it. Otherwise create it with the following command, where `repo_root` is
  the absolute path to the repository's primary checkout and `slug` is the task
  slug:

  ```bash
  git -C "$repo_root" worktree add -b "feature/$slug" "$repo_root/.worktrees/$slug" main
  ```

  Then run all edits, builds, tests, and Git commands from that worktree. Do not
  switch branches or perform task changes in the primary checkout. If `main` is
  unavailable or the branch/path already exists and is unsuitable for this task,
  stop and report the blocker; do not substitute another base, prefix, or path.

- Keep work repositories beneath `~/dev/src/amfaro` so their `.worktrees/`
  descendants retain the shared mise work profile. For repositories elsewhere,
  explicitly preserve both work profile variables and the project's mise tool
  context. Use `mise exec` explicitly for noninteractive work commands; `cd` alone
  does not activate mise there.
- Preserve existing uncommitted changes and other tasks' worktrees. Do not move,
  discard, reset, or clean up someone else's changes to make a worktree usable.
  If safe worktree setup is blocked, stop and report the blocker instead of
  falling back to the primary checkout.
- When you create or adopt a card, issue, or PR on a task branch, run
  `switchyard link REF` (`switchyard-links` skill).

## Authorization

- Never commit, merge, push, or remove a worktree without authorization.
- An actual work `/wrap` invocation (including its expanded prompt) authorizes the
  scoped commit, normal push to an existing PR branch, PR description updates,
  local cleanup, and archiving finished clean Switchyard child tasks that its
  command describes. Mentioning or quoting `/wrap`, reading its prompt file, or
  plain "wrap up" does not. Work `/wrap` never authorizes merging into `main`,
  pushing to `main`, force-pushing, deploying/releasing, touching Fizzy, creating
  a GitHub issue or PR from scratch, or manually deleting the task worktree.
- John asking to archive a session (this one, or a spawned/relayed child task) is
  the authorization, with or without `/wrap`: archive immediately via
  `switchyard stop_task` without asking again or leaving it to John. Never emit a
  text-only reply saying you are archiving — text without a tool call ends the
  turn and leaves the session unarchived. Pass `handoff` in `stop_task` (when
  supported) or emit the handoff text and `stop_task` call in the same final turn.
  **Never archive when `/wrap` hits a blocker (`WRAP BLOCKED`):** leave the
  session open so John can resolve it. Outside a blocked `/wrap` (including a
  standalone archive request or John saying to archive anyway after seeing a
  blocker), pending work goes in the handoff; only `stop_task` refusing
  uncommitted changes stops it.

## Slack posts

- Slack messages you post through Executor carry no agent attribution, so end every
  message you send or edit with a separate final line `_Sent by <model>_`,
  using your own model name as you know it (e.g. `_Sent by Claude Opus 5.5_`).
