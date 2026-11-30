#!/usr/bin/env python3
"""Host-local deployment lock and single-source Git-tree provenance. Never commit or integrate tasks."""

from contextlib import contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
import tempfile
import time


CANCELLED = None


def check_cancelled():
    if CANCELLED is not None:
        raise RuntimeError(f"Deployment interrupted by signal {CANCELLED}; no further activation will start")


def run(*args, cwd=None, env=None):
    return subprocess.check_output(args, cwd=cwd, env=env, text=True).strip()


def git(repo, *args, **kwargs):
    return run("git", "-C", str(repo), *args, **kwargs)


def source_tree(repo):
    if git(repo, "ls-files", "--unmerged"):
        raise RuntimeError(f"Unresolved Git conflicts: {repo}")
    with tempfile.TemporaryDirectory(prefix="deployment-index-") as directory:
        env = dict(os.environ, GIT_INDEX_FILE=str(Path(directory) / "index"))
        git(repo, "read-tree", "HEAD", env=env)
        git(repo, "add", "-A", "--", ".", env=env)
        return git(repo, "write-tree", env=env)


def state_dir():
    # Deliberately independent of Pi/Claude profiles: hosts share deployment state,
    # never credentials, profile settings, or sessions.
    return Path.home() / ".local/state/system-config/deployment"


def atomic_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as output:
        temporary = Path(output.name)
        json.dump(data, output, indent=2)
        output.flush()
        os.fsync(output.fileno())
    os.replace(temporary, path)


@contextmanager
def lock(directory, owner, timeout=600):
    directory.mkdir(parents=True, exist_ok=True)
    with (directory / "lock").open("a+") as handle:
        deadline = time.monotonic() + timeout
        announced = False
        while True:
            try:
                fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                handle.seek(0)
                busy = handle.read().strip()
                if not announced:
                    print(f"[deployment] Waiting for active deployment: {busy}", flush=True)
                    announced = True
                if time.monotonic() >= deadline:
                    raise RuntimeError(f"Deployment busy: {busy}; retry after its owner finishes (do not bypass the lock)")
                time.sleep(0.2)
        handle.seek(0)
        handle.truncate()
        json.dump({"pid": os.getpid(), "owner": owner, "started": time.time()}, handle)
        handle.flush()

        def interrupted(signum, _frame):
            global CANCELLED
            CANCELLED = signum
            print("[deployment] Interrupted; retaining activation lock while current child exits", file=sys.stderr, flush=True)

        handlers = {sig: signal.signal(sig, interrupted) for sig in (signal.SIGINT, signal.SIGTERM)}
        try:
            yield handle
        finally:
            for sig, handler in handlers.items():
                signal.signal(sig, handler)
            fcntl.flock(handle, fcntl.LOCK_UN)


def current_generation():
    path = Path("/run/current-system") if sys.platform == "darwin" else Path.home() / ".local/state/nix/profiles/home-manager"
    if not path.exists():
        raise RuntimeError(f"Active generation is missing: {path}")
    return str(path.resolve())


def local_hostname():
    if sys.platform == "darwin":
        return run("scutil", "--get", "LocalHostName")
    return socket.gethostname().split(".")[0]


def evaluated_generation(repo):
    host = local_hostname()
    if sys.platform == "darwin":
        attribute = f'darwinConfigurations."{host}".system.outPath'
    else:
        # Omarchy hosts select homeConfigurations."johna@<short hostname>".
        attribute = f'homeConfigurations."johna@{host}".activationPackage.outPath'
    return run("nix", "--extra-experimental-features", "nix-command flakes", "eval", "--raw", "--impure",
               "--no-update-lock-file", "--no-write-lock-file", f"path:{repo}#{attribute}")


def primary(repo):
    return Path(git(repo, "worktree", "list", "--porcelain").splitlines()[0].removeprefix("worktree ")).resolve()


def layer(repo, owner=None):
    branch = git(repo, "symbolic-ref", "--short", "HEAD")
    main = git(repo, "rev-parse", "refs/heads/main")
    bases = git(repo, "merge-base", "--all", main, "HEAD").splitlines()
    if len(bases) != 1:
        raise RuntimeError("Task must have a unique merge base with local main")
    return {"owner": owner or branch, "origin": str(repo.resolve()), "origin_host": local_hostname(),
            "head": git(repo, "rev-parse", "HEAD"), "base": bases[0], "tree": source_tree(repo)}


