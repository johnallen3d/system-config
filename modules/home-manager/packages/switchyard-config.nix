# Switchyard, the Rex float tools (flake input `switchyard`,
# ~/dev/src/playground/switchyard). Its Home Manager module installs the
# binaries, writes ~/.config/switchyard/config.toml from these settings and,
# on the Mac, links the Rex Lua to ~/.config/rex/switchyard. Imported on every
# host: the floats and spawned work run on whichever host the focused
# session lives on. Settings edits only rewrite the config file.
{
  config,
  host ? "local",
  lib,
  pkgs,
  switchyard,
  ...
}: let
  palette = (import ../managed-theme.nix {inherit lib;}).activePalette;
  catalog = builtins.fromTOML (builtins.readFile ../agent-projects/projects.toml);
  homeDir = config.home.homeDirectory;
  # subscription-proxy/manager.py pairs these profile roots with the personal
  # (8317) and work (8318) gateways. Pi selection is host-local: Mac/Omarchy
  # use those gateways; Miller/Drummer still use native Codex. Do not pool an
  # unverified native login with a gateway account (or another host's login).
  gatewayPi = pkgs.stdenv.hostPlatform.isDarwin || host == "omarchy";
  piAccount = profile:
    if gatewayPi
    then profile
    else "${profile} Pi on ${host} (login unverified)";
  githubTracker = url: let
    m = builtins.match "https://github.com/([^/]+/[^/]+)\\.git" url;
  in
    if m == null
    then throw "switchyard-config: no tracker for ${url}"
    else "github:${builtins.head m}";
  projects = profile:
    map (p: let
      clone_url = p.clone_url or "";
    in {
      inherit profile clone_url;
      inherit (p) path;
      hosts = p.hosts or [];
      worktree = p.worktree or true;
      # Personal projects set their Fizzy board; work projects derive GitHub
      # from clone_url. Projects with neither (e.g. in-place vaults) leave it empty.
      tracker =
        if p ? tracker
        then p.tracker
        else if clone_url != ""
        then githubTracker clone_url
        else "";
    })
    (catalog.${profile} or []);
in {
  imports = [switchyard.homeManagerModules.default];

  programs.switchyard = {
    enable = true;
    package = switchyard.packages.${pkgs.stdenv.hostPlatform.system}.default;
    # Single control plane on Omarchy (hosts/omarchy.nix enables it there).
    server.enable = lib.mkDefault false;
    settings = {
      control_plane = {
        host = "omarchy";
        url = "http://omarchy.taila14c2.ts.net:7391";
      };
      # Tailscale stable device IDs expected to call the server. "log" records
      # any other caller and refuses nobody. Only Omarchy's server reads this,
      # at startup, so restart switchyard-server there after a change.
      access = {
        mode = "log";
        devices = {
          johns-macbook-pro = "nTjWz52N2H11CNTRL";
          omarchy = "nfmte87JHY11CNTRL";
          miller = "nufrTpWMdt11CNTRL";
          drummer = "nCCZtjV2wm11CNTRL";
        };
      };
      # Rex host labels offered across pickers and background tracking; the
      # running host's own label is deduplicated at runtime.
      hosts = ["m4-mbp" "miller" "drummer" "omarchy"];
      # Hosts "auto" chooses from per group (least busy wins when there are
      # several); a project's `hosts` in projects.toml overrides its group.
      pools = {
        personal = ["omarchy"];
        work = ["miller" "drummer"];
      };
      # "HARNESS[:MODEL]" or a round-robin list per profile group; unset groups use claude.
      harnesses.personal = ["claude"];
      # Remove once a personal ChatGPT/Codex plan is logged in.
      harnesses_off.personal = ["pi"];
      # Paths the Inbox skips. Older switchyard binaries ignore this key.
      inbox.exclude = ["~/notes"];
      # Rosé Pine names for the managed theme's colours.
      palette = lib.mapAttrs (_: key: palette.${key}) {
        base = "bg";
        surface = "bgDark";
        overlay = "bgHighlight";
        hl_med = "bgVisual";
        hl_high = "gutter";
        text = "text";
        subtle = "muted";
        muted = "comment";
        love = "red";
        gold = "yellow";
        rose = "orange";
        pine = "green";
        foam = "cyan";
        iris = "purple";
      };
      projects = projects "personal" ++ projects "work";
      usage = {
        # Separate Mac collectors in ../default.nix supply work and personal
        # quota snapshots; credentials and caches stay separate.
        # Linux intentionally has no quota-file fallback. The Mac's aggregate
        # view supplies these snapshots; Linux-local views have no quota cache.
        quotas = lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
          {
            path = "${config.xdg.cacheHome}/llm-usage/usage.json";
            account = "work";
            profile = "work";
          }
          {
            path = "${config.xdg.cacheHome}/llm-usage/personal.json";
            account = "personal";
            profile = "personal";
          }
        ];
        sessions =
          [
            {
              harness = "claude";
              path = "${homeDir}/.config/claude-personal/projects";
              account = "personal";
              profile = "personal";
            }
            {
              harness = "claude";
              path = "${homeDir}/.config/claude-gmatter/projects";
              account = "work";
              profile = "work";
            }
            {
              harness = "pi";
              path = "${homeDir}/.config/pi/sessions";
              account = piAccount "personal";
              profile = "personal";
            }
            {
              harness = "pi";
              path = "${homeDir}/.config/pi-work/sessions";
              account = piAccount "work";
              profile = "work";
            }
          ]
          ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
            {
              # Standalone Codex has local logs but no declarative login/profile
              # binding. Keep its counters visible without claiming gateway use.
              harness = "codex";
              path = "${homeDir}/.codex/sessions";
              account = "local Codex (login unverified)";
              profile = "unverified";
            }
          ]
          # agy has no profile dir; it is personal-only (Mac, Omarchy).
          ++ lib.optionals ((config.antigravity or {}).enable or false) [
            {
              harness = "agy";
              path = "${homeDir}/.gemini/antigravity-cli/brain";
              account = "personal";
              profile = "personal";
            }
          ];
        # No trustworthy exact-model rates are pinned here. Recorded costs
        # remain available; missing API-equivalent estimates must stay unknown.
        rates = [];
      };
    };
  };
}
