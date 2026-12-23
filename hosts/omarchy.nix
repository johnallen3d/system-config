# Omarchy: the primary Arch host. It alone runs the singleton services.
{
  config,
  pkgs,
  ...
}: {
  imports = [
    ./omarchy-common.nix
    ../modules/home-manager/antigravity.nix
    ../modules/home-manager/tuicr.nix
    ../modules/home-manager/omarchy-credits.nix
    ../modules/home-manager/omarchy-marvin.nix
    ../modules/home-manager/omarchy-morning-brief.nix
    ../modules/home-manager/omarchy-reconcile-sync-conflicts.nix
    ../modules/home-manager/omarchy-rocky-web.nix
    ../modules/home-manager/omarchy-syncthing-lan.nix
    ../modules/home-manager/omarchy-voxl.nix
  ];

  services.rex.tailscale.hostname = "rex-omarchy";

  # Headless browser desktop for agents and John, in place of WayVNC.
  omarchyVoxl.host = "omarchy.taila14c2.ts.net";

  # Central gateway for every other host's clients.
  subscriptionProxy.server.enable = true;

  # Always-on Switchyard control plane and MCP server for all hosts.
  programs.switchyard.server.enable = true;

  # Personal-only agy (no profiles), routed through the personal proxy.
  antigravity.enable = true;
  nixpkgs.config.allowUnfreePackages = ["antigravity-cli"];

  # The Syncthing-paired Obsidian vault is local to Omarchy.
  home.sessionVariables.PI_SESSION_CAPTURE_VAULT_PATH = "${config.home.homeDirectory}/notes";
  # The notes repo's mise tasks read and write that vault through vlt, and
  # reach Gmail and Calendar through gog.
  home.packages = [
    (import ../modules/home-manager/packages/vlt.nix {inherit pkgs;})
    pkgs.gogcli
  ];

  agentProjects.hostInstructions = ''
    ## Mac files (this host)

    - Paths under `/Users/john.allen/...` live on John's Mac (`m4-mbp`, configured
      in `~/.ssh/config`). Fetch them directly over SSH (e.g.
      `ssh m4-mbp 'cat "<path>"' > /tmp/<file>`, or `rsync`) instead of refusing
      access.
  '';
}
