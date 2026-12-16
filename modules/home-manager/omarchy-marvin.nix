# Omarchy-only Marvin food-logging PWA. The vault on this host is the data
# owner; Omarchy centralizes writes so phones never create Syncthing
# conflicts. pi-01 Caddy serves it at
# https://marvin.jallen7usa.com (forkful.jallen7usa.com permanently redirects)
# through a LAN-only forwarder (private DNS, never the tunnel: there is no app
# authentication). Native UFW must allow pi-01 to lanAddress:lanPort:
#   sudo ufw allow in on enp3s0 proto tcp from 192.168.5.11 to 192.168.4.26 port 4410 comment 'marvin from pi-01 only'
{
  config,
  marvin,
  lib,
  pkgs,
  ...
}: let
  packages = marvin.packages.${pkgs.stdenv.hostPlatform.system};
  package = packages.default;
  port = 4411;
  chatPort = 4412;
  chatState = "${config.xdg.stateHome}/marvin-chat";
  lanPort = 4410;
  # Omarchy's reserved physical LAN address, never the Tailscale interface.
  lanAddress = "192.168.4.26";
  # Home Assistant static LAN address (used for Ember Mug 2 telemetry).
  haUrl = "http://192.168.5.10:8123";
  # Frigate NVR authenticated LAN API and HA Mosquitto broker (camera alerts & proxy).
  frigateUrl = "http://192.168.5.20:8971";
  mqttHost = "192.168.5.10";
  mqttPort = 1883;
  ssh = "/usr/bin/ssh";
  systemdCreds = "/usr/bin/systemd-creds";
  # Remote hosts running omarchy-voxl.nix (loopback Voxl 6901 + CDP 9222),
  # tunneled over Tailscale SSH to dedicated Omarchy loopback ports so Marvin
  # embeds them identically without exposing unauthenticated CDP on the tailnet.
  remoteComputerHosts = [
    {
      host = "drummer";
      sshTarget = "johna@drummer";
      voxlHost = "drummer.taila14c2.ts.net";
      remoteVoxlPort = 6901;
      remoteCdpPort = 9222;
      localVoxlPort = 16901;
      localCdpPort = 19222;
    }
    {
      host = "miller";
      sshTarget = "johna@miller";
      voxlHost = "miller.taila14c2.ts.net";
      remoteVoxlPort = 6901;
      remoteCdpPort = 9222;
      localVoxlPort = 16902;
      localCdpPort = 19223;
    }
  ];
  tunnelServices = builtins.listToAttrs (map (h: {
      name = "marvin-tunnel-${h.host}";
      value = {
        Unit = {
          Description = "Loopback Voxl and CDP SSH tunnel to ${h.host} for Marvin";
          StartLimitIntervalSec = 0;
        };
        Service = {
          ExecStart = lib.concatStringsSep " " [
            ssh
            "-N"
            "-T"
            "-o"
            "BatchMode=yes"
            "-o"
            "ConnectTimeout=10"
            "-o"
            "ExitOnForwardFailure=yes"
            "-o"
            "ServerAliveInterval=15"
            "-o"
            "ServerAliveCountMax=3"
            "-L"
            "127.0.0.1:${toString h.localVoxlPort}:127.0.0.1:${toString h.remoteVoxlPort}"
            "-L"
            "127.0.0.1:${toString h.localCdpPort}:127.0.0.1:${toString h.remoteCdpPort}"
            h.sshTarget
          ];
          Restart = "always";
          RestartSec = 5;
          NoNewPrivileges = true;
        };
        Install.WantedBy = ["default.target"];
      };
    })
    remoteComputerHosts);
  tunnelUnits = map (h: "marvin-tunnel-${h.host}.service") remoteComputerHosts;
  computerHostsBase = builtins.toJSON (map (h: {
      inherit (h) host;
      voxlUpstream = "http://127.0.0.1:${toString h.localVoxlPort}";
      voxlUser = config.home.username;
      voxlExternalUrl = "https://${h.voxlHost}:${toString h.remoteVoxlPort}/";
      browserCdpUrl = "http://127.0.0.1:${toString h.localCdpPort}";
    })
    remoteComputerHosts);
  syncRemoteVoxlPasswords =
    lib.concatMapStringsSep "\n" (h: let
      credName = "marvin-voxl-password-${h.host}";
    in ''
      (
        umask 077
        pw_file="$RUNTIME_DIRECTORY/voxl-password-${h.host}"
        pw_tmp="$pw_file.tmp"
        cred_file="$STATE_DIRECTORY/voxl-password-${h.host}.cred"
        cred_tmp="$cred_file.tmp"
        ${pkgs.coreutils}/bin/rm -f "$pw_tmp" "$cred_tmp"
        if ${ssh} -n -o BatchMode=yes -o ConnectTimeout=5 ${lib.escapeShellArg h.sshTarget} \
          '/usr/bin/systemd-creds --user decrypt --name=voxl-password ~/.config/voxl/password.cred -' \
          > "$pw_tmp" && [ -s "$pw_tmp" ]; then
          ${pkgs.coreutils}/bin/mv -f "$pw_tmp" "$pw_file"
          if ${systemdCreds} --user encrypt --name=${lib.escapeShellArg credName} - - \
            < "$pw_file" > "$cred_tmp" && [ -s "$cred_tmp" ]; then
            ${pkgs.coreutils}/bin/mv -f "$cred_tmp" "$cred_file"
          else
            ${pkgs.coreutils}/bin/rm -f "$cred_tmp"
            echo "marvin-start: failed to cache encrypted voxl password for ${h.host}" >&2
          fi
        else
          ${pkgs.coreutils}/bin/rm -f "$pw_tmp"
          if [ -s "$cred_file" ] \
            && ${systemdCreds} --user decrypt --name=${lib.escapeShellArg credName} - - \
              < "$cred_file" > "$pw_tmp" \
            && [ -s "$pw_tmp" ]; then
            ${pkgs.coreutils}/bin/mv -f "$pw_tmp" "$pw_file"
            echo "marvin-start: using cached voxl password for ${h.host}" >&2
          else
            ${pkgs.coreutils}/bin/rm -f "$pw_tmp" "$pw_file"
            echo "marvin-start: failed to sync voxl password for ${h.host} and no cache available" >&2
          fi
        fi
      )
    '')
    remoteComputerHosts;
  # Vault tasks shell out to vlt from the Home Manager profile, which the user
  # manager's PATH lacks. Environment= can't extend PATH, so prepend here.
  # Fetch the Home Assistant token, Cloudflare Workers AI credentials, and
  # optional APNs push, Frigate API, and Mosquitto MQTT credentials from Doppler
  # into the service's private tmpfs RuntimeDirectory so neither the secrets nor
  # DOPPLER_* env vars enter marvin or its vault child processes, while keeping
  # encrypted offline fallbacks in StateDirectory (matching omarchy-credits.nix).
  # Remote Voxl passwords follow the same tmpfs + encrypted StateDirectory
  # fallback pattern.
  start = pkgs.writeShellScript "marvin-start" ''
    export PATH="${config.home.profileDirectory}/bin''${PATH:+:$PATH}"
    if [ -n "''${RUNTIME_DIRECTORY:-}" ] && [ -n "''${STATE_DIRECTORY:-}" ]; then
      ha_token_file="$RUNTIME_DIRECTORY/ha-token"
      if ${lib.getExe pkgs.doppler} run --no-read-env --no-check-version \
        --project home-assistant --config prod \
        --only-secrets HOME_ASSISTANT_API_KEY \
        --fallback="$STATE_DIRECTORY/doppler-fallback.json" -- \
        ${pkgs.bash}/bin/bash -euo pipefail -c '
          umask 077
          [ -n "''${HOME_ASSISTANT_API_KEY:-}" ]
          ${pkgs.coreutils}/bin/rm -f "$1"
          printf "%s\n" "$HOME_ASSISTANT_API_KEY" > "$1"
        ' _ "$ha_token_file"; then
        export MARVIN_HA_TOKEN_FILE="$ha_token_file"
      else
        ${pkgs.coreutils}/bin/rm -f "$ha_token_file"
        echo "marvin-start: failed to fetch HOME_ASSISTANT_API_KEY from Doppler; starting without Home Assistant integration" >&2
      fi
      cf_account_file="$RUNTIME_DIRECTORY/cloudflare-account-id"
      cf_token_file="$RUNTIME_DIRECTORY/cloudflare-api-token"
      if ${lib.getExe pkgs.doppler} run --no-read-env --no-check-version \
        --project notes --config prd \
        --only-secrets CLOUDFLARE_ACCOUNT_ID,CLOUDFLARE_API_TOKEN \
        --fallback="$STATE_DIRECTORY/doppler-notes-fallback.json" -- \
        ${pkgs.bash}/bin/bash -euo pipefail -c '
          umask 077
          [ -n "''${CLOUDFLARE_ACCOUNT_ID:-}" ]
          [ -n "''${CLOUDFLARE_API_TOKEN:-}" ]
          ${pkgs.coreutils}/bin/rm -f "$1" "$2"
          printf "%s\n" "$CLOUDFLARE_ACCOUNT_ID" > "$1"
          printf "%s\n" "$CLOUDFLARE_API_TOKEN" > "$2"
        ' _ "$cf_account_file" "$cf_token_file"; then
        export CLOUDFLARE_ACCOUNT_ID_FILE="$cf_account_file"
        export CLOUDFLARE_API_TOKEN_FILE="$cf_token_file"
      else
        ${pkgs.coreutils}/bin/rm -f "$cf_account_file" "$cf_token_file"
        echo "marvin-start: failed to fetch Cloudflare Clef credentials from Doppler; starting without Clef news filter" >&2
      fi
      apns_key_file="$RUNTIME_DIRECTORY/apns-key.p8"
      apns_key_id_file="$RUNTIME_DIRECTORY/apns-key-id"
      if ${lib.getExe pkgs.doppler} run --no-read-env --no-check-version \
        --project notes --config prd \
        --only-secrets MARVIN_APNS_KEY_ID,MARVIN_APNS_PRIVATE_KEY \
        --fallback="$STATE_DIRECTORY/doppler-apns-fallback.json" -- \
        ${pkgs.bash}/bin/bash -euo pipefail -c '
          umask 077
          [ -n "''${MARVIN_APNS_PRIVATE_KEY:-}" ]
          [ -n "''${MARVIN_APNS_KEY_ID:-}" ]
          ${pkgs.coreutils}/bin/rm -f "$1" "$2"
          printf "%s\n" "$MARVIN_APNS_PRIVATE_KEY" > "$1"
          printf "%s\n" "$MARVIN_APNS_KEY_ID" > "$2"
        ' _ "$apns_key_file" "$apns_key_id_file"; then
        export MARVIN_APNS_KEY_FILE="$apns_key_file"
        export MARVIN_APNS_KEY_ID="$(${pkgs.coreutils}/bin/cat "$apns_key_id_file")"
        export MARVIN_APNS_TEAM_ID="96RT8K7VDR"
        export MARVIN_APNS_TOPIC="com.johnallen3d.marvin"
      else
        ${pkgs.coreutils}/bin/rm -f "$apns_key_file" "$apns_key_id_file"
        echo "marvin-start: failed to fetch APNs credentials from Doppler; starting without APNs push notifications" >&2
      fi
      frigate_user_file="$RUNTIME_DIRECTORY/frigate-user"
      frigate_password_file="$RUNTIME_DIRECTORY/frigate-password"
      if ${lib.getExe pkgs.doppler} run --no-read-env --no-check-version \
        --project notes --config prd \
        --only-secrets MARVIN_FRIGATE_USER,MARVIN_FRIGATE_PASSWORD \
        --fallback="$STATE_DIRECTORY/doppler-frigate-fallback.json" -- \
        ${pkgs.bash}/bin/bash -euo pipefail -c '
          umask 077
          [ -n "''${MARVIN_FRIGATE_USER:-}" ]
          [ -n "''${MARVIN_FRIGATE_PASSWORD:-}" ]
          ${pkgs.coreutils}/bin/rm -f "$1" "$2"
          printf "%s\n" "$MARVIN_FRIGATE_USER" > "$1"
          printf "%s\n" "$MARVIN_FRIGATE_PASSWORD" > "$2"
        ' _ "$frigate_user_file" "$frigate_password_file"; then
        export MARVIN_FRIGATE_URL=${lib.escapeShellArg frigateUrl}
        export MARVIN_FRIGATE_USER="$(${pkgs.coreutils}/bin/cat "$frigate_user_file")"
        export MARVIN_FRIGATE_PASSWORD_FILE="$frigate_password_file"
      else
        ${pkgs.coreutils}/bin/rm -f "$frigate_user_file" "$frigate_password_file"
        echo "marvin-start: failed to fetch Frigate credentials from Doppler; starting without Frigate integration" >&2
      fi
      mqtt_user_file="$RUNTIME_DIRECTORY/mqtt-user"
      mqtt_password_file="$RUNTIME_DIRECTORY/mqtt-password"
      if ${lib.getExe pkgs.doppler} run --no-read-env --no-check-version \
        --project notes --config prd \
        --only-secrets MARVIN_MQTT_USER,MARVIN_MQTT_PASSWORD \
        --fallback="$STATE_DIRECTORY/doppler-mqtt-fallback.json" -- \
        ${pkgs.bash}/bin/bash -euo pipefail -c '
          umask 077
          [ -n "''${MARVIN_MQTT_USER:-}" ]
          [ -n "''${MARVIN_MQTT_PASSWORD:-}" ]
          ${pkgs.coreutils}/bin/rm -f "$1" "$2"
          printf "%s\n" "$MARVIN_MQTT_USER" > "$1"
          printf "%s\n" "$MARVIN_MQTT_PASSWORD" > "$2"
        ' _ "$mqtt_user_file" "$mqtt_password_file"; then
        export MARVIN_MQTT_HOST=${lib.escapeShellArg mqttHost}
        export MARVIN_MQTT_PORT="${toString mqttPort}"
        export MARVIN_MQTT_CLIENT_ID="marvin"
        export MARVIN_MQTT_USER="$(${pkgs.coreutils}/bin/cat "$mqtt_user_file")"
        export MARVIN_MQTT_PASSWORD_FILE="$mqtt_password_file"
      else
        ${pkgs.coreutils}/bin/rm -f "$mqtt_user_file" "$mqtt_password_file"
        echo "marvin-start: failed to fetch MQTT credentials from Doppler; starting without Frigate MQTT alerts" >&2
      fi
      ${syncRemoteVoxlPasswords}
      hosts_file="$RUNTIME_DIRECTORY/computer-hosts.json"
      if (
        umask 077
        ${pkgs.coreutils}/bin/rm -f "$hosts_file"
        ${lib.getExe pkgs.jq} -n --arg dir "$RUNTIME_DIRECTORY" \
          --argjson hosts ${lib.escapeShellArg computerHostsBase} \
          '$hosts | map(. + {voxlPasswordFile: "\($dir)/voxl-password-\(.host)"})' \
          > "$hosts_file"
      ); then
        export MARVIN_COMPUTER_HOSTS_FILE="$hosts_file"
      else
        ${pkgs.coreutils}/bin/rm -f "$hosts_file"
        echo "marvin-start: failed to write $hosts_file; starting without remote computer hosts" >&2
      fi
    else
      echo "marvin-start: RUNTIME_DIRECTORY or STATE_DIRECTORY unset; starting without Home Assistant, Cloudflare Clef, APNs push notifications, Frigate, MQTT alerts, or remote computer hosts" >&2
    fi
    if [ -n "''${CREDENTIALS_DIRECTORY:-}" ] && [ -r "$CREDENTIALS_DIRECTORY/voxl-password" ]; then
      export MARVIN_VOXL_PASSWORD_FILE="$CREDENTIALS_DIRECTORY/voxl-password"
    fi
    exec ${lib.getExe package}
  '';
  # Chat sidecar talks to the notes/marvin Rex tab via the rex CLI in the Home
  # Manager profile; prepend the profile bin directory so rex is on PATH.
  # Fetch Cloudflare Workers AI credentials for Clef-flash ingress from Doppler
  # into the service's private tmpfs RuntimeDirectory so neither the credentials
  # nor DOPPLER_* env vars enter child rex/claude/agy processes, while keeping
  # an encrypted offline fallback in StateDirectory.
  chatStart = pkgs.writeShellScript "marvin-chat-start" ''
    export PATH="${config.home.profileDirectory}/bin''${PATH:+:$PATH}"
    if [ -n "''${RUNTIME_DIRECTORY:-}" ] && [ -n "''${STATE_DIRECTORY:-}" ]; then
      cf_account_file="$RUNTIME_DIRECTORY/cloudflare-account-id"
      cf_token_file="$RUNTIME_DIRECTORY/cloudflare-api-token"
      if ${lib.getExe pkgs.doppler} run --no-read-env --no-check-version \
        --project notes --config prd \
        --only-secrets CLOUDFLARE_ACCOUNT_ID,CLOUDFLARE_API_TOKEN \
        --fallback="$STATE_DIRECTORY/doppler-fallback.json" -- \
        ${pkgs.bash}/bin/bash -euo pipefail -c '
          umask 077
          [ -n "''${CLOUDFLARE_ACCOUNT_ID:-}" ]
          [ -n "''${CLOUDFLARE_API_TOKEN:-}" ]
          ${pkgs.coreutils}/bin/rm -f "$1" "$2"
          printf "%s\n" "$CLOUDFLARE_ACCOUNT_ID" > "$1"
          printf "%s\n" "$CLOUDFLARE_API_TOKEN" > "$2"
        ' _ "$cf_account_file" "$cf_token_file"; then
        export CLOUDFLARE_ACCOUNT_ID_FILE="$cf_account_file"
        export CLOUDFLARE_API_TOKEN_FILE="$cf_token_file"
      else
        ${pkgs.coreutils}/bin/rm -f "$cf_account_file" "$cf_token_file"
        echo "marvin-chat-start: failed to fetch Cloudflare Clef credentials from Doppler; starting without Clef ingress" >&2
      fi
    else
      echo "marvin-chat-start: RUNTIME_DIRECTORY or STATE_DIRECTORY unset; starting without Clef ingress" >&2
    fi
    exec ${lib.getExe packages.chat}
  '';
