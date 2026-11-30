#!/usr/bin/env python3
"""Transport and apply Git-based deployments on Omarchy (Arch) hosts; never transport host profiles."""

import base64
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tarfile
import tempfile
import threading
import time

import deployment_state as coordination

# Every Omarchy host has homeConfigurations."johna@<host>" and runs this worker.
HOSTS = ("omarchy", "miller", "drummer")
LABEL = "Linux"
REPORT_PREFIX = "__SYSTEM_CONFIG_DEPLOY_REPORT__:"
_IO_LOCK = threading.Lock()


def _emit(text, stream=None):
    target = sys.stdout if stream is None else stream
    with _IO_LOCK:
        target.write(text)
        target.flush()


def ssh_binary():
    # Apple SSH supports macOS Keychain directives that portable OpenSSH rejects.
    # Select it explicitly: a caller (including a Nix wrapper) may prepend Nix SSH.
    return "/usr/bin/ssh" if sys.platform == "darwin" else "ssh"


class SSHControlPool:
    """Reuse authenticated SSH connections across preflight and deploy via ControlMaster."""

    def __init__(self, hosts=HOSTS, persist_seconds=300):
        self.hosts = tuple(hosts)
        self.persist_seconds = persist_seconds
        self.socket_dir = None

    def __enter__(self):
        # macOS sockaddr_un sun_path limit is ~104 bytes; keep socket paths short under /tmp.
        self.socket_dir = Path(tempfile.mkdtemp(prefix="sc-", dir="/tmp"))
        os.chmod(self.socket_dir, 0o700)
        return self

    def control_path(self, host):
        if self.socket_dir is None:
            return None
        return str(self.socket_dir / host)

    def ssh_command(self, host, remote_cmd="bash -s"):
        cmd = [
            ssh_binary(),
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=10",
            "-o", "ServerAliveInterval=15",
            "-o", "ServerAliveCountMax=3",
        ]
        if self.socket_dir is not None:
            cmd.extend([
                "-o", "ControlMaster=auto",
                "-o", f"ControlPath={self.socket_dir}/{host}",
                "-o", f"ControlPersist={self.persist_seconds}",
            ])
        cmd.append(f"johna@{host}")
        if remote_cmd:
            cmd.append(remote_cmd)
        return cmd

    def close(self):
        if self.socket_dir is None:
            return
        socket_dir = self.socket_dir
        self.socket_dir = None

        def close_host(host):
            sock = socket_dir / host
            if not sock.exists():
                return
            try:
                subprocess.run(
                    [ssh_binary(), "-o", "BatchMode=yes", "-o", f"ControlPath={sock}", "-O", "exit", f"johna@{host}"],
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=5,
                )
            except (OSError, subprocess.SubprocessError):
                pass

        if self.hosts:
            with ThreadPoolExecutor(max_workers=len(self.hosts)) as pool:
                list(pool.map(close_host, self.hosts))
        shutil.rmtree(socket_dir, ignore_errors=True)

    def __exit__(self, exc_type, exc, tb):
        self.close()
        return False


def ssh(host, ssh_pool=None):
    if ssh_pool is not None:
        return ssh_pool.ssh_command(host)
    return [
        ssh_binary(),
        "-o", "BatchMode=yes",
        "-o", "ConnectTimeout=10",
        "-o", "ServerAliveInterval=15",
        "-o", "ServerAliveCountMax=3",
        f"johna@{host}",
        "bash -s",
    ]


def label(host):
    return host.capitalize()


def set_label(host):
    global LABEL
    LABEL = label(host)


def local_host():
    host = socket.gethostname().split(".")[0]
    if host not in HOSTS:
        raise RuntimeError(f"Unknown Omarchy host {host!r}; expected one of {', '.join(HOSTS)}")
    return host


@dataclass
class PreparedPayload:
    directory: Path
    main: str
    tree: str
    has_bundle: bool
    bundle_note: str
    archive_bytes: int
    payload_b64: str


