# Claude Code slash commands and subagent role definitions, per profile.
#
# Mirrors pi-prompts.nix: personal prompts → claude-personal, work prompts → claude-gmatter.
# Subagent role definitions are shared — canonical copy lives in claude-personal/agents,
# and claude-gmatter/agents is a symlink to it (mirrors pi-work/themes → pi/themes in
# pi-settings.nix). Split the symlink later if a profile needs to diverge.
#
# Roles select family aliases, never provider/version-specific model IDs.
# In work, subscription-proxy.nix owns the ANTHROPIC_DEFAULT_*_MODEL targets;
# these must be advertised by the live work gateway. Verify its catalog directly
# when changing routing. Personal uses its own alias defaults.
{
  config,
  lib,
  pkgs,
  ...
}: let
  # Retired plugin directories (savvy-progress, skins); strip them from settings.
  retiredPluginPaths = map (name: "${config.home.homeDirectory}/.local/share/claude-plugins/${name}") [
    "savvy-progress"
    "skins"
  ];
  # Personal-only plugin directories appended to CLAUDE_CODE_PLUGIN_DIRS.
  # vault-search registers /search only inside the notes vault.
  personalPluginPaths = ["${config.home.homeDirectory}/notes/.claude/mods/vault-search"];
  # Standalone agent-kit presentation: no plugin, auth, or profile-state lookup.
  # Both profiles use this renderer so plugin upgrades cannot split their UI.
  claudeStatusLine = pkgs.writeShellApplication {
    name = "claude-statusline";
    runtimeInputs = [pkgs.git pkgs.nodejs_24];
    text = ''exec node ${./claude-statusline/statusline.mjs}'';
  };
  footerSettings = {
    statusLine = {
      type = "command";
      command = "${claudeStatusLine}/bin/claude-statusline";
      padding = 0;
    };
  };
  # Classic renderer: the conversation lands in the terminal's own scrollback.
  personalSettings = footerSettings // {tui = "default";};
  workSettings = footerSettings // {outputStyle = "ELI5";};
  # Pre-allowed tools, merged into each profile's permissions.allow.
  # Atuin's MCP tools are read-only.
  allowedTools = ["mcp__switchyard" "mcp__atuin"];
  switchyardMcp = {
    type = "http";
    inherit (import ./switchyard-mcp.nix) url;
    headers = (import ./switchyard-mcp.nix).claudeHeaders;
  };
  # Each profile reaches only its own Atuin store (atuin.nix).
  atuinMcp = store: {type = "stdio";} // config.atuin.mcpServers.${store};
  personalMcpServers =
    {
      switchyard = switchyardMcp;
      atuin = atuinMcp "personal";
    }
    // lib.optionalAttrs config.executor.enable {
      executor = {
        type = "http";
        url = config.executor.mcpUrl;
      };
    };
  workMcpServers =
    {
      switchyard = switchyardMcp;
      atuin = atuinMcp "work";
    }
    // lib.optionalAttrs config.executor.enable {
      executor = {
        type = "http";
        url = config.executor.work.mcpUrl;
      };
    };
