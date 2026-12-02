{lib, ...}: {
  home.file.".config/pi/prompts/pkg-install.md".source = ./pi-prompts/pkg-install.md;
  home.file.".config/pi/prompts/wrap.md".text =
    builtins.readFile ./pi-prompts/wrap.md
    + "\n"
    + builtins.readFile ./agent-projects/personal-wrap.md;
  home.file.".config/pi-work/prompts/implement.md".source = ./pi-prompts/implement.md;
  home.file.".config/pi-work/prompts/issue-plan.md".source = ./pi-prompts/issue-plan.md;
  home.file.".config/pi-work/prompts/issue-review.md".source = ./pi-prompts/issue-review.md;
  home.file.".config/pi-work/prompts/wrap.md".text =
    builtins.readFile ./pi-prompts/work-wrap.md
    + "\n"
    + builtins.readFile ./agent-projects/work-wrap.md;

  home.activation.piPromptDirMigration = lib.hm.dag.entryBefore ["writeBoundary"] ''
    if [ -L "$HOME/.config/pi/prompts" ]; then
      rm -f "$HOME/.config/pi/prompts"
    fi

    if [ -L "$HOME/.config/pi-work/prompts" ]; then
      rm -f "$HOME/.config/pi-work/prompts"
    fi
  '';
}