def preflight_host(repo, local_main, host, ssh_pool=None):
    """Check one Linux host over SSH; returns (host, remote_main_or_none, error_or_none)."""
    if host not in HOSTS:
        return host, None, f"Unknown Omarchy host {host!r}"
    script = f"""set -euo pipefail
[ "$(uname -s)" = Linux ] && [ "$HOME" = /home/johna ] && [ "$(hostname -s)" = {host} ]
repo=/home/johna/dev/src/system-config
repo_real="$(cd "$repo" && pwd -P)"
first_wt="$(git -C "$repo" worktree list --porcelain | head -n 1)"
[ "$first_wt" = "worktree $repo_real" ] || {{ echo "ERR:deployment repository is not its primary checkout"; exit 0; }}
branch="$(git -C "$repo" symbolic-ref --quiet --short HEAD || true)"
[ "$branch" = main ] || {{ echo "ERR:primary checkout is on '${{branch:-detached}}', not main"; exit 0; }}
dirty="$(git -C "$repo" status --porcelain --untracked-files=all)"
if [ -n "$dirty" ]; then
  summary="$(printf '%s' "$dirty" | head -n 3 | tr '\\n' '; ' | sed 's/; $//')"
  echo "ERR:primary checkout has uncommitted changes ($summary)"
  exit 0
fi
head_sha="$(git -C "$repo" rev-parse refs/heads/main)"
head_subj="$(git -C "$repo" log -1 --format=%s refs/heads/main)"
printf 'OK\\t%s\\t%s\\n' "$head_sha" "$head_subj"
"""
    result = subprocess.run(ssh(host, ssh_pool=ssh_pool), input=script, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip().splitlines()
        msg = detail[-1] if detail else f"SSH failed (exit {result.returncode})"
        return host, None, msg
    line = result.stdout.strip().splitlines()[-1] if result.stdout.strip() else ""
    if line.startswith("ERR:"):
        return host, None, line.removeprefix("ERR:")
    parts = line.split("\t", 2)
    if len(parts) < 2 or parts[0] != "OK":
        return host, None, f"unexpected preflight response: {line!r}"
    remote_main = parts[1]
    remote_subj = parts[2] if len(parts) > 2 else ""
    if len(remote_main) != 40 or any(c not in "0123456789abcdef" for c in remote_main):
        return host, None, f"invalid remote main commit: {remote_main!r}"
    is_ancestor = subprocess.run(
        ["git", "-C", str(repo), "merge-base", "--is-ancestor", remote_main, local_main],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    ).returncode == 0
    if not is_ancestor:
        desc = f"{remote_main[:12]}: {remote_subj}" if remote_subj else remote_main[:12]
        return host, None, f"main is ahead or diverged ({desc}); push it from {host} and fast-forward Mac main before deploying"
    return host, remote_main, None


def preflight(repo, hosts=HOSTS, ssh_pool=None):
    """Run Linux preflight in parallel; returns {host: remote_main}."""
    repo = repo.resolve()
    if coordination.git(repo, "ls-files", "--unmerged"):
        raise RuntimeError("Resolve local Git conflicts before deploying")
    local_main = coordination.git(repo, "rev-parse", "refs/heads/main")
    targets = tuple(hosts) if hosts else HOSTS
    errors = []
    remote_mains = {}
    with ThreadPoolExecutor(max_workers=len(targets)) as pool:
        results = list(pool.map(lambda h: preflight_host(repo, local_main, h, ssh_pool=ssh_pool), targets))
    for host, remote_main, error in results:
        if error is not None:
            errors.append(f"[{label(host)}] {error}")
        else:
            remote_mains[host] = remote_main
    if errors:
        for msg in errors:
            _emit(f"{msg}\n", stream=sys.stderr)
        raise RuntimeError("Preflight failed; no flake updates or deployments started.")
    labels = ", ".join(label(host) for host in targets)
    _emit(f"[Preflight] {labels} ready (clean main, ancestor of {local_main[:12]})\n")
    return remote_mains


def _create_bundle(repo, bundle_path, main, remote_mains=None):
    """Create no bundle, an incremental bundle, or a full bundle depending on known remote mains."""
    if remote_mains:
        unique_remotes = set(remote_mains.values())
        if unique_remotes == {main}:
            return False, "no bundle needed"
        # Find one commit guaranteed to exist on every target host: the octopus
        # merge-base of all unique remote mains (for linear history, the oldest).
        common_base = None
        if len(unique_remotes) == 1:
            common_base = next(iter(unique_remotes))
        else:
            probe = subprocess.run(
                ["git", "-C", str(repo), "merge-base", "--octopus", *sorted(unique_remotes)],
                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
            )
            if probe.returncode == 0 and probe.stdout.strip():
                common_base = probe.stdout.strip().splitlines()[0]
        if common_base and common_base != main:
            incremental = subprocess.run(
                ["git", "-C", str(repo), "bundle", "create", "--quiet", str(bundle_path), f"{common_base}..refs/heads/main"],
                stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True,
            )
            if incremental.returncode == 0:
                return True, f"incremental bundle from {common_base[:12]}"
            bundle_path.unlink(missing_ok=True)
    subprocess.run(
        ["git", "-C", str(repo), "bundle", "create", "--quiet", str(bundle_path), "refs/heads/main"],
        check=True,
    )
    return True, "full bundle"


def prepare_payload(repo, directory, incoming=None, replace=False, remote_mains=None):
    """Build ONE shared tar.gz + base64 payload for all Linux hosts."""
    repo = repo.resolve()
    if coordination.git(repo, "ls-files", "--unmerged"):
        raise RuntimeError("Resolve local Git conflicts before deploying")
    main = coordination.git(repo, "rev-parse", "refs/heads/main")
    layer_entry = incoming if incoming is not None else coordination.layer(repo)
    tree = layer_entry["tree"]

    bundle_path = directory / "main.bundle"
    bundle_path.unlink(missing_ok=True)
    has_bundle, bundle_note = _create_bundle(repo, bundle_path, main, remote_mains=remote_mains)

    manifest = {
        "main": main,
        "tree": tree,
        "layer": layer_entry,
        "replace": bool(replace),
        "has_bundle": has_bundle,
        "slug": "update-system-" + hashlib.sha256(f"{main}:{tree}".encode()).hexdigest()[:12],
    }
    (directory / "manifest.json").write_text(json.dumps(manifest))

    with (directory / "source.patch").open("wb") as output:
        subprocess.run(
            ["git", "-C", str(repo), "diff", "--no-ext-diff", "--no-textconv", "--no-color", "--no-relative",
             "--src-prefix=a/", "--dst-prefix=b/", "--binary", "--full-index", main, tree, "--"],
            stdout=output, check=True,
        )
    shutil.copyfile(__file__, directory / "worker.py")
    shutil.copyfile(Path(__file__).with_name("deployment_state.py"), directory / "deployment_state.py")

    files = ["source.patch", "manifest.json", "worker.py", "deployment_state.py"]
    if has_bundle:
        files.insert(0, "main.bundle")
    archive = directory / "payload.tar.gz"
    with tarfile.open(archive, "w:gz") as output:
        for name in files:
            output.add(directory / name, arcname=name)

    archive_data = archive.read_bytes()
    payload_b64 = base64.b64encode(archive_data).decode("ascii")
    size_kib = len(archive_data) / 1024
    _emit(f"[{LABEL}] Prepared source {tree[:12]} on main {main[:12]} ({bundle_note}; payload {size_kib:.1f} KiB)\n")
    return PreparedPayload(
        directory=directory,
        main=main,
        tree=tree,
        has_bundle=has_bundle,
        bundle_note=bundle_note,
        archive_bytes=len(archive_data),
        payload_b64=payload_b64,
    )


def deploy_host(prepared, host, ssh_pool=None):
    """Stream the shared prepared payload to one Linux host and return its parsed report dict (or None)."""
    if host not in HOSTS:
        raise RuntimeError(f"Unknown Omarchy host {host!r}")
    # Fish is the login shell. Run Bash explicitly, with no local profile/env
    # variables or credentials serialized into the remote command.
    script = (
        "set -euo pipefail\n"
        f'[ "$(uname -s)" = Linux ] && [ "$HOME" = /home/johna ] && [ "$(hostname -s)" = {host} ]\n'
        "directory=$(mktemp -d)\n"
        'trap \'rm -rf "$directory"\' EXIT\n'
        "base64 --decode <<'UPDATE_SYSTEM_PAYLOAD' | tar -xzf - -C \"$directory\"\n"
        + prepared.payload_b64
        + "\nUPDATE_SYSTEM_PAYLOAD\n"
        'python3 "$directory/worker.py" remote "$directory"\n'
    )
    report = None
    proc = subprocess.Popen(
        ssh(host, ssh_pool=ssh_pool),
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
    )

    def feed():
        try:
            proc.stdin.write(script)
        except OSError:
            pass
        finally:
            try:
                proc.stdin.close()
            except OSError:
                pass

    def drain_stderr():
        assert proc.stderr is not None
        for line in proc.stderr:
            _emit(line, stream=sys.stderr)

    writer = threading.Thread(target=feed, daemon=True)
    stderr_reader = threading.Thread(target=drain_stderr, daemon=True)
    writer.start()
    stderr_reader.start()
    assert proc.stdout is not None
    for line in proc.stdout:
        if line.startswith(REPORT_PREFIX):
            report = json.loads(line.removeprefix(REPORT_PREFIX).strip())
        else:
            _emit(line)
    writer.join()
    stderr_reader.join()
    returncode = proc.wait()
    if returncode != 0:
        raise subprocess.CalledProcessError(returncode, proc.args)
    return report


def check_source_unchanged(repo, expected_main, expected_tree):
    if coordination.git(repo, "rev-parse", "refs/heads/main") != expected_main:
        raise RuntimeError("Main advanced during deployment; retry coordination against the new integrated baseline")
    if coordination.source_tree(repo) != expected_tree:
        raise RuntimeError("Local source changed during deployment; hosts may differ")


def verify_files(generation):
    root = (generation / "home-files").resolve()
    checked = 0
    for parent, dirs, files in os.walk(root, followlinks=False):
        links = [name for name in dirs if (Path(parent) / name).is_symlink()]
        dirs[:] = [name for name in dirs if name not in links]
        for name in files + links:
            expected = Path(parent) / name
            relative = expected.relative_to(root)
            actual = Path.home() / relative
            if not actual.exists():
                raise RuntimeError(f"Installed managed file is missing/broken: {relative}")
            if actual.resolve() != expected.resolve():
                if not (actual.is_file() and expected.is_file() and actual.read_bytes() == expected.read_bytes()):
                    raise RuntimeError(f"Installed managed file differs: {relative}")
            checked += 1
    print(f"[{LABEL}] Verified {checked} installed managed entries", flush=True)


def check_nix_system(task):
    # Root-owned daemon settings sit outside Home Manager; report drift without
    # failing an otherwise verified activation (fix: sudo bash SCRIPT apply).
    script = task / ".mise/scripts/omarchy-nix-system"
    if not script.exists():
        return
    result = subprocess.run(["bash", str(script), "check"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if result.returncode:
        for line in result.stdout.splitlines():
            print(f"[{LABEL}] WARNING: Nix system drift: {line}", flush=True)
        print(f"[{LABEL}] WARNING: run: sudo bash {script} apply", flush=True)
    else:
        print(f"[{LABEL}] Verified Nix system settings", flush=True)


def receive(directory, repo):
    manifest = json.loads((directory / "manifest.json").read_text())
    main, tree, slug = (manifest[key] for key in ("main", "tree", "slug"))
    expected_slug = "update-system-" + hashlib.sha256(f"{main}:{tree}".encode()).hexdigest()[:12]
    if slug != expected_slug or any(len(value) != 40 or any(c not in "0123456789abcdef" for c in value)
                                    for value in (main, tree)):
        raise RuntimeError("Invalid source manifest")
    worktrees = coordination.git(repo, "worktree", "list", "--porcelain")
    if worktrees.splitlines()[0] != f"worktree {repo.resolve()}":
        raise RuntimeError(f"{LABEL} deployment repository must be its primary checkout")
    if coordination.git(repo, "symbolic-ref", "--short", "HEAD") != "main":
        raise RuntimeError(f"{LABEL} primary checkout is not on main; refusing to switch it")
    if coordination.git(repo, "status", "--porcelain", "--untracked-files=all"):
        raise RuntimeError(f"{LABEL} primary checkout has changes; preserve/reconcile them first")

    bundle_path = directory / "main.bundle"
    old_main = coordination.git(repo, "rev-parse", "refs/heads/main")
    if bundle_path.exists():
        verify = subprocess.run(
            ["git", "-C", str(repo), "bundle", "verify", "--quiet", str(bundle_path)],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
        if verify.returncode != 0:
            detail = (verify.stderr or verify.stdout).strip()
            raise RuntimeError(f"Bundle verification failed: {detail or f'exit {verify.returncode}'}")
        bundled = coordination.git(repo, "bundle", "list-heads", str(bundle_path), "refs/heads/main")
        if bundled != f"{main} refs/heads/main":
            raise RuntimeError("Bundle does not match the declared main")
        coordination.git(repo, "bundle", "unbundle", str(bundle_path))
    else:
        if manifest.get("has_bundle", True):
            raise RuntimeError("Expected main.bundle in deployment payload, but it is missing")
        if old_main != main:
            has_commit = subprocess.run(
                ["git", "-C", str(repo), "rev-parse", "--verify", f"{main}^{{commit}}"],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            ).returncode == 0
            if not has_commit:
                raise RuntimeError(f"Bundle omitted, but {LABEL} is at {old_main[:12]} and lacks {main[:12]}")

    if subprocess.run(["git", "-C", str(repo), "merge-base", "--is-ancestor", old_main, main]).returncode:
        raise RuntimeError(f"{LABEL} main is ahead or diverged; reconcile history before deployment")
    if old_main != main:
        # Only integrated local main is synchronized, never a task branch.
        coordination.git(repo, "merge", "--ff-only", "--no-overwrite-ignore", main)
        print(f"[{LABEL}] Fast-forwarded main {old_main[:12]} -> {main[:12]}", flush=True)

    # Reconstruct the incoming tree in this repository's object database. A
    # private index applies the patch without a transport checkout or branch.
    with tempfile.TemporaryDirectory(prefix="update-system-index-") as index:
        env = dict(os.environ, GIT_INDEX_FILE=str(Path(index) / "index"))
        coordination.git(repo, "read-tree", main, env=env)
        if (directory / "source.patch").stat().st_size:
            coordination.git(repo, "apply", "--cached", "--binary",
                             str(directory / "source.patch"), env=env)
        if coordination.git(repo, "write-tree", env=env) != tree:
            raise RuntimeError("Transported source does not match its declared tree")
    coordination.git(repo, "update-ref", f"refs/system-config/trees/{tree}", tree)
    print(f"[{LABEL}] Received source tree {tree[:12]} (no transport worktree)", flush=True)
    return repo, tree


def remote(directory):
    set_label(local_host())
    owner = str(json.loads((directory / "manifest.json").read_text())["layer"]["owner"])
    with coordination.lock(coordination.state_dir(), f"{LABEL}: {owner}"), coordination.temporary_sources():
        remote_locked(directory)


def remote_locked(directory):
    if sys.platform != "linux" or str(Path.home()) != "/home/johna":
        raise RuntimeError("Unexpected remote host/user")
    repo, tree = receive(directory, Path.home() / "dev/src/system-config")
    manifest = json.loads((directory / "manifest.json").read_text())
    incoming = manifest["layer"]
    if incoming["tree"] != tree:
        raise RuntimeError("Task ownership layer does not match transported source")
    draft = coordination.prepare_plan(
        repo,
        coordination.state_dir(),
        incoming=incoming,
        replace=bool(manifest.get("replace", False)),
    )
    activate_linux(repo, draft, emit_report=True)


def local(repo, replace=False):
    set_label(local_host())
    if sys.platform != "linux" or str(Path.home()) != "/home/johna":
        raise RuntimeError("Unexpected Linux deployment host/user")
    with coordination.lock(coordination.state_dir(), str(repo)), coordination.temporary_sources():
        draft = coordination.prepare_plan(repo, coordination.state_dir(), replace=replace)
        activate_linux(repo, draft, emit_report=False)


def activate_linux(repo, draft, emit_report=False):
    """Build once, record pending with the built store path, preactivate, activate, verify, finish."""
    task, tree = Path(draft["source"]), draft["tree"]
    host = local_host()
    logs = Path.home() / ".local/state/system-config/logs"
    logs.mkdir(parents=True, exist_ok=True)
    log = logs / f"update-system-{time.time_ns()}.log"
    print(f"[{LABEL}] Home Manager log: {log}", flush=True)
    context = ["mise", "-C", str(Path.home() / "dev/src/amfaro"), "exec", "--"]
    env = dict(os.environ, NIX_CONFIG=os.environ.get("NIX_CONFIG", "") +
               "\nextra-experimental-features = nix-command flakes")
    with log.open("w") as output:
        result = subprocess.run(
            context + [
                "nix", "--extra-experimental-features", "nix-command flakes",
                "build", "--no-update-lock-file", "--no-write-lock-file", "--no-link", "--print-out-paths",
                f'path:{task}#homeConfigurations."johna@{host}".activationPackage',
            ],
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=output, text=True, env=env,
        )
        if result.returncode:
            raise RuntimeError(f"{LABEL} build failed (exit {result.returncode}); inspect {log}")
        generation = Path(result.stdout.strip())
        if generation.parent != Path("/nix/store") or not generation.name.endswith("-home-manager-generation"):
            raise RuntimeError(f"Unexpected build output; inspect {log}")
        if coordination.snapshot_tree(repo, task) != tree:
            raise RuntimeError("Deployment source changed before activation")
        coordination.record_pending(repo, coordination.state_dir(), draft, generation=str(generation))
        coordination.preactivate(repo, coordination.state_dir())
        subprocess.run(
            context + [str(generation / "activate")],
            stdin=subprocess.DEVNULL, stdout=output, stderr=output, env=env, check=True,
        )
    active = (Path.home() / ".local/state/nix/profiles/home-manager").resolve()
    if active != generation:
        raise RuntimeError(f"Activation did not select the built generation; inspect {log}")
    if coordination.snapshot_tree(repo, task) != tree:
        raise RuntimeError(f"Source changed during deployment: {task}")
    verify_files(generation)
    check_nix_system(task)
    coordination.finish(repo, coordination.state_dir())
    print(f"[{LABEL}] Active generation: {generation}", flush=True)
    report = coordination.host_report(repo, coordination.state_dir(), label=LABEL)
    if emit_report:
        print(f"{REPORT_PREFIX}{json.dumps(report)}", flush=True)
    else:
        coordination.summarize_hosts(repo, [report])


def main():
    if len(sys.argv) < 2:
        raise RuntimeError("Usage: linux_deploy.py <preflight|remote|local> ...")
    mode = sys.argv[1]
    if mode == "preflight":
        hosts = sys.argv[3:] if len(sys.argv) > 3 else HOSTS
        with SSHControlPool(hosts) as pool:
            preflight(Path(sys.argv[2]), hosts, ssh_pool=pool)
    elif mode == "remote":
        remote(Path(sys.argv[2]))
    elif mode == "local":
        extra = sys.argv[3:]
        if any(flag != "--replace" for flag in extra):
            raise RuntimeError(f"Unknown local flag: {' '.join(extra)}")
        local(Path(sys.argv[2]).resolve(), replace="--replace" in extra)
    else:
        raise RuntimeError(f"Unknown mode: {mode}")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, subprocess.CalledProcessError, OSError, ValueError, KeyError) as error:
        print(f"[{LABEL}] {error}", file=sys.stderr, flush=True)
        sys.exit(1)