def is_absorbed(repo, previous_main, main, main_tree, item):
    """Whether an active layer's changes are already integrated into local main."""
    tree = item["tree"]
    if tree == main_tree:
        return True
    if previous_main != main:
        trees = git(repo, "log", "--format=%T", f"{previous_main}..{main}").splitlines()
        if tree in trees:
            return True
    head = item.get("head")
    if head and subprocess.run(
        ["git", "-C", str(repo), "merge-base", "--is-ancestor", head, main],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    ).returncode == 0:
        head_tree = git(repo, "rev-parse", f"{head}^{{tree}}")
        if tree == head_tree:
            return True
    return False


def format_layer_entry(entry, local_host=None):
    owner = "main (uncommitted)" if entry["owner"] == "main" else entry["owner"]
    origin = entry.get("origin") or "<unknown>"
    origin_host = entry.get("origin_host")
    host = local_hostname() if local_host is None else local_host
    detail = f"{owner} (tree {entry['tree'][:12]}, origin {origin}"
    if origin_host and origin_host != host:
        detail += f" on {origin_host}"
    detail += ")"
    return detail


def host_report(repo, directory, label=None):
    record = json.loads((directory / "active.json").read_text())
    layers = [
        {
            "owner": item["owner"],
            "origin": item.get("origin", ""),
            "origin_host": item.get("origin_host", ""),
            "tree": item["tree"],
        }
        for item in record.get("layers", [])
    ]
    return {
        "host": label or local_hostname(),
        "hostname": local_hostname(),
        "main": record["main"],
        "tree": record["tree"],
        "layers": layers,
    }


def summarize_hosts(repo, reports, failed=(), stream=None):
    out = sys.stdout if stream is None else stream
    host_name = local_hostname()

    def signature(report):
        layers = tuple((item["owner"], item["tree"]) for item in report.get("layers", []))
        return (report.get("tree"), layers)

    signatures = {signature(r) for r in reports}
    drifted = len(reports) > 1 and len(signatures) > 1
    has_layers = any(r.get("layers") for r in reports)

    if not has_layers and not drifted:
        hosts = ", ".join(r["host"] for r in reports)
        suffix = f"; failed/unreported: {', '.join(failed)}" if failed else ""
        qualifier = "all on main" if len(reports) > 1 else "on main"
        print(f"[deployment] Active source: main ({hosts} {qualifier}{suffix})", file=out, flush=True)
        return

    print("[deployment] Active source by host:", file=out, flush=True)
    for r in reports:
        layers = r.get("layers", [])
        if layers:
            rendered = "; ".join(format_layer_entry(item, local_host=host_name) for item in layers)
        else:
            tree = r.get("tree", "")
            rendered = f"main (tree {tree[:12]})" if tree else "main"
        print(f"  {r['host']}: {rendered}", file=out, flush=True)
    for host in failed:
        print(f"  {host}: unavailable (deployment failed)", file=out, flush=True)
    if drifted:
        hosts = ", ".join(r["host"] for r in reports)
        print(f"[deployment] WARNING: Host source drift detected across {hosts} — hosts are not running the same active source!", file=out, flush=True)


@contextmanager
def temporary_sources():
    # The lock owner outlives all build/activation children. Its finally block
    # removes sources on success, failure and handled interruption, not at plan exit.
    previous = os.environ.get("SYSTEM_CONFIG_TEMP_ROOT")
    with tempfile.TemporaryDirectory(prefix="system-config-deploy-") as directory:
        # macOS TMPDIR usually starts with the /var symlink; Nix path flakes
        # require canonical parent components, so use /private/var instead.
        os.environ["SYSTEM_CONFIG_TEMP_ROOT"] = str(Path(directory).resolve())
        try:
            yield
        finally:
            if previous is None:
                os.environ.pop("SYSTEM_CONFIG_TEMP_ROOT", None)
            else:
                os.environ["SYSTEM_CONFIG_TEMP_ROOT"] = previous


