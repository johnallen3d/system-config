# Drummer: 2013 Mac Pro running Omarchy. Mirrors Miller: Omarchy without its
# singletons (subscription proxy server, credits, Syncthing LAN forwarder).
{...}: {
  imports = [
    ./omarchy-common.nix
    ../modules/home-manager/omarchy-vnc.nix
    ../modules/home-manager/omarchy-voxl.nix
    ../modules/home-manager/tuicr.nix
  ];

  services.rex.tailscale.hostname = "rex-drummer";

  # Tailscale-only VNC listener (this node's stable tailnet IP).
  omarchyVnc.address = "100.78.246.113";

  # Headless browser desktop with the shared agent browser, beside WayVNC.
  omarchyVoxl.host = "drummer.taila14c2.ts.net";

  # Forward daily-note Agent Log entries to Omarchy (the vault owner).
  agentLog.remoteHost = "johna@omarchy";
}
