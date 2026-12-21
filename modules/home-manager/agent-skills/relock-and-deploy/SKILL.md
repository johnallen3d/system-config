---
name: relock-and-deploy
description: Use in a system-config task that relocks one flake input (e.g. marvin, switchyard) to a pushed commit and deploys it, typically spawned by another repository's /wrap or ship request.
---

# Relock one flake input and deploy it

Run this in your own `system-config` task worktree (`$task_path`; primary
checkout `$repo_root`). The parent's active `/wrap` or ship request authorizes
the relock, commit, integration into local `main`, push, deployment to the
named hosts, closing this task's relock card, and archiving when asked
(`system-config` `AGENTS.md`, Deployment). It does not authorize other input
updates, `--replace`, or closing the parent's card.

## Inputs (from the parent's prompt)

- **Input and commit:** flake input name (`$input`) and the expected commit,
  already pushed to the input's upstream.
- **Parent:** task (PROJECT/NAME) and its card. The parent's `/wrap` closes
  that card; never close it here.
- **Hosts:** the hosts to deploy. If none are named, use the hosts whose
  configuration consumes `$input` (`rg -n "$input" flake.nix hosts modules`):
  every host when it reaches shared modules, only the importing host when only
  a host-specific module uses it (`marvin` → `omarchy-marvin.nix` → Omarchy).
- **Health checks:** what to verify after deployment (services, URLs).

If something is missing or contradictory, ask the parent, not John.

## Steps

1. **Card.** Create a relock card on the `system-config` board
   (`.fizzy.yaml`; copy it from `$repo_root` if the worktree lacks it), e.g.
   "Relock `$input` to `<short-sha>` and deploy `<hosts>`", mentioning the
   parent task and card. Self-assign it and `switchyard link` it.

2. **Relock that input only.**

   ```bash
   nix flake lock --update-input "$input"
   jq -r --arg i "$input" '.nodes[$i].locked.rev' flake.lock
   git diff --stat   # flake.lock only
   ```

   The locked rev must equal the expected commit, or descend from it if the
   upstream branch has moved on (check in the input's checkout, e.g.
   `git merge-base --is-ancestor <expected> <locked>`). Otherwise stop and
   ask the parent. If `main` already locks the expected commit or a
   descendant, there is nothing to commit; skip to deploying if the hosts
   still need it.

3. **Commit.** Read `authoring-commits` and `implementation-attribution`
   first. Message: `chore(nix): relock <input> to <short-sha>`, with a body
   naming the old and new revs, the parent task/card, and the relock card.

4. **Integrate and push.** Follow the `/wrap` lifecycle's integration rules:
   clean primary on local `main` and no Git operation in progress. If `main`
   has moved (concurrent relocks often do this), rebase onto it. On a
   `flake.lock` conflict, take `main`'s side (`git checkout --ours flake.lock`
   during the rebase), rerun step 2's relock and check, `git add flake.lock`,
   and continue, or run `git rebase --skip` if `main` already has the change.
   Then `git -C "$repo_root" merge --ff-only --no-overwrite-ignore "$branch"`
   and `git -C "$repo_root" push` (a plain push of `main`; no force, no other
   refs). Linux hosts fetch from there.

5. **Deploy.** First check each target host's coordinator state:
   `mise exec -- python3 ~/.local/share/system-config-deploy/.mise/scripts/deployment_state.py status "$task_path"`
   (over SSH for Linux hosts). Only the kernel lock means busy: wait and retry,
   never bypass it. A lock on a host you are not deploying doesn't matter.
   - **Every host** (from the Mac):
     `mise exec -- system-config-deploy "$task_path" --switch-only`.
   - **Mac only:** add `--local-only`.
   - **A subset of Linux hosts** (e.g. Omarchy): `system-config-deploy` on a
     Linux host deploys that host only. For each host, fast-forward its clean
     primary `main` and deploy it:

     ```bash
     ssh johna@omarchy 'bash -s' <<'EOF'
     set -e
     cd ~/dev/src/system-config
     test "$(git branch --show-current)" = main
     test -z "$(git status --porcelain)"
     git fetch -q origin
     git merge --ff-only -q origin/main
     mise -C ~/dev/src/amfaro exec -- system-config-deploy "$PWD" --switch-only
     EOF
     ```

     Stop on a dirty or diverged checkout, or when the coordinator reports a
     different active unmerged source. Investigate its owner and report it;
     don't pass `--replace` without the parent's go-ahead.

   On failure, read the printed `nix-rebuild log:` with
   `rg -i 'error|fail|warning'`, fix what you can, and retry.

6. **Verify.** On each host, confirm the deploy exited 0 and the new generation
   is active, then run the parent's health checks. Example for `marvin`:

   ```bash
   ssh johna@omarchy 'systemctl --user is-active marvin.service marvin-chat.service'
   curl -s -o /dev/null -w '%{http_code}\n' https://marvin.jallen7usa.com/   # 200
   ```

   A failed or unreachable host means the deployment is **partial**: keep the
   relock card open and name the host.

7. **Report and close.** Comment on the relock card (input old → new rev,
   `system-config` commit, push, per-host result, checks), and close it only
   when every target host succeeded. Report the same to the parent in your
   final reply. List each host's status separately, including hosts you
   deliberately skipped and why.

8. **Archive (when asked).** Call `switchyard stop_task` for this task with the
   report as `handoff`. If it refuses only because the parent's linked card is
   still open, retry with `allow_open_cards: true`; that card is the parent's
   to close. Never use it to bypass this task's own open relock card or
   uncommitted changes. Don't archive after a partial deployment; report and
   leave the task open.
