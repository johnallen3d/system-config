{...}: {
  homebrew = {
    enable = true;
    onActivation = {
      autoUpdate = true;
      cleanup = "zap";
      # Homebrew now requires explicit confirmation for bundle cleanup.
      # Preserve existing managed cleanup behavior during nix-darwin activation.
      extraFlags = ["--force-cleanup"];
      upgrade = true;
    };
    global.brewfile = true;

    taps = [
      {
        name = "anomalyco/tap";
        trusted = true;
      }
      {
        name = "FelixKratz/homebrew-formulae";
        trusted = true;
      }
      {
        name = "common-fate/granted";
        trusted = true;
      }
      {
        name = "dmno-dev/tap";
        trusted = true;
      }
      {
        name = "elio-fm/elio";
        trusted = true;
      }
      {
        name = "immanuwell/droast";
        trusted = true;
      }
      {
        name = "ksdme/tap";
        trusted = true;
      }
      {
        name = "nikitabobko/homebrew-tap";
        trusted = true;
      }
      {
        name = "siderolabs/tap";
        trusted = true;
      }
      {
        name = "steipete/tap";
        trusted = true;
      }
      {
        name = "victorkildahl/tap";
        trusted = true;
      }
    ];

    brews = [
      "borders"
      "cloudflared"
      # "dagger"
      "datafusion"
      # "dotnet@6"
      "duckdb"
      "elio-fm/elio/elio"
      "gogcli"
      "immanuwell/droast/droast"
      "hunk"
      # "libspatialite"
      # using this vs nix-package due to issues with SbarLua
      "lua"
      "mise"
      "rtk"
      "sheets"
      "sketchybar"
      # "switchaudio-osx"
      # TODO: prefer nix package when fixed
      "tabiew" # 👇 tui for parquet
      # "talosctl"
      "trash"
      "ut"
    ];

    casks = [
      "1password"
      "1password-cli"
      # Kept installed for rollback during the Spaceman trial; start-at-login is off.
      "aerospace"
      "anomalyco/tap/spaceman"
      "arc"
      "brave-browser"
      "carbon-copy-cloner"
      "claude"
      # TODO: this is quite out of date
      # "claude-code"
      "cloudmounter"
      "codex"
      "discord"
      "disk-inventory-x"
      # "dotnet-sdk" # this is v8
      "font-cascadia-code-pl"
      "font-caskaydia-cove-nerd-font"
      "font-fira-code"
      "font-fira-code-nerd-font"
      "font-hack-nerd-font"
      "font-jetbrains-mono"
      "font-jetbrains-mono-nerd-font"
      "font-monaspace"
      "fluidvoice"
      "ghostty"
      "istat-menus"
      "karabiner-elements"
      # "kindavim"
      # "lunar"
      "marked-app"
      # issues with macOS Sequoia
      # https://github.com/canonical/multipass/issues/3661#issuecomment-2363403467
      # "multipass"
      "notunes"
      "obsidian"
      "orbstack"
      "rocket"
      "royal-tsx"
      "search-browser"
      "signal"
      "supacode"
      "syncthing-app"
      "tailscale-app"
      "tableplus"
      "telegram-desktop"
      "victorkildahl/tap/cra"
      # "utm"
      "visual-studio-code"
      "vorssaint"
      "whatsapp"
      # "wooshy"
      "zed"
      "zen"
    ];
  };
}
