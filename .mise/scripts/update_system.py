#!/usr/bin/env python3
"""Unified deployment orchestrator for mise update-system and mise run nix-rebuild."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import resource
import subprocess
import sys
import tempfile

import deployment_state as coordination
import linux_deploy


GIT_IN_PROGRESS_MARKERS = (
    "MERGE_HEAD",
    "REBASE_HEAD",
    "CHERRY_PICK_HEAD",
    "REVERT_HEAD",
    "BISECT_LOG",
    "rebase-merge",
    "rebase-apply",
)


def raise_nofile_limit():
    """Raise soft RLIMIT_NOFILE so flake fetches do not hit macOS launchd's soft=256 EMFILE."""
    try:
        soft, hard = resource.getrlimit(resource.RLIMIT_NOFILE)
    except (OSError, ValueError):
        return
    target = hard if hard != resource.RLIM_INFINITY else max(soft, 65536)
    if target <= soft:
        return
    for candidate in (target, 10240):
        if candidate <= soft:
            break
        try:
            resource.setrlimit(resource.RLIMIT_NOFILE, (candidate, hard))
            break
        except (OSError, ValueError):
            continue


def _primary_main_guard(repo):
    """Return (ok, reason_or_none, changed_files_set) for clean/primary main operations."""
    git_dir = Path(coordination.git(repo, "rev-parse", "--path-format=absolute", "--git-dir")).resolve()
    common_dir = Path(coordination.git(repo, "rev-parse", "--path-format=absolute", "--git-common-dir")).resolve()
    if git_dir != common_dir:
        return False, f"{repo} is a linked worktree, not the primary checkout", set()
    branch_proc = subprocess.run(
        ["git", "-C", str(repo), "symbolic-ref", "--quiet", "--short", "HEAD"],
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
    )
    branch = branch_proc.stdout.strip() if branch_proc.returncode == 0 else ""
    if branch != "main":
        return False, "primary checkout is not on main", set()
    for marker in GIT_IN_PROGRESS_MARKERS:
        if (git_dir / marker).exists():
            return False, f"Git operation in progress ({marker})", set()
    tracked = coordination.git(repo, "diff", "--name-only", "HEAD").splitlines()
    untracked = coordination.git(repo, "ls-files", "--others", "--exclude-standard").splitlines()
    changed = {line for line in (*tracked, *untracked) if line}
    return True, None, changed


