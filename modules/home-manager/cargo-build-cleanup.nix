{
  config,
  lib,
  pkgs,
  ...
}: let
  # ~/.cargo/build/<xx>/<hash>/ holds one Cargo build-dir per workspace path,
  # so every short-lived worktree leaves a multi-GB build behind. Prune
  # workspaces with no build activity in the last 14 days.
  cleanup = pkgs.writeShellScript "cargo-build-cleanup" ''
    root="${config.home.homeDirectory}/.cargo/build"
    [ -d "$root" ] || exit 0
    for dir in "$root"/*/*/; do
      [ -d "$dir" ] || continue
      if [ -z "$(${pkgs.findutils}/bin/find "$dir" -maxdepth 3 -mtime -14 -print -quit)" ]; then
        rm -rf "$dir"
      fi
    done
    ${pkgs.findutils}/bin/find "$root" -mindepth 1 -maxdepth 1 -type d -empty -delete
  '';
in {
  launchd.agents.cargo-build-cleanup = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      Label = "org.nix-community.home.cargo-build-cleanup";
      ProgramArguments = ["${cleanup}"];
      StartCalendarInterval = [{Hour = 4; Minute = 30;}];
      ProcessType = "Background";
      LowPriorityIO = true;
      Nice = 10;
    };
  };
}
