# Reconcile Syncthing sync-conflict files in the notes vault every 15 minutes.
# Runs the notes repo's task as John; results go to the systemd user journal.
{
  config,
  lib,
  pkgs,
  ...
}: let
  notes = "${config.home.homeDirectory}/notes";
  path = lib.makeBinPath [
    (import ./packages/vlt.nix {inherit pkgs;})
    pkgs.bash
    pkgs.coreutils
    pkgs.python3
  ];
in {
  systemd.user.services.reconcile-sync-conflicts = {
    Unit.Description = "Reconcile Syncthing sync-conflict files in the notes vault";
    Service = {
      Type = "oneshot";
      ExecStart = "${notes}/.mise/tasks/reconcile-sync-conflicts";
      WorkingDirectory = notes;
      Environment = [
        "PATH=${path}"
        "TZ=America/New_York"
        "VAULT_DIR=${notes}"
        # No Obsidian app config here, so vlt can't find the vault by name.
        "VLT_VAULT_PATH=${notes}"
      ];
      UMask = "0077";
      NoNewPrivileges = true;
    };
  };

  systemd.user.timers.reconcile-sync-conflicts = {
    Unit.Description = "Reconcile notes Syncthing sync-conflicts every 15 minutes";
    Timer = {
      OnCalendar = "*:0/15";
      Persistent = true;
    };
    Install.WantedBy = ["timers.target"];
  };
}
