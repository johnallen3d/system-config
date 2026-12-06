{
  lib,
  pkgs,
  snap,
}: let
  unwrapped = lib.getExe snap.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
  # Inject Workers AI credentials from the profile's Doppler scope, never mixing personal and work.
  pkgs.writeShellScriptBin "snap" ''
    snap=${unwrapped}

    # Help and version need no credentials; stop scanning at a literal `--`.
    case "''${1-}" in "" | help | -V | --version) exec "$snap" "$@" ;; esac
    for arg in "$@"; do
      case "$arg" in
        --) break ;;
        -h | --help) exec "$snap" "$@" ;;
      esac
    done

    if [ -n "''${CLOUDFLARE_ACCOUNT_ID-}" ] && [ -n "''${CLOUDFLARE_API_TOKEN-}" ]; then
      exec "$snap" "$@"
    fi

    work="$HOME/dev/src/amfaro"
    # macOS exports the personal CLAUDE_CONFIG_DIR globally, so only work markers are decisive;
    # elsewhere `/` is personal (work Doppler on work-only hosts).
    profile=personal
    if [ "''${AGENT_LOG_HARNESS-}" != agy ]; then
      case "''${CLAUDE_CONFIG_DIR%/}" in */claude-gmatter) profile=work ;; esac
      case "''${PI_CODING_AGENT_DIR%/}" in */pi-work) profile=work ;; esac
      case "$PWD/" in "$work"/*) profile=work ;; esac
    fi
    if [ "$profile" = work ]; then scope="$work"; else scope=/; fi

    umask 077
    state="''${XDG_STATE_HOME:-$HOME/.local/state}/snap"
    ${pkgs.coreutils}/bin/install -d -m 0700 "$state" || exit 2

    # Doppler must always supply the matching account/token pair.
    unset CLOUDFLARE_ACCOUNT_ID CLOUDFLARE_API_TOKEN
    exec ${lib.getExe pkgs.doppler} run --no-read-env --no-check-version \
      --scope "$scope" --project shared --config dev_personal \
      --only-secrets CLOUDFLARE_ACCOUNT_ID,CLOUDFLARE_WORKERS_AI_API_TOKEN \
      --fallback="$state/doppler-$profile-fallback.json" -- \
      ${pkgs.runtimeShell} -eu -c 'export CLOUDFLARE_API_TOKEN="$CLOUDFLARE_WORKERS_AI_API_TOKEN"; unset CLOUDFLARE_WORKERS_AI_API_TOKEN; exec "$@"' _ "$snap" "$@"
  ''
