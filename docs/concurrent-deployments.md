# Concurrent deployments

[Fizzy #824](https://app.fizzy.do/6284043/cards/824), temporary deployment sources
in [#878](https://app.fizzy.do/6284043/cards/878), simplified to single active source
per host in [#1627](https://app.fizzy.do/6284043/cards/1627).

Concurrent task worktrees are normal, but each host tracks **at most one active
source** at a time (clean `main`, dirty `main`, or one task branch containing local
`main`). The coordinator never stacks multiple unmerged worktrees or collects other
dirty worktrees into a deployment.

## Entry points and discovery

The Nix-managed `system-config-deploy` command packages the current coordinator,
Mac tasks, and Linux (Omarchy/Miller/Drummer) worker independently of the task
checkout. Use it even from older worktrees whose own scripts predate coordination:

```bash
mise exec -- system-config-deploy "$task_path" --switch-only
```

On Mac this applies Mac, Omarchy, Miller, and Drummer in parallel; `--local-only`
explicitly excludes the Linux hosts, and `--replace` explicitly replaces a different
active non-`main` source on target hosts. Existing input-update and harness flags
retain their meanings. On a Linux host (`omarchy`, `miller`, or `drummer`, which
selects `homeConfigurations."johna@<hostname>"`) use work context and an absolute
source path:

```bash
mise -C ~/dev/src/amfaro exec -- system-config-deploy "$task_path" --switch-only
```

Linux activation is host-local and requires `--switch-only` (optional `--replace`);
it never runs a macOS rebuild. Source/history synchronization remains a separate
guarded step for Linux-only recovery. Do not use a raw Home Manager activation to
bypass the coordinator. Current repository `mise update-system` and
`mise run nix-rebuild` also coordinate and accept `--replace`; older task copies
must use the installed command instead.

Inspect each target host **before planning activation**:

```bash
coordinator="$HOME/.local/share/system-config-deploy/.mise/scripts/deployment_state.py"
mise exec -- python3 "$coordinator" status "$task_path"
```

Status reports the actual kernel-lock state, last lock holder metadata, active and
pending receipts, the installed generation, and the host's active source (noting if
an active layer has already been absorbed into `main`). Stale lock metadata is not
an active lock. Receipts live at `~/.local/state/system-config/deployment`, outside
Pi/Claude profiles. They contain Git identifiers, source branch owner, origin path,
generation paths, and pinned Git snapshots, never credentials or session data.
Pending receipts also contain a temporary build path; active receipts do not depend
on a checkout or temporary directory.

Each host has one advisory kernel lock covering source planning, build, activation,
verification, and receipt recording. A second task waits up to ten minutes, then
reports the owner and a retry action. After waiting it re-reads the active
generation and provenance. Normal process exit releases the lock; do not delete lock
files or kill another agent. The Mac lock remains held until every host outcome has
been collected. An interrupt waits for existing children rather than abandoning
their lock; no subsequent activation is started by a cancelled coordinator. These
are cooperative deployment tools, not a security boundary against raw out-of-band
commands or a privileged process killing a deployment's process tree.

## Single active source model

- Task identity is its branch name within this repository. Receipts use version 2
  with a `layers` array (`[]` for clean `main`; 1 entry with `owner`, `origin`,
  `origin_host`, `head`, `base`, and `tree` for a non-`main` branch or dirty `main`).
  Verify task ownership before invoking deployment; do not impersonate another task
  by renaming a branch.
- A private Git index captures tracked changes and nonignored new files without
  altering task/main indexes. Ignored files and host profiles are excluded.
- An incoming source must contain local `main` (so deploying a stale task branch
  never silently reverts integrated commits); rebase onto `main` first if behind.
- **Replacement and conflict rules**:
  - Re-deploying from the **same owner** (same task branch, or `main` when `main` is
    active) replaces its own snapshot cleanly.
  - Deploying when a **different active source** is already integrated into `main`
    (its tree equals `main^{tree}` or a commit in `previous_main..main`, or its clean
    `head` is an ancestor of `main`) automatically absorbs/retires it.
  - Deploying when a **different unmerged source** is active stops before any build
    or activation, naming the active owner and origin. Either integrate/merge that
    source into `main` first, or pass `--replace` to replace it explicitly.
- Deployment source is checked out into the lock owner's OS temporary directory,
  without a `.git` directory, linked worktree, or deployment branch. It contains the
  complete recorded tree, including files marked `export-ignore`. The owner waits
  for build/activation children before automatic cleanup, including failure and
  handled interruption.
- Git refs under `refs/system-config/trees/` and `refs/system-config/commits/`
  retain source trees and baseline commits through GC. Active receipts validate
  these pinned snapshots directly, not the continued existence of a build directory.
  Pre-activation and completion additionally verify the live temporary source,
  including unexpected ignored files. Interrupted activation can recover an exact
  installed pending generation after temp cleanup.
- Each Linux host fast-forwards clean `main` from Mac's bundle, reconstructs the
  transported tree via a private Git index (no transport worktree), and plans/applies
  against its own receipt (honoring `--replace` from the deployment manifest).
- After deployment, `update-system` and `system-config-deploy` summarize each host's
  active source (`main` or active branch) and warn if hosts disagree (source drift).

An active receipt binds the exact generation to its reproducible source snapshot. A
pending receipt is written before activation. Success records it as active; if the
caller dies after successful activation, the next invocation recovers only an exact
installed-generation match with validated source. A failed build keeps the previous
active receipt. Live-source tampering, missing pinned Git objects, generation drift,
or an out-of-band rollback stop before another activation. Keep artifacts for
investigation. One host failing remains a **partial deployment**, even if the others
succeed. Installed configuration and effective runtime verification remain required;
a receipt/build alone does not prove application behavior or authorize a restart.

## First adoption / recovery

Before the first coordinated activation, identify the source of the installed
generation using the active-generation path, existing task/card ownership evidence,
registered Git worktrees, and a no-update Nix evaluation. Do not infer deployment
from timestamps or build success, and do not collect unrelated dirty worktrees.

Once ownership is verified, bootstrap with:

```bash
mise exec -- python3 "$coordinator" adopt "$repo_root" "$verified_source" "$task_branch"
```

Adoption checks out a temporary pinned snapshot and accepts it only when its
**evaluated output path exactly equals the installed generation**. It performs no
activation and cannot replace existing active or pending records. A verified clean
primary `main` may be adopted with owner `main` (recorded with `layers: []`).
Ignored files in the checkout do not enter its source snapshot. Ask John only when
evidence cannot establish ownership or a genuine conflict/new authorization decision
remains.

For an unrecorded rollback or corrupted existing record, retain receipts and
investigate the precise mismatch before proposing recovery; there is no
force/adopt-over-existing or reset-to-main switch. Do not edit a receipt merely to
make a candidate pass. A successful deployment does not authorize commits,
integration, pushes, worktree removal, service/agent restarts, or card closure.

## Targeted verification

After deployment, inspect coordinator status on each affected host and confirm the
installed generation matches its active receipt. Verify only the changed installed
behavior; do not run a blanket repository suite. The production coordinator continues
to enforce provenance, active-source conflict, and kernel-lock checks during every
activation.