def sync_primary_main_if_clean(repo):
    """Fast-forward a clean primary checkout's main from origin/main before preflight/updates."""
    ok, _reason, changed = _primary_main_guard(repo)
    if not ok or changed:
        return
    fetch = subprocess.run(
        ["git", "-C", str(repo), "fetch", "--quiet", "origin", "main"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    if fetch.returncode != 0:
        print("[sync] warning: could not fetch origin/main; continuing with local main", file=sys.stderr, flush=True)
        return
    old_main = coordination.git(repo, "rev-parse", "refs/heads/main")
    new_main = coordination.git(repo, "rev-parse", "refs/remotes/origin/main")
    if old_main == new_main:
        return
    is_behind = subprocess.run(
        ["git", "-C", str(repo), "merge-base", "--is-ancestor", old_main, new_main],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    ).returncode == 0
    if is_behind:
        coordination.git(repo, "merge", "--ff-only", "--quiet", new_main)
        print(f"[sync] Fast-forwarded local main {old_main[:12]} -> {new_main[:12]} from origin/main", flush=True)
        return
    is_ahead = subprocess.run(
        ["git", "-C", str(repo), "merge-base", "--is-ancestor", new_main, old_main],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    ).returncode == 0
    if not is_ahead:
        raise RuntimeError(
            f"[sync] local main ({old_main[:12]}) has diverged from origin/main ({new_main[:12]}); reconcile before deploying"
        )


def commit_lock_if_only_change(repo):
    """Commit and push flake.lock when it is the sole change on the primary checkout's main."""
    ok, reason, changed = _primary_main_guard(repo)
    if not ok:
        print(f"[lock] skipped: {reason}", file=sys.stderr, flush=True)
        return True
    if not changed:
        return True
    if changed != {"flake.lock"}:
        print("[lock] skipped: other changes on main; commit flake.lock manually:", file=sys.stderr, flush=True)
        for path in sorted(changed):
            print(path, file=sys.stderr, flush=True)
        return True
    fetch = subprocess.run(
        ["git", "-C", str(repo), "fetch", "--quiet", "origin", "main"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    if fetch.returncode != 0:
        print("[lock] skipped: could not fetch origin/main; flake.lock left uncommitted", file=sys.stderr, flush=True)
        return True
    based_on_origin = subprocess.run(
        ["git", "-C", str(repo), "merge-base", "--is-ancestor", "origin/main", "main"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    ).returncode == 0
    if not based_on_origin:
        print("[lock] skipped: local main is not based on origin/main (diverged or behind); flake.lock left uncommitted",
              file=sys.stderr, flush=True)
        return True
    coordination.git(repo, "add", "--", "flake.lock")
    coordination.git(repo, "commit", "--quiet", "-m", "chore(nix): update lock")
    push = subprocess.run(["git", "-C", str(repo), "push", "--quiet", "origin", "main"])
    if push.returncode != 0:
        print("[lock] committed flake.lock locally, but push to origin/main was rejected; resolve and push manually",
              file=sys.stderr, flush=True)
        return False
    print("[lock] committed and pushed flake.lock to origin/main", flush=True)
    return True


def verify_locked_tarballs(repo, switch_only=False):
    """Concurrently verify locked tarball/file inputs; re-lock mismatches when updating inputs."""
    lock_path = repo / "flake.lock"
    lock_data = json.loads(lock_path.read_text())
    targets = []
    for name, node in sorted(lock_data.get("nodes", {}).items()):
        locked = node.get("locked", {})
        kind = locked.get("type")
        # A "latest" file URL (the proxy panel) moves on purpose; check it only
        # while updating inputs, since every host already has the locked copy.
        if kind == "tarball" or (kind == "file" and not switch_only):
            targets.append((name, locked["url"], locked["narHash"], kind))
    if not targets:
        return

    def fetch_one(item):
        name, url, want, scheme = item
        proc = subprocess.run(
            ["nix", "--extra-experimental-features", "nix-command flakes",
             "flake", "prefetch", "--json", "--option", "tarball-ttl", "0", f"{scheme}+{url}"],
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
        if proc.returncode != 0:
            return name, url, want, None, None, proc.stderr.strip()
        try:
            locked = json.loads(proc.stdout)["locked"]
            return name, url, want, locked["narHash"], locked.get("lastModified"), None
        except (ValueError, KeyError) as exc:
            return name, url, want, None, None, str(exc)

    with ThreadPoolExecutor(max_workers=len(targets)) as pool:
        results = list(pool.map(fetch_one, targets))

    relocked = []
    for name, url, want, got, modified, error in results:
        if error is not None or got is None:
            print(f"[inputs] {name}: could not fetch locked {url}; no deployments started.", file=sys.stderr, flush=True)
            raise RuntimeError(f"Failed to prefetch locked input {name}")
        if got == want:
            continue
        if switch_only:
            print(
                f"[inputs] {name}: locked {url} now fetches as {got}, but flake.lock records {want}; "
                "upstream served different content for that URL. No deployments started.",
                file=sys.stderr, flush=True,
            )
            raise RuntimeError(f"Locked input {name} narHash mismatch under --switch-only")
        locked = lock_data["nodes"][name]["locked"]
        locked["narHash"] = got
        if "lastModified" in locked and modified is not None:
            locked["lastModified"] = int(modified)
        relocked.append((name, url, want, got))

    if relocked:
        with tempfile.NamedTemporaryFile(mode="w", dir=lock_path.parent, delete=False) as output:
            temporary = Path(output.name)
            json.dump(lock_data, output, indent=2)
            output.write("\n")
            output.flush()
            os.fsync(output.fileno())
        os.replace(temporary, lock_path)
        for name, url, want, got in relocked:
            print(
                f"[inputs] warning: {name}: upstream resolved to {want}, but its locked {url} serves {got}; "
                f"re-locked {name} to {got} so every host fetches the same content.",
                file=sys.stderr, flush=True,
            )


def mac_sudo_check(source_hint="/private/tmp/system-config-deploy"):
    """Verify passwordless sudo for darwin-rebuild without triggering interactive auth."""
    # The installed sudoers rule permits this command without a password.
    # A generic `sudo -v` would incorrectly demand unrelated authentication.
    proc = subprocess.run(
        [
            "sudo", "-n", "-l", "--",
            "/run/current-system/sw/bin/darwin-rebuild", "switch", "--impure",
            "--no-update-lock-file", "--no-write-lock-file",
            "--flake", f"path:{source_hint}",
        ],
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    if proc.returncode != 0:
        return proc.returncode
    return 0


def restart_mac_service(service):
    subprocess.run(
        ["launchctl", "kickstart", "-k", f"gui/{os.getuid()}/org.nixos.{service}"],
        stdin=subprocess.DEVNULL, check=False,
    )


def _new_rebuild_log():
    fd, path = tempfile.mkstemp(prefix="nix-rebuild.", suffix=".log")
    os.close(fd)
    return Path(path)


def run_mac_update_only(repo):
    """Run `nix flake update` logged to a temp nix-rebuild log file."""
    raise_nofile_limit()
    log = _new_rebuild_log()
    linux_deploy._emit(f"nix-rebuild log: {log}\n", stream=sys.stderr)
    with log.open("w") as out:
        rc = subprocess.run(
            ["nix", "flake", "update"],
            cwd=repo, stdin=subprocess.DEVNULL, stdout=out, stderr=out,
        ).returncode
    linux_deploy._emit(f"nix-rebuild log: {log} (exit {rc})\n", stream=sys.stderr)
    return rc


def run_mac_switch(repo, draft):
    """Record deferred pending receipt, run darwin-rebuild switch once, restart borders, finish."""
    raise_nofile_limit()
    log = _new_rebuild_log()
    linux_deploy._emit(f"nix-rebuild log: {log}\n", stream=sys.stderr)
    state_dir = coordination.state_dir()
    rc = 1
    try:
        with log.open("w") as out:
            coordination.record_pending(repo, state_dir, draft, generation=None)
            coordination.preactivate(repo, state_dir)
            cmd = [
                "sudo", "-n", "/run/current-system/sw/bin/darwin-rebuild",
                "switch", "--impure", "--no-update-lock-file", "--no-write-lock-file",
                "--flake", f"path:{draft['source']}",
            ]
            # Detach stdin so macOS sudo (use_pty) does not switch the controlling
            # TTY into raw mode (clearing OPOST) while parallel deploys print logs.
            rc = subprocess.run(cmd, cwd=repo, stdin=subprocess.DEVNULL, stdout=out, stderr=out).returncode
    except Exception as exc:
        with log.open("a") as out:
            out.write(f"[deployment] {exc}\n")
        linux_deploy._emit(f"[Mac] {exc}\n", stream=sys.stderr)
        rc = 1

    if rc == 0:
        restart_mac_service("borders")
        try:
            coordination.finish(repo, state_dir)
        except Exception as exc:
            with log.open("a") as out:
                out.write(f"[deployment] finish failed: {exc}\n")
            linux_deploy._emit(f"[Mac] {exc}\n", stream=sys.stderr)
            rc = 1
    else:
        coordination.clear_pending_if_unchanged(state_dir)

    linux_deploy._emit(f"nix-rebuild log: {log} (exit {rc})\n", stream=sys.stderr)
    return rc


def run_nix_rebuild(repo, switch_only=False, update_only=False, replace=False):
    """Entrypoint for `mise run nix-rebuild`."""
    repo = repo.resolve()
    if switch_only and update_only:
        print("--switch-only cannot be combined with --update-only", file=sys.stderr, flush=True)
        return 2
    if update_only:
        return run_mac_update_only(repo)

    raise_nofile_limit()
    state_dir = coordination.state_dir()
    with coordination.lock(state_dir, str(repo)), coordination.temporary_sources():
        auth_rc = mac_sudo_check()
        if auth_rc != 0:
            print("Command-specific darwin-rebuild sudo authorization is unavailable; no deployments started.",
                  file=sys.stderr, flush=True)
            return auth_rc

        log = _new_rebuild_log()
        print(f"nix-rebuild log: {log}", file=sys.stderr, flush=True)
        rc = 1
        pending_written = False
        try:
            with log.open("w") as out:
                if not switch_only:
                    upd = subprocess.run(
                        ["nix", "flake", "update"],
                        cwd=repo, stdin=subprocess.DEVNULL, stdout=out, stderr=out,
                    )
                    if upd.returncode != 0:
                        rc = upd.returncode
                        return_now = True
                    else:
                        return_now = False
                else:
                    return_now = False
                if not return_now:
                    draft = coordination.prepare_plan(repo, state_dir, replace=replace)
                    coordination.record_pending(repo, state_dir, draft, generation=None)
                    pending_written = True
                    coordination.preactivate(repo, state_dir)
                    cmd = [
                        "sudo", "-n", "/run/current-system/sw/bin/darwin-rebuild",
                        "switch", "--impure", "--no-update-lock-file", "--no-write-lock-file",
                        "--flake", f"path:{draft['source']}",
                    ]
                    rc = subprocess.run(cmd, cwd=repo, stdin=subprocess.DEVNULL, stdout=out, stderr=out).returncode
        except Exception as exc:
            with log.open("a") as out:
                out.write(f"[deployment] {exc}\n")
            print(f"[deployment] {exc}", file=sys.stderr, flush=True)
            rc = 1

        if rc == 0:
            restart_mac_service("borders")
            try:
                coordination.finish(repo, state_dir)
            except Exception as exc:
                with log.open("a") as out:
                    out.write(f"[deployment] finish failed: {exc}\n")
                print(f"[deployment] {exc}", file=sys.stderr, flush=True)
                rc = 1
        elif pending_written:
            coordination.clear_pending_if_unchanged(state_dir)

        print(f"nix-rebuild log: {log} (exit {rc})", file=sys.stderr, flush=True)
        return rc


def refresh_harnesses(repo, local_only=False):
    cmd = ["mise", "run", "harness-refresh"]
    if local_only:
        cmd.append("--local-only")
    env = {k: v for k, v in os.environ.items() if not k.startswith("usage_")}
    return subprocess.run(cmd, cwd=repo, env=env).returncode


def _parallel_preflight(repo, hosts, ssh_pool):
    """Run Mac passwordless sudo check in parallel with Linux SSH preflight."""
    if coordination.git(repo, "ls-files", "--unmerged"):
        raise RuntimeError("Resolve local Git conflicts before deploying")
    local_main = coordination.git(repo, "rev-parse", "refs/heads/main")
    targets = tuple(hosts)
    with ThreadPoolExecutor(max_workers=len(targets) + 1) as pool:
        sudo_future = pool.submit(mac_sudo_check)
        host_futures = {host: pool.submit(linux_deploy.preflight_host, repo, local_main, host, ssh_pool) for host in targets}
        sudo_rc = sudo_future.result()
        results = [host_futures[host].result() for host in targets]

    errors = []
    remote_mains = {}
    for host, remote_main, error in results:
        if error is not None:
            errors.append(f"[{linux_deploy.label(host)}] {error}")
        else:
            remote_mains[host] = remote_main

    if sudo_rc != 0:
        print("Command-specific darwin-rebuild sudo authorization is unavailable; no deployments started.",
              file=sys.stderr, flush=True)
    if errors:
        for msg in errors:
            print(msg, file=sys.stderr, flush=True)
    if sudo_rc != 0:
        return None, sudo_rc
    if errors:
        raise RuntimeError("Preflight failed; no flake updates or deployments started.")
    labels = ", ".join(linux_deploy.label(host) for host in targets)
    print(f"[Preflight] {labels} ready (clean main, ancestor of {local_main[:12]})", flush=True)
    return remote_mains, 0


def run_update_system(repo, switch_only=False, local_only=False, replace=False, harness_refresh=False, harness_only=False):
    """Entrypoint for `mise update-system` and `system-config-deploy` on macOS."""
    repo = repo.resolve()
    if harness_only:
        return refresh_harnesses(repo, local_only=local_only)

    if sys.platform != "darwin":
        print(
            "System deployments must start on macOS (Mac -> Omarchy, Miller, Drummer); "
            "use harness-refresh for host-local Linux refreshes",
            file=sys.stderr, flush=True,
        )
        return 2

    raise_nofile_limit()
    state_dir = coordination.state_dir()
    hosts = linux_deploy.HOSTS
    labels = tuple(linux_deploy.label(h) for h in hosts)

    with coordination.lock(state_dir, str(repo)), coordination.temporary_sources():
        sync_primary_main_if_clean(repo)

        if local_only:
            auth_rc = mac_sudo_check()
            if auth_rc != 0:
                print("Command-specific darwin-rebuild sudo authorization is unavailable; no deployments started.",
                      file=sys.stderr, flush=True)
                return auth_rc
            if not switch_only:
                upd_rc = run_mac_update_only(repo)
                if upd_rc != 0:
                    return upd_rc
            verify_locked_tarballs(repo, switch_only=switch_only)
            coordination.check_cancelled()
            draft = coordination.prepare_plan(repo, state_dir, replace=replace)
            mac_rc = run_mac_switch(repo, draft)
            if mac_rc != 0:
                return mac_rc
            report = coordination.host_report(repo, state_dir, label="Mac")
            print("[Mac] SUCCESS (Linux hosts explicitly skipped)", flush=True)
            coordination.summarize_hosts(repo, [report])
            if coordination.CANCELLED is not None:
                return 128 + coordination.CANCELLED
            if not commit_lock_if_only_change(repo):
                return 1
        else:
            with linux_deploy.SSHControlPool(hosts) as ssh_pool, tempfile.TemporaryDirectory(prefix="update-system-payload-") as payload_tmp:
                payload_dir = Path(payload_tmp)
                remote_mains, sudo_rc = _parallel_preflight(repo, hosts, ssh_pool)
                if sudo_rc != 0:
                    return sudo_rc

                if not switch_only:
                    upd_rc = run_mac_update_only(repo)
                    if upd_rc != 0:
                        return upd_rc
                verify_locked_tarballs(repo, switch_only=switch_only)
                coordination.check_cancelled()

                # Capture one consistent source snapshot for Mac and all Linux hosts.
                # Neither prepare_plan nor prepare_payload runs nix eval, so Linux
                # deploys start immediately alongside Mac's darwin-rebuild switch.
                incoming = coordination.layer(repo)
                baseline_main = coordination.git(repo, "rev-parse", "refs/heads/main")
                baseline_tree = incoming["tree"]

                mac_draft = coordination.prepare_plan(repo, state_dir, incoming=incoming, replace=replace)
                prepared = linux_deploy.prepare_payload(
                    repo,
                    payload_dir,
                    incoming=incoming,
                    replace=replace,
                    remote_mains=remote_mains,
                )
                linux_deploy.check_source_unchanged(repo, baseline_main, baseline_tree)
                coordination.check_cancelled()

                print(f"[Mac + {','.join(labels)}] Starting parallel deployments", flush=True)

                def run_linux(host):
                    return linux_deploy.deploy_host(prepared, host, ssh_pool=ssh_pool)

                with ThreadPoolExecutor(max_workers=len(hosts) + 1) as pool:
                    mac_future = pool.submit(run_mac_switch, repo, mac_draft)
                    linux_futures = {host: pool.submit(run_linux, host) for host in hosts}

                    status = 0
                    summary_reports = []
                    failed_hosts = []

                    try:
                        mac_rc = mac_future.result()
                    except Exception as exc:
                        linux_deploy._emit(f"[Mac] FAILED ({exc})\n", stream=sys.stderr)
                        failed_hosts.append("Mac")
                        status = 1
                    else:
                        if mac_rc == 0:
                            linux_deploy._emit("[Mac] SUCCESS\n")
                            try:
                                summary_reports.append(coordination.host_report(repo, state_dir, label="Mac"))
                            except Exception as exc:
                                linux_deploy._emit(f"[Mac] WARNING: could not read Mac report: {exc}\n", stream=sys.stderr)
                        else:
                            linux_deploy._emit(f"[Mac] FAILED (exit {mac_rc})\n", stream=sys.stderr)
                            failed_hosts.append("Mac")
                            status = 1

                    # Always collect every Linux host outcome, even when Mac fails first.
                    for host, host_label in zip(hosts, labels):
                        try:
                            report = linux_futures[host].result()
                        except subprocess.CalledProcessError as exc:
                            linux_deploy._emit(f"[{host_label}] FAILED (exit {exc.returncode})\n", stream=sys.stderr)
                            failed_hosts.append(host_label)
                            status = 1
                        except Exception as exc:
                            linux_deploy._emit(f"[{host_label}] FAILED ({exc})\n", stream=sys.stderr)
                            failed_hosts.append(host_label)
                            status = 1
                        else:
                            linux_deploy._emit(f"[{host_label}] SUCCESS\n")
                            if report is not None:
                                summary_reports.append(report)

                if summary_reports:
                    coordination.summarize_hosts(repo, summary_reports, failed=failed_hosts)

                try:
                    linux_deploy.check_source_unchanged(repo, baseline_main, baseline_tree)
                except RuntimeError as exc:
                    print(f"[Linux] {exc}", file=sys.stderr, flush=True)
                    status = 1

                if coordination.CANCELLED is not None:
                    return 128 + coordination.CANCELLED
                if status != 0:
                    print("Shared deployment is incomplete/partial; see per-host status and log paths above.",
                          file=sys.stderr, flush=True)
                    return status

                if not commit_lock_if_only_change(repo):
                    return 1
                print(f"Mac, {','.join(labels)} configurations applied and deployment source unchanged.", flush=True)

    if harness_refresh:
        return refresh_harnesses(repo, local_only=local_only)
    return 0


def parse_args(argv):
    parser = argparse.ArgumentParser(prog="update_system.py")
    sub = parser.add_subparsers(dest="command", required=True)

    us = sub.add_parser("update-system")
    us.add_argument("--repo", required=True)
    us.add_argument("--switch-only", action="store_true")
    us.add_argument("--local-only", action="store_true")
    us.add_argument("--replace", action="store_true")
    us.add_argument("--harness-refresh", action="store_true")
    us.add_argument("--harness-only", action="store_true")

    nr = sub.add_parser("nix-rebuild")
    nr.add_argument("--repo", required=True)
    nr.add_argument("--switch-only", action="store_true")
    nr.add_argument("--update-only", action="store_true")
    nr.add_argument("--replace", action="store_true")

    return parser.parse_args(argv)


def main(argv=None):
    args = parse_args(sys.argv[1:] if argv is None else argv)
    if args.command == "update-system":
        return run_update_system(
            Path(args.repo),
            switch_only=args.switch_only,
            local_only=args.local_only,
            replace=args.replace,
            harness_refresh=args.harness_refresh,
            harness_only=args.harness_only,
        )
    if args.command == "nix-rebuild":
        return run_nix_rebuild(
            Path(args.repo),
            switch_only=args.switch_only,
            update_only=args.update_only,
            replace=args.replace,
        )
    raise RuntimeError(f"Unknown command: {args.command}")


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (RuntimeError, subprocess.CalledProcessError, OSError, ValueError, KeyError) as error:
        print(f"[deployment] {error}", file=sys.stderr, flush=True)
        sys.exit(1)