def snapshot_tree(repo, source):
    """Hash a plain source directory, including ignored files, without its own Git repo."""
    with tempfile.TemporaryDirectory(prefix="deployment-index-") as directory:
        env = dict(os.environ, GIT_INDEX_FILE=str(Path(directory) / "index"),
                   GIT_DIR=git(repo, "rev-parse", "--path-format=absolute", "--git-common-dir"),
                   GIT_WORK_TREE=str(source))
        git(source, "read-tree", "--empty", env=env)
        git(source, "add", "--force", "-A", "--", ".", env=env)
        return git(source, "write-tree", env=env)


def _checkout_tree(repo, tree, destination):
    """Check out a complete recorded Git tree into destination without .git."""
    destination.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="deployment-index-") as index:
        env = dict(os.environ, GIT_INDEX_FILE=str(Path(index) / "index"))
        git(repo, "read-tree", tree, env=env)
        # Unlike git archive, checkout-index retains export-ignore files and
        # does not perform export-subst: this is the complete recorded tree.
        git(repo, "checkout-index", "--all", "--prefix=" + str(destination) + "/", env=env)
    if snapshot_tree(repo, destination) != tree:
        raise RuntimeError(f"Deployment source changed; refusing to overwrite {destination}")
    return destination


def materialize(repo, main, tree):
    directory = os.environ.get("SYSTEM_CONFIG_TEMP_ROOT")
    if not directory or not Path(directory).is_dir():
        raise RuntimeError("Deployment source requires the lock owner's temporary directory")
    source = Path(directory) / ("source-" + hashlib.sha256(f"{main}:{tree}".encode()).hexdigest()[:12])
    if not source.exists():
        _checkout_tree(repo, tree, source)
    elif snapshot_tree(repo, source) != tree:
        raise RuntimeError(f"Deployment source changed; refusing to overwrite {source}")
    return source


def durable(record):
    # Temporary paths are build handles, never durable provenance dependencies.
    return {key: value for key, value in record.items() if key not in ("source", "previous_source")}


def validate(repo, record, require_source=False):
    if Path(record["repository"]).resolve() != primary(repo):
        raise RuntimeError("Deployment provenance belongs to another repository")
    if record.get("version") != 2:
        raise RuntimeError("Unsupported deployment receipt version")
    layers = record.get("layers")
    if not isinstance(layers, list) or len(layers) > 1:
        raise RuntimeError("Deployment receipt must contain at most one active source layer")
    git(repo, "rev-parse", "--verify", f"{record['main']}^{{commit}}")
    for tree in {record["tree"], *(item["tree"] for item in layers)}:
        if git(repo, "rev-parse", f"refs/system-config/trees/{tree}") != tree:
            raise RuntimeError(f"Deployment tree is not pinned: {tree}")
        git(repo, "rev-parse", "--verify", f"{tree}^{{tree}}")
    expected_tree = layers[0]["tree"] if layers else git(repo, "rev-parse", f"{record['main']}^{{tree}}")
    if expected_tree != record["tree"]:
        raise RuntimeError("Deployment provenance cannot reproduce its recorded source")
    if require_source:
        source = Path(record["source"])
        directory = os.environ.get("SYSTEM_CONFIG_TEMP_ROOT")
        if (not directory or source.parent.resolve() != Path(directory).resolve()
                or not source.is_dir() or source.is_symlink()
                or snapshot_tree(repo, source) != record["tree"]):
            raise RuntimeError(f"Temporary deployment source changed or is missing: {source}")