in {
  home.file = {
    # Personal prompts → ~/.config/claude-personal/commands/
    ".config/claude-personal/commands/pkg-install.md".source = ./claude-prompts/pkg-install.md;
    ".config/claude-personal/commands/wrap.md".text =
      builtins.readFile ./claude-prompts/wrap.md
      + "\n"
      + builtins.readFile ./agent-projects/personal-wrap.md;

    # Work-local prompts not shipped by the agent-kit plugin.
    ".config/claude-gmatter/commands/implement.md".source = ./claude-prompts/implement.md;
    ".config/claude-gmatter/commands/issue-plan.md".source = ./claude-prompts/issue-plan.md;
    ".config/claude-gmatter/commands/issue-review.md".source = ./claude-prompts/issue-review.md;
    ".config/claude-gmatter/commands/wrap.md".text =
      builtins.readFile ./claude-prompts/work-wrap.md
      + "\n"
      + builtins.readFile ./agent-projects/work-wrap.md;
    ".config/claude-gmatter/output-styles/ELI5.md".source = ./claude-output-styles/ELI5.md;

    # Shared subagent role definitions — canonical copy under claude-personal.
    ".config/claude-personal/agents/scout.md".source = ./claude-agents/scout.md;
    ".config/claude-personal/agents/researcher.md".source = ./claude-agents/researcher.md;
    ".config/claude-personal/agents/planner.md".source = ./claude-agents/planner.md;
    ".config/claude-personal/agents/worker.md".source = ./claude-agents/worker.md;
    ".config/claude-personal/agents/reviewer.md".source = ./claude-agents/reviewer.md;
  };

  # The plugin owns agent-kit skills and commands. Remove only the links made
  # by the former checkout bridge; leave local and Home Manager entries alone.
  home.activation.claudeAgentKitLinkMigration = lib.hm.dag.entryAfter ["claudeGmatterAgentKit"] ''
    for dir in "$HOME/.config/claude-gmatter/skills" "$HOME/.config/claude-gmatter/commands"; do
      [ -d "$dir" ] || continue
      for entry in "$dir"/*; do
        [ -L "$entry" ] || continue
        case "$(readlink "$entry")" in
          "$HOME/dev/src/amfaro/pi-workflows/skills/"*|\
          "$HOME/dev/src/amfaro/pi-workflows/prompts/"*|\
          "$HOME/dev/src/amfaro/agent-kit/skills/"*|\
          "$HOME/dev/src/amfaro/agent-kit/prompts/"*)
            $DRY_RUN_CMD rm -f "$entry"
            ;;
        esac
      done
    done
  '';

  # Claude keeps its own plugin state under the work profile. Install once on
  # every host, leaving marketplace/plugin updates to Claude rather than every
  # rebuild. The repo is private: without GitHub access (fresh host), warn and
  # continue instead of failing activation; the next rebuild retries.
  home.activation.claudeGmatterAgentKit = lib.hm.dag.entryAfter ["linkGeneration" "claudeCodeSymlink"] ''
    export CLAUDE_CONFIG_DIR="$HOME/.config/claude-gmatter"
    claude="$HOME/.local/bin/claude"
    jq=${pkgs.jq}/bin/jq
    agentKitWarn() {
      echo "Work agent-kit: $1 failed; configure GitHub access (gh auth login; gh auth setup-git) and rebuild." >&2
    }
    if [ ! -x "$claude" ]; then
      echo "Work agent-kit: $claude not found; skipping plugin install." >&2
    elif ! "$claude" plugin marketplace list --json | "$jq" -e 'any(.[]; .name == "amfaro")' >/dev/null \
      && ! $DRY_RUN_CMD "$claude" plugin marketplace add amfaro/agent-kit; then
      agentKitWarn "marketplace add"
    elif ! "$claude" plugin list --json | "$jq" -e 'any(.[]; .id == "agent-kit@amfaro")' >/dev/null \
      && ! $DRY_RUN_CMD "$claude" plugin install agent-kit@amfaro --scope user; then
      agentKitWarn "plugin install"
    fi
  '';

  # Remove stale directory-symlinks before home.file writes individual files.
  # Matches the pattern in pi-prompts.nix:9-17.
  home.activation.claudePromptDirMigration = lib.hm.dag.entryBefore ["writeBoundary"] ''
    for p in \
      "$HOME/.config/claude-personal/commands" \
      "$HOME/.config/claude-gmatter/commands" \
      "$HOME/.config/claude-personal/agents" \
      "$HOME/.config/claude-gmatter/agents"; do
      if [ -L "$p" ]; then
        rm -f "$p"
      fi
    done
  '';

  # Work profile shares the personal agents/ directory via symlink.
  # Mirrors pi-settings.nix:131-132 (pi-work/themes → pi/themes).
  home.activation.claudeGmatterAgentsLink = lib.hm.dag.entryAfter ["linkGeneration"] ''
    ln -sfn "$HOME/.config/claude-personal/agents" "$HOME/.config/claude-gmatter/agents"
  '';

  # Own only the managed MCP registrations, not Claude's writable runtime/config
  # file. Run after plugin bootstrap, which can also update the work .claude.json.
  home.activation.claudeGmatterMcp = lib.hm.dag.entryAfter ["writeBoundary" "claudeGmatterAgentKit"] ''
    if [ -z "''${DRY_RUN_CMD:-}" ]; then
      for profile in claude-personal claude-gmatter; do
      (
        config="$HOME/.config/$profile/.claude.json"
        servers=${lib.escapeShellArg (builtins.toJSON personalMcpServers)}
        retired='[]'
        if [ "$profile" = claude-gmatter ]; then
          servers=${lib.escapeShellArg (builtins.toJSON workMcpServers)}
          # Slack and Better Stack now come through Executor.
          retired='["slack","betterstack"]'
        fi
        if [ -L "$config" ]; then
          echo "Refusing to replace symlinked Claude MCP config: $config" >&2
          exit 1
        fi
        mkdir -p "$(dirname "$config")"
        input="$config"
        if [ ! -e "$config" ]; then
          input=${pkgs.writeText "claude-empty-config.json" "{}"}
        fi
        tmp="$(${pkgs.coreutils}/bin/mktemp "$config.mcp-XXXXXX")"
        trap 'rm -f "$tmp"' EXIT
        if ! ${pkgs.jq}/bin/jq -e --argjson servers "$servers" --argjson retired "$retired" \
          'if type != "object" then error("Claude config must be an object")
           elif has("mcpServers") and (.mcpServers | type) != "object"
           then error("Claude mcpServers must be an object")
           else .mcpServers = (((.mcpServers // {}) | delpaths($retired | map([.]))) + $servers) end' \
          "$input" > "$tmp"; then
          exit 1
        fi
        chmod 0600 "$tmp"
        mv "$tmp" "$config"
      ) || exit 1
      done
    fi
  '';

  # Replace statusLine completely; add allowedTools; preserve unrelated settings
  # and plugin paths.
  home.activation.claudeGmatterSettings = lib.hm.dag.entryAfter ["writeBoundary" "claudeProfileDefaults"] ''
    if [ -z "''${DRY_RUN_CMD:-}" ]; then
      for profile in claude-personal claude-gmatter; do
        settings="$HOME/.config/$profile/settings.json"
        managed=${lib.escapeShellArg (builtins.toJSON personalSettings)}
        plugins=${lib.escapeShellArg (builtins.toJSON personalPluginPaths)}
        if [ "$profile" = claude-gmatter ]; then
          managed=${lib.escapeShellArg (builtins.toJSON workSettings)}
          plugins='[]'
        fi
        mkdir -p "$(dirname "$settings")"
        if [ ! -e "$settings" ]; then
          printf '%s\n' '{}' > "$settings"
        fi
        tmp="$(${pkgs.coreutils}/bin/mktemp "$settings.XXXXXX")"
        if ${pkgs.jq}/bin/jq --argjson managed "$managed" \
          --argjson retired ${lib.escapeShellArg (builtins.toJSON retiredPluginPaths)} \
          --argjson allowed ${lib.escapeShellArg (builtins.toJSON allowedTools)} \
          --argjson plugins "$plugins" \
          '. + $managed |
           .env.CLAUDE_CODE_EXPERIMENTAL_CODE_MODE = "1" |
           .env.ENABLE_TOOL_SEARCH = "true" |
           .permissions.allow = ((.permissions.allow // []) + $allowed | unique) |
           (.env.CLAUDE_CODE_PLUGIN_DIRS // "" | split(":") |
            map(select(length > 0)) - $retired |
            . + ($plugins - .)) as $dirs |
           if $dirs == [] then del(.env.CLAUDE_CODE_PLUGIN_DIRS)
           else .env.CLAUDE_CODE_PLUGIN_DIRS = ($dirs | join(":")) end' \
          "$settings" > "$tmp"; then
          chmod 0600 "$tmp"
          mv "$tmp" "$settings"
        else
          rm -f "$tmp"
          exit 1
        fi
      done
    fi
  '';
}
