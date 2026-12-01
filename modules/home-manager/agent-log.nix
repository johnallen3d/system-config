# Shell-harness side of the daily-note "## Agent Log" (Claude Code and agy).
# Pi writes the same list through its session-capture extension; `agent-log`
# reuses that code so every harness shares one chronological list, tagged
# #claude, #agy, or #pi (plus #work for work profiles).
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.agentLog;
  vaultPath = config.home.sessionVariables.PI_SESSION_CAPTURE_VAULT_PATH or null;
  source = lib.cleanSourceWith {
    src = ./pi/extensions/session-capture;
    filter = path: _type: let
      name = builtins.baseNameOf (toString path);
    in
      name == "index.ts" || name == "agent-log.ts";
  };
  instructionsText = ''
    - After finishing a meaningful piece of work (fix, feature, decision, or finding worth remembering), run `agent-log "<summary>"` once for it, before your final response.
    - Summary must be one short journal bullet, about 8-14 words. No details.
    - Capture outcome/decision only; omit validation, commit hash, file list, tool output, skill lists, and agent inventory.
    - Good: "Pinned Home Manager to release-26.05 to fix rebuild warning".
    - Bad: "Available executable agents: 17" or "fix the bugs".
    - If no meaningful work happened (questions, exploration, aborted turns), do not run agent-log.
  '';
  agentLog = pkgs.writeShellApplication {
    name = "agent-log";
    runtimeInputs = [pkgs.nodejs_24] ++ lib.optional (cfg.remoteHost != null) pkgs.openssh;
    text = ''
      ${lib.optionalString (vaultPath != null) ''
        export PI_SESSION_CAPTURE_VAULT_PATH="''${PI_SESSION_CAPTURE_VAULT_PATH:-${vaultPath}}"
      ''}
      ${lib.optionalString (cfg.remoteHost != null) ''
        if [ -z "''${PI_SESSION_CAPTURE_VAULT_PATH:-}" ]; then
          if [ "''${1:-}" = "--stdin" ] && [ "$#" -eq 1 ]; then
            summary="$(cat)"
          else
            summary="$*"
          fi
          if [ -z "''${summary//[[:space:]]/}" ]; then
            echo 'Usage: agent-log "<one short outcome summary>"' >&2
            exit 2
          fi
          harness="''${AGENT_LOG_HARNESS:-claude}"
          harness="''${harness//[^a-zA-Z0-9_-]/}"
          harness="''${harness:-claude}"
          if [ -n "''${AGENT_LOG_WORK:-}" ]; then
            work="$AGENT_LOG_WORK"
          elif [ "$harness" = "claude" ]; then
            case "''${CLAUDE_CONFIG_DIR:-}" in
              *claude-gmatter) work=1 ;;
              *) work=0 ;;
            esac
          elif [ "$harness" = "agy" ]; then
            work=0
          else
            case "''${PI_CODING_AGENT_DIR:-}" in
              *pi-work) work=1 ;;
              *) work=0 ;;
            esac
          fi
          case "$work" in
            1|true|TRUE) work=1 ;;
            *) work=0 ;;
          esac
          if ! printf '%s\n' "$summary" | ssh -o BatchMode=yes -o ConnectTimeout=5 ${lib.escapeShellArg cfg.remoteHost} "env AGENT_LOG_HARNESS=$harness AGENT_LOG_WORK=$work agent-log --stdin"; then
            echo "agent-log: failed to forward to ${cfg.remoteHost}; nothing logged."
          fi
          exit 0
        fi
      ''}
      exec node --no-warnings ${source}/agent-log.ts "$@"
    '';
  };
  # SessionStart output becomes context, like Pi's before_agent_start prompt.
  instructions = pkgs.writeText "agent-log-instructions" ''
    Agent journal capture:
    ${instructionsText}'';
  sessionStart = pkgs.writeShellScript "agent-log-session-start" "cat ${instructions}";
  hook = {
    matcher = "";
    hooks = [
      {
        type = "command";
        command = "${sessionStart}";
        timeout = 5;
      }
    ];
  };
in {
  options.agentLog = {
    remoteHost = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "SSH target hosting the Obsidian vault when this host has no local vault (e.g. johna@omarchy).";
    };
    instructionsText = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = instructionsText;
      description = "Shared agent-log instructions reused by Claude Code and Antigravity CLI.";
    };
  };

  config = {
    home.packages = [agentLog];

    # Own only the agent-log hook and permission in each profile's writable
    # settings (work entries are tagged #work); leave other entries alone.
    home.activation.agentLogClaudeHooks = lib.hm.dag.entryAfter ["linkGeneration" "claudeGmatterSettings" "rexClaudeHooks" "tracesPersonalClaudeHooks"] ''
      if [ -z "''${DRY_RUN_CMD:-}" ]; then
        for profile in claude-personal claude-gmatter; do (
          settings="$HOME/.config/$profile/settings.json"
          mkdir -p "$(dirname "$settings")"
          [ -e "$settings" ] || printf '%s\n' '{}' > "$settings"
          tmp="$(${pkgs.coreutils}/bin/mktemp "$settings.agent-log-XXXXXX")"
          trap 'rm -f "$tmp"' EXIT
          ${pkgs.jq}/bin/jq -e --argjson hook ${lib.escapeShellArg (builtins.toJSON hook)} '
            .hooks.SessionStart = (
              ((.hooks.SessionStart // []) | map(
                .hooks |= map(select(((.command // "") | contains("agent-log-session-start")) | not))
                | select((.hooks // []) | length > 0)))
              + [$hook]
            )
            | .permissions.allow = ((.permissions.allow // []) + ["Bash(agent-log:*)"] | unique)
          ' "$settings" > "$tmp"
          chmod 0600 "$tmp"
          mv "$tmp" "$settings"
        ) || exit 1; done
      fi
    '';
  };
}
