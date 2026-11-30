## Concurrent tasks and deployments

- Concurrent agents and task worktrees are normal. Before activation, discover
  the host's active generation, recorded active source, and in-flight
  deployment. Use the project's coordinator/status command where available.
  For system-config, use `mise exec -- system-config-deploy "$task_path"
  --switch-only` (Mac applies every host; Omarchy, Miller, and Drummer are
  host-local; pass `--replace` only when intentionally replacing another active
  unmerged source). The installed coordinator also supports older task
  worktrees; do not run their pre-lock activation scripts. Inspect status with
  the installed coordinator script
  `~/.local/share/system-config-deploy/.mise/scripts/deployment_state.py`
  (`python3 SCRIPT status "$task_path"`).
- Each host tracks at most one active source (clean `main`, dirty `main`, or one
  task branch containing local `main`), materialized in an automatically cleaned
  temporary directory backed by pinned Git snapshots rather than a linked
  worktree. Leave task branches, indexes, source worktrees, and credentials
  alone. Re-deploying the same branch or absorbing an active source already
  integrated into `main` proceeds cleanly; deploying over a different active
  unmerged source stops with its owner and origin unless `--replace` is passed.
- Use the same host-wide activation lock for all deployment entry points. Wait
  for its owner or retry after it finishes; do not bypass it, kill another agent,
  or restart active agents to obtain a fresh environment. Re-read provenance
  under the lock, and retain it through activation and outcome recording.
- Escalate only a precise blocker: a different active unmerged source that needs
  a decision to merge or `--replace`, unrecorded activation/rollback,
  unreproducible source, uncertain ownership, or missing authorization.
  Investigate ordinary provenance recovery yourself: adoption requires an exact
  evaluated-output match to the installed generation plus verified ownership.
  Never guess from worktree timestamps or adopt unactivated changes merely
  because a build succeeds.
- Deploying never authorizes commits, task-branch merges/rebases, pushes,
  worktree removal, service restarts, or closure of another task's card.
  Preserve per-host verification and report partial deployments explicitly.