def active(repo, directory):
    current = current_generation()
    # Activation might succeed before its caller is interrupted. Recover only an
    # exact, source-verified pending generation, never an arbitrary rollback.
    pending = directory / "pending.json"
    if pending.exists():
        candidate = json.loads(pending.read_text())
        pending_generation = candidate.get("generation")
        if pending_generation is not None:
            if pending_generation == current:
                validate(repo, candidate)
                atomic_json(directory / "active.json", durable(candidate))
                pending.unlink()
        elif current != candidate.get("previous_generation"):
            # Deferred-generation activation (e.g., darwin-rebuild switch) was
            # interrupted after the system profile changed. Re-evaluate the
            # pinned tree to verify an exact output-path match before recovering.
            validate(repo, candidate)
            with tempfile.TemporaryDirectory(prefix="system-config-recover-") as recover_dir:
                snapshot = _checkout_tree(repo, candidate["tree"], Path(recover_dir).resolve() / "source")
                if evaluated_generation(snapshot) == current:
                    candidate["generation"] = current
                    atomic_json(directory / "active.json", durable(candidate))
                    pending.unlink()
    path = directory / "active.json"
    if not path.exists():
        raise RuntimeError(
            "Active deployment provenance is unknown. Evaluate candidate sources against the installed "
            "generation and adopt only an exact match with verified ownership; do not activate main blindly."
        )
    record = json.loads(path.read_text())
    if record["generation"] != current:
        raise RuntimeError(
            f"Unrecorded activation/rollback: active {current}, recorded {record['generation']}. "
            "Recover exact provenance before retrying."
        )
    validate(repo, record)
    return record


def pin(repo, record):
    # Retain trees and their baseline history through GC without creating commits
    # or moving task/main branches. No checkout needs to survive activation.
    for commit in {record["main"], *(item["base"] for item in record["layers"])}:
        git(repo, "update-ref", f"refs/system-config/commits/{commit}", commit)
    for tree in {record["tree"], *(item["tree"] for item in record["layers"])}:
        git(repo, "update-ref", f"refs/system-config/trees/{tree}", tree)


def prepare_plan(repo, directory, incoming=None, replace=False):
    """Validate single-source provenance and materialize the temp source without running nix eval."""
    check_cancelled()
    previous = active(repo, directory)
    incoming = incoming or layer(repo)
    main = git(repo, "rev-parse", "refs/heads/main")
    main_tree = git(repo, "rev-parse", f"{main}^{{tree}}")
    if subprocess.run(["git", "-C", str(repo), "merge-base", "--is-ancestor", previous["main"], main]).returncode:
        raise RuntimeError("Local main rewound/diverged since the active deployment")
    if incoming["base"] != main:
        raise RuntimeError(
            f"Source {incoming['owner']!r} does not contain local main ({main[:12]}); "
            "rebase onto local main before deploying"
        )
    host = local_hostname()
    current_layer = previous["layers"][0] if previous["layers"] else None
    if current_layer is not None and current_layer["owner"] != incoming["owner"]:
        if is_absorbed(repo, previous["main"], main, main_tree, current_layer):
            print(
                f"[deployment][{host}] Absorbed active source {current_layer['owner']!r} (already integrated in main)",
                file=sys.stderr, flush=True,
            )
        elif replace:
            origin = current_layer.get("origin") or "<unknown>"
            print(
                f"[deployment][{host}] Replacing active source {current_layer['owner']!r} "
                f"(origin {origin}) with {incoming['owner']!r} (--replace)",
                file=sys.stderr, flush=True,
            )
        else:
            active_owner = "main (uncommitted)" if current_layer["owner"] == "main" else current_layer["owner"]
            origin = current_layer.get("origin") or "<unknown>"
            origin_host = current_layer.get("origin_host")
            where = f"{origin} on {origin_host}" if origin_host and origin_host != host else origin
            raise RuntimeError(
                f"Host {host} has an active unmerged source {active_owner!r} (origin {where}, "
                f"tree {current_layer['tree'][:12]}). Integrate/merge it into main first, or "
                f"pass --replace to replace it with {incoming['owner']!r}. No activation started."
            )
    tree = incoming["tree"]
    layers = [] if tree == main_tree else [incoming]
    source = materialize(repo, main, tree)
    return {
        "version": 2,
        "repository": str(primary(repo)),
        "main": main,
        "tree": tree,
        "source": str(source),
        "layers": layers,
        "generation": None,
        "previous_generation": previous["generation"],
        "previous_main": previous["main"],
        "previous_tree": previous["tree"],
    }


def record_pending(repo, directory, record, generation=None):
    """Pin provenance refs and write pending.json prior to activation."""
    check_cancelled()
    pending = dict(record)
    if generation is not None:
        pending["generation"] = str(generation)
    pin(repo, pending)
    atomic_json(directory / "pending.json", pending)
    host = local_hostname()
    layers = pending.get("layers", [])
    owner_label = layers[0]["owner"] if layers else "main"
    print(f"[deployment][{host}] Source {pending['source']}; active source: {owner_label}", file=sys.stderr, flush=True)
    return pending


