# Omarchy-only: Rocky on the web (desk-robot web/, card desk-robot#2233), a private talk page for John and Emily.
# The app checks Google sign-in itself, so unlike Credits and Marvin it is on the public Cloudflare tunnel:
#   internet:   Cloudflare -> cloudflared on pi-01 -> lanAddress:port -> loopback -> container
#   home Wi-Fi: Caddy on pi-01 -> the same
# Only pi-01 may connect (socat's range below, and native UFW):
#   sudo ufw allow in on enp3s0 proto tcp from 192.168.5.11 to 192.168.4.26 port 4610 comment 'rocky-web from pi-01 only'
{
  config,
  desk-robot,
  lib,
  pkgs,
  ...
}: let
  state = "${config.xdg.stateHome}/rocky-web";
  port = "4610"; # compose.yaml publishes it on 127.0.0.1
  # Omarchy's reserved physical LAN address, never the Tailscale interface.
  lanAddress = "192.168.4.26";
  # Arch's Docker and its compose plugin; the images build from the locked source.
  # A user manager started before docker group membership needs newgrp, as in executor.nix;
  # it keeps the environment, so Doppler's values stay out of the arguments.
  compose = pkgs.writeShellScript "rocky-web-compose" ''
    set -euo pipefail
    cmd=(/usr/bin/docker compose -f ${desk-robot}/web/compose.yaml "$@")
    if id -nG | grep -qw docker; then exec "''${cmd[@]}"; fi
    SHELL=/bin/sh exec /usr/bin/newgrp docker -c "exec ''${cmd[*]@Q}"
  '';
in {
  home.activation.rockyWebState = lib.hm.dag.entryAfter ["writeBoundary"] ''
    $DRY_RUN_CMD ${pkgs.coreutils}/bin/install -d -m 0700 ${lib.escapeShellArg state}
  '';

  systemd.user.services = {
    rocky-web = {
      Unit = {
        Description = "Rocky on the web (containers, loopback only)";
        StartLimitIntervalSec = 0;
      };
      Service = {
        # The keys come from Doppler and reach only the app's container.
        ExecStart = "${lib.getExe pkgs.doppler} run --no-read-env --no-check-version --project desk-robot --config dev --preserve-env=BASE_URL --fallback=${state}/doppler-fallback.json -- ${compose} up --build --remove-orphans";
        ExecStop = "${compose} down";
        Environment = [
          "BASE_URL=https://rocky.jallen7usa.com"
        ];
        WorkingDirectory = state;
        Restart = "always";
        RestartSec = 10;
        TimeoutStopSec = 60;
        # No NoNewPrivileges: newgrp is setuid.
        UMask = "0077";
      };
      Install.WantedBy = ["default.target"];
    };

    rocky-web-lan = {
      Unit.Description = "Rocky on the web: LAN forwarder (pi-01 only)";
      Service = {
        ExecStart = "${pkgs.socat}/bin/socat TCP4-LISTEN:${port},bind=${lanAddress},reuseaddr,fork,max-children=50,range=192.168.5.11/32 TCP4:127.0.0.1:${port}";
        Restart = "always";
        RestartSec = 10;
        UMask = "0077";
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = "read-only";
        RestrictAddressFamilies = ["AF_INET" "AF_UNIX"];
      };
      Install.WantedBy = ["default.target"];
    };
  };
}