in {
  home.activation.marvinChatState = lib.hm.dag.entryAfter ["writeBoundary"] ''
    $DRY_RUN_CMD ${pkgs.coreutils}/bin/install -d -m 0700 ${lib.escapeShellArg chatState}
  '';

  systemd.user.services = {
    marvin = {
      Unit = {
        Description = "Marvin food-logging PWA (loopback backend)";
        # Soft ordering only: Marvin runs even if the shared browser stack or a remote tunnel is down.
        Wants = ["voxl.service" "agent-browser.service"] ++ tunnelUnits;
        After = ["voxl.service" "agent-browser.service"] ++ tunnelUnits;
        StartLimitIntervalSec = 0;
      };
      Service = {
        ExecStart = "${start}";
        LoadCredentialEncrypted = "voxl-password:%h/.config/voxl/password.cred";
        Environment = [
          "MARVIN_BIND=127.0.0.1:${toString port}"
          "VAULT_DIR=${config.home.homeDirectory}/notes"
          "MARVIN_CHAT_URL=http://127.0.0.1:${toString chatPort}"
          "MARVIN_HA_URL=${haUrl}"
          "MARVIN_COMPUTER_HOST=omarchy"
          "MARVIN_VOXL_UPSTREAM=http://127.0.0.1:${toString config.omarchyVoxl.port}"
          "MARVIN_VOXL_USER=${config.home.username}"
          "MARVIN_VOXL_EXTERNAL_URL=https://${config.omarchyVoxl.host}:${toString config.omarchyVoxl.port}/"
          "MARVIN_BROWSER_CDP_URL=http://127.0.0.1:${toString config.omarchyVoxl.cdpPort}"
        ];
        RuntimeDirectory = "marvin";
        RuntimeDirectoryMode = "0700";
        StateDirectory = "marvin";
        StateDirectoryMode = "0700";
        WorkingDirectory = "${config.home.homeDirectory}/notes";
        Restart = "always";
        RestartSec = 5;
        NoNewPrivileges = true;
      };
      Install.WantedBy = ["default.target"];
    };

    # Chat sidecar bridged to the cmd+o notes/marvin Rex tab (running agy in
    # ~/notes). Loopback only, reached through marvin's /api/chat proxy.
    marvin-chat = {
      Unit = {
        Description = "Marvin chat agent sidecar (loopback backend)";
        # Soft ordering only: each side tolerates the other being down.
        Wants = ["marvin.service" "rex.service" "switchyard-server.service"];
        After = ["marvin.service" "rex.service" "switchyard-server.service"];
        StartLimitIntervalSec = 0;
      };
      Service = {
        ExecStart = "${chatStart}";
        Environment = [
          "MARVIN_CHAT_BIND=127.0.0.1:${toString chatPort}"
          "MARVIN_URL=http://127.0.0.1:${toString port}"
          "MARVIN_PUBLIC_URL=https://marvin.jallen7usa.com"
          "MARVIN_CHAT_STATE=${chatState}"
          "MARVIN_REX_SESSION=notes"
          "MARVIN_REX_TAB=marvin"
          "MARVIN_REX_CWD=${config.home.homeDirectory}/notes"
          "MARVIN_REX_MODEL=gemini-4-hydrogen"
          "SWITCHYARD_MCP_URL=http://127.0.0.1:7391/mcp"
          "MARVIN_VOXL_URL=https://${config.omarchyVoxl.host}:${toString config.omarchyVoxl.port}/"
        ];
        RuntimeDirectory = "marvin-chat";
        RuntimeDirectoryMode = "0700";
        StateDirectory = "marvin-chat";
        StateDirectoryMode = "0700";
        WorkingDirectory = chatState;
        Restart = "always";
        RestartSec = 5;
        TimeoutStopSec = 30;
        UMask = "0077";
        NoNewPrivileges = true;
      };
      Install.WantedBy = ["default.target"];
    };

    marvin-lan = {
      Unit.Description = "LAN-only TCP proxy for Marvin";
      Service = {
        ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd 127.0.0.1:${toString port}";
        NoNewPrivileges = true;
      };
    };
  } // tunnelServices;

  systemd.user.sockets.marvin-lan = {
    Unit.Description = "Marvin on ${lanAddress}:${toString lanPort} (not the Tailscale interface)";
    Socket = {
      ListenStream = "${lanAddress}:${toString lanPort}";
      FreeBind = true;
      NoDelay = true;
    };
    Install.WantedBy = ["sockets.target"];
  };
}