def clear_pending_if_unchanged(directory):
    """Remove an unactivated deferred pending receipt after a failed build."""
    pending = directory / "pending.json"
    if not pending.exists():
        return
    try:
        record = json.loads(pending.read_text())
        if record.get("generation") is None and current_generation() == record.get("previous_generation"):
            pending.unlink()
    except (OSError, ValueError, RuntimeError):
        pass


def plan(repo, directory, incoming=None, replace=False):
    record = prepare_plan(repo, directory, incoming=incoming, replace=replace)
    generation = evaluated_generation(Path(record["source"]))
    return record_pending(repo, directory, record, generation=generation)


def preactivate(repo, directory):
    check_cancelled()
    record = json.loads((directory / "pending.json").read_text())
    if current_generation() != record["previous_generation"]:
        raise RuntimeError("Active generation changed after deployment planning; no activation started")
    validate(repo, record, require_source=True)


def finish(repo, directory, generation=None):
    record = json.loads((directory / "pending.json").read_text())
    installed = current_generation()
    planned = record.get("generation")
    if planned is not None:
        if installed != planned:
            raise RuntimeError("Installed generation does not match planned deployment")
    else:
        target = str(generation) if generation is not None else installed
        if installed != target:
            raise RuntimeError("Installed generation does not match built deployment")
        installed_path = Path(installed)
        if installed_path.parent != Path("/nix/store"):
            raise RuntimeError(f"Unexpected installed generation path: {installed}")
        if sys.platform == "darwin" and "-darwin-system-" not in installed_path.name:
            raise RuntimeError(f"Unexpected darwin generation path: {installed}")
        record["generation"] = installed
    validate(repo, record, require_source=True)
    atomic_json(directory / "active.json", durable(record))
    (directory / "pending.json").unlink()


def adopt(repo, source, owner, directory):
    if (directory / "active.json").exists() or (directory / "pending.json").exists():
        raise RuntimeError("Provenance already exists; adoption cannot replace an existing record")
    incoming = layer(source, owner)
    main = git(repo, "rev-parse", "refs/heads/main")
    main_tree = git(repo, "rev-parse", f"{main}^{{tree}}")
    tree = incoming["tree"]
    snapshot = materialize(repo, main, tree)
    generation = evaluated_generation(snapshot)
    if generation != current_generation():
        raise RuntimeError(f"Candidate does not reproduce installed generation: {generation}")
    layers = [] if tree == main_tree else [incoming]
    record = {
        "version": 2,
        "repository": str(primary(repo)),
        "main": main,
        "tree": tree,
        "generation": generation,
        "layers": layers,
    }
    pin(repo, record)
    atomic_json(directory / "active.json", record)
    print(f"[deployment] Adopted exact installed generation from {source} (owner {owner})", flush=True)


