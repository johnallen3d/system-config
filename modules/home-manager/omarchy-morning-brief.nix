# The 05:00 morning brief: the notes vault's own task, run as John. It uses
# John's gog tokens and his Doppler login (notes/prd for the gog keyring
# password and the Telegram bot).
#
# A failed run opens (or comments on) a Fizzy card on the notes board. That
# path uses the fizzy CLI's own login, so it still works when Doppler or
# Telegram is what broke.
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
    pkgs.doppler
    pkgs.gogcli
    pkgs.python3
  ];
  notesBoard = "03gv1ih44gfg36qy3gu99m8n9";
  reportFailure = pkgs.writeShellApplication {
    name = "morning-brief-failed";
    runtimeInputs = [
      (import ./packages/fizzy.nix {inherit pkgs;})
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      title="Morning brief failed"
      # Omarchy is Arch: read the journal with the host's own journalctl.
      log=$(/usr/bin/journalctl --user -u morning-brief.service -n 25 --no-pager -o short-iso 2>&1 || true)
      body=$(printf 'The morning-brief.service run at %s failed on %s.\n\n~~~\n%s\n~~~\n' \
        "$(date '+%Y-%m-%d %H:%M %Z')" "$(cat /proc/sys/kernel/hostname)" "$log")

      existing=$(fizzy card list --board ${notesBoard} --search "$title" --quiet \
        | jq -r --arg t "$title" '[.[] | select(.title == $t and (.closed | not))][0].number // empty')
      if [[ -n "$existing" ]]; then
        fizzy comment create --card "$existing" --body "$body" --quiet >/dev/null
      else
        number=$(fizzy card create --board ${notesBoard} --title "$title" --description "$body" --quiet | jq -r .number)
        fizzy card self-assign "$number" --quiet >/dev/null
      fi
    '';
  };
in {
  systemd.user.services.morning-brief = {
    Unit = {
      Description = "Morning brief into today's daily note";
      OnFailure = ["morning-brief-failed.service"];
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${notes}/.mise/tasks/morning-brief";
      WorkingDirectory = notes;
      Environment = [
        "PATH=${path}"
        "TZ=America/New_York"
        "VAULT_DIR=${notes}"
        # No Obsidian app config here, so vlt can't find the vault by name.
        "VLT_VAULT_PATH=${notes}"
        "GOG_KEYRING_BACKEND=file"
        "GOG_TIMEZONE=America/New_York"
      ];
      UMask = "0077";
      NoNewPrivileges = true;
    };
  };

  systemd.user.services.morning-brief-failed = {
    Unit.Description = "Report a failed morning brief to Fizzy";
    Service = {
      Type = "oneshot";
      ExecStart = lib.getExe reportFailure;
    };
  };

  systemd.user.timers.morning-brief = {
    Unit.Description = "Daily morning brief at 05:00";
    Timer = {
      OnCalendar = "*-*-* 05:00:00";
      Persistent = true;
    };
    Install.WantedBy = ["timers.target"];
  };
}