def main():
    if len(sys.argv) < 3 or (sys.argv[1] == "apply" and sys.argv[2] in ("-h", "--help")):
        print("Usage: system-config-deploy TASK_PATH [--switch-only] [--local-only] [--replace] [--harness-refresh|--harness-only]")
        return 0
    mode, repo = sys.argv[1], Path(sys.argv[2]).resolve()
    directory = state_dir()
    if mode == "apply":
        allowed = {"--switch-only", "--local-only", "--replace", "--harness-refresh", "--harness-only"}
        flags = sys.argv[3:]
        if any(flag not in allowed for flag in flags):
            raise RuntimeError("Unknown deployment flag")
        flag_set = set(flags)
        # The caller already selected mise context. Re-entering mise in this
        # checkout could undo the inherited work profile when invoked from
        # ~/dev/src/amfaro. Preserve that environment while selecting only cwd.
        os.chdir(repo)
        if sys.platform == "darwin" or "--harness-only" in flag_set:
            import update_system

            return update_system.run_update_system(
                repo,
                switch_only="--switch-only" in flag_set,
                local_only="--local-only" in flag_set,
                replace="--replace" in flag_set,
                harness_refresh="--harness-refresh" in flag_set,
                harness_only="--harness-only" in flag_set,
            )
        if "--switch-only" not in flag_set or not flag_set.issubset({"--switch-only", "--replace"}):
            raise RuntimeError("Linux activation requires --switch-only (optional --replace); no macOS tasks or implicit input updates")
        import linux_deploy

        linux_deploy.local(repo, replace="--replace" in flag_set)
        return 0
    elif mode == "run":
        with lock(directory, str(repo)) as handle, temporary_sources():
            env = dict(os.environ, SYSTEM_CONFIG_COORDINATED=str(repo))
            env.pop("SYSTEM_CONFIG_SOURCE", None)
            child = subprocess.Popen(sys.argv[3:], env=env, pass_fds=(handle.fileno(),))
            previous = {}

            def forward(signum, _frame):
                global CANCELLED
                CANCELLED = signum
                child.send_signal(signum)

            for sig in (signal.SIGINT, signal.SIGTERM):
                previous[sig] = signal.signal(sig, forward)
            try:
                return child.wait()
            finally:
                for sig, handler in previous.items():
                    signal.signal(sig, handler)
    elif mode == "plan":
        extra = sys.argv[4:]
        if any(flag != "--replace" for flag in extra):
            raise RuntimeError(f"Unknown plan flag: {' '.join(extra)}")
        record = plan(repo, directory, replace="--replace" in extra)
        Path(sys.argv[3]).write_text(record["source"])
    elif mode == "guard":
        preactivate(repo, directory)
    elif mode == "finish":
        finish(repo, directory)
    elif mode == "adopt":
        with lock(directory, "adopt " + sys.argv[4]), temporary_sources():
            adopt(repo, Path(sys.argv[3]).resolve(), sys.argv[4], directory)
    elif mode == "report":
        label = sys.argv[4] if len(sys.argv) > 4 else None
        report = host_report(repo, directory, label=label)
        Path(sys.argv[3]).write_text(json.dumps(report))
    elif mode == "summary":
        report_paths, failed = [], []
        args = sys.argv[3:]
        i = 0
        while i < len(args):
            if args[i] == "--failed":
                if i + 1 >= len(args):
                    raise RuntimeError("--failed requires a host label")
                failed.append(args[i + 1])
                i += 2
            else:
                report_paths.append(Path(args[i]))
                i += 1
        reports = [json.loads(path.read_text()) for path in report_paths]
        summarize_hosts(repo, reports, failed=failed)
    elif mode == "status":
        lock_path = directory / "lock"
        busy = False
        if lock_path.exists():
            with lock_path.open("r+") as handle:
                try:
                    fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    fcntl.flock(handle, fcntl.LOCK_UN)
                except BlockingIOError:
                    busy = True
        print(f"activation lock held: {busy}")
        for name in ("lock", "active.json", "pending.json"):
            path = directory / name
            print(f"{name}: {path.read_text() if path.exists() else 'missing'}")
        print(f"installed: {current_generation()}")
        active_path = directory / "active.json"
        if active_path.exists():
            try:
                record = json.loads(active_path.read_text())
                layers = record.get("layers", [])
            except (ValueError, KeyError, OSError) as error:
                print(f"WARNING: Could not inspect active source: {error}")
            else:
                if not layers:
                    tree = record.get("tree", "")
                    suffix = f" (tree {tree[:12]})" if tree else ""
                    print(f"active source: main{suffix}")
                else:
                    entry = layers[0]
                    note = ""
                    try:
                        main = git(repo, "rev-parse", "refs/heads/main")
                        main_tree = git(repo, "rev-parse", f"{main}^{{tree}}")
                        if is_absorbed(repo, record["main"], main, main_tree, entry):
                            note = " [absorbed in main]"
                    except (subprocess.CalledProcessError, KeyError, OSError):
                        pass
                    print(f"active source: {format_layer_entry(entry)}{note}")
    else:
        raise RuntimeError(f"Unknown mode: {mode}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (RuntimeError, subprocess.CalledProcessError, OSError, ValueError, KeyError) as error:
        print(f"[deployment] {error}", file=sys.stderr, flush=True)
        sys.exit(1)
